const db = require('../../config/db');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const { getDefaultPermissions } = require('../../utils/permissions');
const { sendEmail } = require('../../utils/email_service');
const { getEmailValidationError } = require('../../utils/email_validator');

// 1. REGISTER COMPANY (First-Time Setup Wizard)
exports.registerCompany = async (req, res) => {
  const connection = await db.getConnection();
  try {
    const {
      company_name,
      company_code,
      tax_id,
      currency,
      financial_year_start,
      admin_name,
      admin_email,
      admin_password,
      first_branch_name
    } = req.body;

    // Validation
    if (!company_name || !company_code || !admin_email || !admin_password) {
      return res.status(400).json({ success: false, message: 'Please fill all required fields.' });
    }
    const emailErr = getEmailValidationError(admin_email);
    if (emailErr) {
      return res.status(400).json({ success: false, message: emailErr });
    }

    await connection.beginTransaction();

    // A. Check if company code or email already exists
    const [existingUser] = await connection.query('SELECT user_id FROM USER WHERE email = ?', [admin_email]);
    if (existingUser.length > 0) {
      await connection.rollback();
      return res.status(400).json({ success: false, message: 'Email is already registered.' });
    }
    const [existingCompany] = await connection.query('SELECT company_id FROM COMPANY WHERE company_code = ?', [company_code]);
    if (existingCompany.length > 0) {
      await connection.rollback();
      return res.status(400).json({ success: false, message: `Company code "${company_code}" is already in use. Please enter a unique code.` });
    }

    // B. Insert Company
    const now = new Date();
    const fyYear = now.getMonth() + 1 >= 4 ? now.getFullYear() : now.getFullYear() - 1;
    const defaultFyStart = `${fyYear}-04-01`;
    const [compResult] = await connection.query(
      `INSERT INTO COMPANY (company_code, name, tax_id, currency, financial_year_start)
       VALUES (?, ?, ?, ?, ?)`,
      [company_code, company_name, tax_id || null, currency || 'INR', financial_year_start || defaultFyStart]
    );
    const companyId = compResult.insertId;

    // C. Create Default Roles for Company (3-Tier)
    const [superAdminRole] = await connection.query(
      'INSERT INTO ROLE (company_id, name) VALUES (?, ?)',
      [companyId, 'Super Admin']
    );
    await connection.query('INSERT INTO ROLE (company_id, name) VALUES (?, ?)', [companyId, 'Module Manager']);
    await connection.query('INSERT INTO ROLE (company_id, name) VALUES (?, ?)', [companyId, 'Employee']);

    // D. Hash Admin Password & Create Super Admin User
    const hashedPassword = await bcrypt.hash(admin_password, 10);
    const [userResult] = await connection.query(
      `INSERT INTO USER (company_id, role_id, email, password_hash, is_active)
       VALUES (?, ?, ?, ?, ?)`,
      [companyId, superAdminRole.insertId, admin_email, hashedPassword, true]
    );

    // E. Create First Branch
    const [branchResult] = await connection.query(
      'INSERT INTO BRANCH (company_id, name, address) VALUES (?, ?, ?)',
      [companyId, first_branch_name || 'Main Headquarter', 'Default Location']
    );

    // Commit Transaction (Admin EMPLOYEE profile is filled after first login)
    await connection.commit();

    // Generate JWT Token
    const token = jwt.sign(
      { userId: userResult.insertId, companyId, role: 'Super Admin' },
      process.env.JWT_SECRET || 'secret',
      { expiresIn: '7d' }
    );

    return res.status(201).json({
      success: true,
      message: 'Company workspace successfully initialized!',
      data: {
        token,
        company: { id: companyId, name: company_name, code: company_code },
        user: { id: userResult.insertId, email: admin_email, role: 'Super Admin' }
      }
    });

  } catch (error) {
    await connection.rollback();
    console.error('Registration Error:', error);
    return res.status(500).json({ success: false, message: 'Internal Server Error', error: error.message });
  } finally {
    connection.release();
  }
};

// 2. USER LOGIN
exports.login = async (req, res) => {
  try {
    const { email, password } = req.body;

    if (!email || !password) {
      return res.status(400).json({ success: false, message: 'Email and password are required.' });
    }
    const loginEmailErr = getEmailValidationError(email);
    if (loginEmailErr) {
      return res.status(400).json({ success: false, message: loginEmailErr });
    }

    // Query user and their role
    const [rows] = await db.query(
      `SELECT u.user_id, u.company_id, u.email, u.password_hash, u.is_active, r.name as role_name, c.name as company_name
       FROM USER u
       JOIN ROLE r ON u.role_id = r.role_id
       JOIN COMPANY c ON u.company_id = c.company_id
       WHERE u.email = ?`,
      [email]
    );

    if (rows.length === 0) {
      return res.status(401).json({ success: false, message: 'Invalid email or password.' });
    }

    const user = rows[0];

    if (!user.is_active) {
      return res.status(403).json({ success: false, message: 'This account has been deactivated.' });
    }

    // Verify Password
    const isMatch = await bcrypt.compare(password, user.password_hash);
    if (!isMatch) {
      return res.status(401).json({ success: false, message: 'Invalid email or password.' });
    }

    // Update last login
    await db.query('UPDATE USER SET last_login = NOW() WHERE user_id = ?', [user.user_id]);

    // 🔍 Resolve / Link Employee Record (do NOT auto-create dummy Admin employee)
    let employeeId = null;
    let employeeFullName = null;
    try {
      const [empRows] = await db.query(
        'SELECT employee_id, user_id, full_name FROM EMPLOYEE WHERE company_id = ? AND (user_id = ? OR LOWER(email) = LOWER(?)) LIMIT 1',
        [user.company_id, user.user_id, user.email]
      );
      if (empRows.length > 0) {
        employeeId = empRows[0].employee_id;
        employeeFullName = empRows[0].full_name;
        if (!empRows[0].user_id) {
          await db.query('UPDATE EMPLOYEE SET user_id = ? WHERE employee_id = ?', [user.user_id, employeeId]);
        }
      }
    } catch (e) {
      console.warn('Error resolving employee record:', e.message);
    }

    const isSuperAdmin = (user.role_name || '').trim().toLowerCase().includes('admin');
    const needsEmployeeProfile = Boolean(isSuperAdmin && !employeeId);

    // Issue Token
    const token = jwt.sign(
      { userId: user.user_id, companyId: user.company_id, role: user.role_name, employeeId },
      process.env.JWT_SECRET || 'secret',
      { expiresIn: '7d' }
    );
        // ================= FETCH USER PERMISSIONS =================
        let permissions = {};
        let deptName = '';
        let empId = null;

        try {
          const [empRows] = await db.query(
            `SELECT e.employee_id, d.name as department_name 
             FROM EMPLOYEE e 
             LEFT JOIN DEPARTMENT d ON e.department_id = d.department_id 
             WHERE e.user_id = ?`,
            [user.user_id]
          );
          if (empRows.length > 0) {
            empId = empRows[0].employee_id;
            deptName = empRows[0].department_name || '';
          }
        } catch (_) {}

        const defaultPermissions = getDefaultPermissions(user.role_name, deptName);

        try {
          if (empId) {
            const [permRows] = await db.query(
              'SELECT permission_key, is_granted FROM EMPLOYEE_PERMISSION WHERE employee_id = ?',
              [empId]
            );

            const custom = {};
            for (const p of permRows) {
              custom[p.permission_key] = Boolean(p.is_granted);
            }
            permissions = { ...defaultPermissions, ...custom };
          } else {
            permissions = defaultPermissions;
          }
        } catch (permErr) {
          console.warn('Warning fetching employee permissions:', permErr.message);
          permissions = defaultPermissions;
        }

   return res.status(200).json({
     success: true,
     message: 'Login successful!',
     data: {
       token,
       user: {
         id: user.user_id,
         email: user.email,
         fullName: employeeFullName || user.email.split('@')[0],
         role: user.role_name,
         companyId: user.company_id,
         companyName: user.company_name,
         employee_id: employeeId,
         needs_employee_profile: needsEmployeeProfile
       },
       permissions
     }
   });

  } catch (error) {
    console.error('Login Error:', error);
    return res.status(500).json({ success: false, message: 'Internal Server Error', error: error.message });
  }
};

// 3. COMPLETE ADMIN EMPLOYEE PROFILE AFTER FIRST LOGIN
exports.completeAdminProfile = async (req, res) => {
  try {
    const userId = req.user?.userId;
    const companyId = req.user?.companyId;
    const roleName = req.user?.role || 'Super Admin';
    if (!userId || !companyId) {
      return res.status(401).json({ success: false, message: 'Authentication required.' });
    }

    const {
      full_name,
      emp_code,
      designation,
      department_id,
      department_name,
      phone,
      join_date,
      salary_base,
      weekly_off,
      employment_type,
      leave_balance_casual,
      leave_balance_sick,
      leave_balance_paid,
    } = req.body || {};

    if (!full_name || !String(full_name).trim() || !emp_code || !String(emp_code).trim()) {
      return res.status(400).json({ success: false, message: 'Full Name and Employee Code are required.' });
    }

    const [userRows] = await db.query(
      'SELECT user_id, email FROM USER WHERE user_id = ? AND company_id = ? LIMIT 1',
      [userId, companyId]
    );
    if (userRows.length === 0) {
      return res.status(404).json({ success: false, message: 'User account not found.' });
    }
    const userEmail = userRows[0].email;

    let branchId = 1;
    try {
      const [bRows] = await db.query('SELECT branch_id FROM BRANCH WHERE company_id = ? ORDER BY branch_id ASC LIMIT 1', [companyId]);
      if (bRows.length > 0) branchId = bRows[0].branch_id;
    } catch (_) {}

    let resolvedDeptId = department_id ? parseInt(department_id, 10) : null;
    if (!resolvedDeptId && department_name && String(department_name).trim()) {
      const cleanDept = String(department_name).trim();
      const [dRows] = await db.query(
        'SELECT department_id FROM DEPARTMENT WHERE company_id = ? AND LOWER(name) = LOWER(?) LIMIT 1',
        [companyId, cleanDept]
      );
      if (dRows.length > 0) {
        resolvedDeptId = dRows[0].department_id;
      } else {
        const [insDept] = await db.query(
          'INSERT INTO DEPARTMENT (company_id, name) VALUES (?, ?)',
          [companyId, cleanDept]
        );
        resolvedDeptId = insDept.insertId;
      }
    }

    const [existingEmp] = await db.query(
      'SELECT employee_id FROM EMPLOYEE WHERE company_id = ? AND (user_id = ? OR LOWER(email) = LOWER(?)) LIMIT 1',
      [companyId, userId, userEmail]
    );

    const cleanName = String(full_name).trim();
    const cleanCode = String(emp_code).trim().toUpperCase();

    // Friendly check for duplicate emp_code within this company only
    const [dupRows] = await db.query(
      'SELECT employee_id FROM EMPLOYEE WHERE company_id = ? AND emp_code = ? AND (user_id IS NULL OR user_id != ?) LIMIT 1',
      [companyId, cleanCode, userId]
    );
    if (dupRows.length > 0) {
      return res.status(400).json({
        success: false,
        message: 'Employee Code is already in use. Please enter a unique value.',
      });
    }
    const cleanDesig = (designation && String(designation).trim()) ? String(designation).trim() : 'System Administrator';
    const cleanSalary = salary_base !== undefined && salary_base !== '' && salary_base !== null ? parseFloat(salary_base) : 0;
    const cleanJoinDate = join_date || new Date().toISOString().split('T')[0];
    const cleanCasual = leave_balance_casual !== undefined && leave_balance_casual !== '' ? parseInt(leave_balance_casual, 10) : 0;
    const cleanSick = leave_balance_sick !== undefined && leave_balance_sick !== '' ? parseInt(leave_balance_sick, 10) : 0;
    const cleanPaid = leave_balance_paid !== undefined && leave_balance_paid !== '' ? parseInt(leave_balance_paid, 10) : 18;
    const perDayDeduction = cleanSalary > 0 ? Number((cleanSalary / 30).toFixed(2)) : 0;

    let employeeId;
    if (existingEmp.length > 0) {
      employeeId = existingEmp[0].employee_id;
      await db.query(
        `UPDATE EMPLOYEE SET
          user_id = ?, department_id = ?, emp_code = ?,
          full_name = ?, designation = ?, phone = ?, join_date = ?,
          employment_type = ?, weekly_off = ?, salary_base = ?,
          leave_balance_casual = ?, leave_balance_sick = ?, leave_balance_paid = ?,
          unpaid_leave_per_day_deduction = ?
         WHERE employee_id = ?`,
        [
          userId,
          resolvedDeptId,
          cleanCode,
          cleanName,
          cleanDesig,
          phone ? String(phone).trim() : null,
          cleanJoinDate,
          employment_type || 'Permanent',
          weekly_off || 'Sunday',
          cleanSalary,
          cleanCasual,
          cleanSick,
          cleanPaid,
          perDayDeduction,
          employeeId,
        ]
      );
    } else {
      const [ins] = await db.query(
        `INSERT INTO EMPLOYEE
         (company_id, user_id, branch_id, department_id, emp_code, full_name, designation, role, phone, email, join_date, status,
          employment_type, weekly_off, salary_base,
          leave_balance_casual, leave_balance_sick, leave_balance_paid, unpaid_leave_per_day_deduction)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'active', ?, ?, ?, ?, ?, ?, ?)`,
        [
          companyId,
          userId,
          branchId,
          resolvedDeptId,
          cleanCode,
          cleanName,
          cleanDesig,
          roleName,
          phone ? String(phone).trim() : null,
          userEmail,
          cleanJoinDate,
          employment_type || 'Permanent',
          weekly_off || 'Sunday',
          cleanSalary,
          cleanCasual,
          cleanSick,
          cleanPaid,
          perDayDeduction,
        ]
      );
      employeeId = ins.insertId;
    }

    const token = jwt.sign(
      { userId, companyId, role: roleName, employeeId },
      process.env.JWT_SECRET || 'secret',
      { expiresIn: '7d' }
    );

    return res.status(200).json({
      success: true,
      message: 'Admin profile saved successfully!',
      data: {
        token,
        employee_id: employeeId,
        fullName: cleanName,
      },
    });
  } catch (error) {
    console.error('completeAdminProfile error:', error);
    return res.status(500).json({ success: false, message: 'Failed to save admin profile.', error: error.message });
  }
  };
  async function ensurePasswordResetOtpTable() {
    await db.query(`
      CREATE TABLE IF NOT EXISTS PASSWORD_RESET_OTP (
        otp_id INT AUTO_INCREMENT PRIMARY KEY,
        user_id INT NOT NULL,
        email VARCHAR(150) NOT NULL,
        otp_code VARCHAR(10) NOT NULL,
        expires_at DATETIME NOT NULL,
        used TINYINT(1) DEFAULT 0,
        created_at DATETIME DEFAULT CURRENT_TIMESTAMP
      )
    `);
  }

  // 4. FORGOT PASSWORD (SEND 6-DIGIT OTP)
  exports.forgotPassword = async (req, res) => {
    try {
      const { email } = req.body || {};
      if (!email || !String(email).trim()) {
        return res.status(400).json({ success: false, message: 'Email is required.' });
      }
      const emailErr = getEmailValidationError(email);
      if (emailErr) {
        return res.status(400).json({ success: false, message: emailErr });
      }

      const cleanEmail = String(email).trim();
      const [users] = await db.query(
        'SELECT user_id, email, is_active FROM USER WHERE LOWER(email) = LOWER(?) LIMIT 1',
        [cleanEmail]
      );
      if (users.length === 0) {
        return res.status(404).json({ success: false, message: 'No account found with this email.' });
      }
      const user = users[0];
      if (!user.is_active) {
        return res.status(403).json({ success: false, message: 'This account has been deactivated.' });
      }

      await ensurePasswordResetOtpTable();
      const otp = String(Math.floor(100000 + Math.random() * 900000));

      await db.query('UPDATE PASSWORD_RESET_OTP SET used = 1 WHERE LOWER(email) = LOWER(?)', [user.email]);
      await db.query(
        `INSERT INTO PASSWORD_RESET_OTP (user_id, email, otp_code, expires_at)
         VALUES (?, ?, ?, DATE_ADD(NOW(), INTERVAL 15 MINUTE))`,
        [user.user_id, user.email, otp]
      );

      const mailRes = await sendEmail({
        to: user.email,
        subject: 'ERP - Password Reset OTP',
        skipQueue: true,
        text: `Your password reset OTP is ${otp}. It is valid for 15 minutes.`,
        html: `
          <div style="font-family: Arial, sans-serif; padding: 16px;">
            <h2>Password Reset Request</h2>
            <p>Use the OTP below to reset your ERP password:</p>
            <h1 style="letter-spacing: 4px; color: #059669;">${otp}</h1>
            <p>This OTP is valid for <b>15 minutes</b>.</p>
          </div>
        `,
      });

      if (!mailRes.sent) {
        return res.status(500).json({ success: false, message: `Failed to send email: ${mailRes.reason}` });
      }

      return res.status(200).json({ success: true, message: 'OTP sent to your email.' });
    } catch (err) {
      console.error('forgotPassword error:', err);
      return res.status(500).json({ success: false, message: 'Failed to process forgot password.' });
    }
  };

  // 5. RESET PASSWORD (VERIFY OTP & UPDATE PASSWORD)
  exports.resetPassword = async (req, res) => {
    try {
      const { email, otp, new_password } = req.body || {};
      if (!email || !otp || !new_password) {
        return res.status(400).json({ success: false, message: 'Email, OTP, and new password are required.' });
      }
      if (String(new_password).trim().length < 6) {
        return res.status(400).json({ success: false, message: 'Password must be at least 6 characters.' });
      }

      await ensurePasswordResetOtpTable();
      const [rows] = await db.query(
        `SELECT otp_id, user_id
         FROM PASSWORD_RESET_OTP
         WHERE LOWER(email) = LOWER(?) AND otp_code = ? AND used = 0 AND expires_at >= NOW()
         ORDER BY otp_id DESC LIMIT 1`,
        [String(email).trim(), String(otp).trim()]
      );

      if (rows.length === 0) {
        return res.status(400).json({ success: false, message: 'Invalid or expired OTP.' });
      }

      const hashed = await bcrypt.hash(String(new_password).trim(), 10);
      await db.query('UPDATE USER SET password_hash = ? WHERE user_id = ?', [hashed, rows[0].user_id]);
      await db.query('UPDATE PASSWORD_RESET_OTP SET used = 1 WHERE otp_id = ?', [rows[0].otp_id]);

      return res.status(200).json({ success: true, message: 'Password reset successful! Please login.' });
    } catch (err) {
      console.error('resetPassword error:', err);
      return res.status(500).json({ success: false, message: 'Failed to reset password.' });
    }
  };

