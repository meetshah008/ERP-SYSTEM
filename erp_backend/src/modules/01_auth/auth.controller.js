const db = require('../../config/db');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const { getDefaultPermissions } = require('../../utils/permissions');

function getEmailValidationError(rawEmail) {
  const email = String(rawEmail || '').trim();
  const gmailRegex = /^[a-zA-Z0-9._%+\-]+@gmail\.com$/i;
  if (!email.includes('@') || email.includes('..')) {
    return 'Please enter a valid Gmail address (e.g. name@gmail.com).';
  }
  if (!gmailRegex.test(email)) {
    return 'you mean @gmail.com?';
  }
  return null;
}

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

    // A. Check if company or email already exists
    const [existingUser] = await connection.query('SELECT user_id FROM USER WHERE email = ?', [admin_email]);
    if (existingUser.length > 0) {
      await connection.rollback();
      return res.status(400).json({ success: false, message: 'Email is already registered.' });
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

    // F. Create Initial Employee Record for Super Admin (department is NULL by default so Departments count is 0)
    try {
      const adminDisplayName = admin_name && admin_name.trim() ? admin_name.trim() : (admin_email.split('@')[0]);
      const cleanName = adminDisplayName.charAt(0).toUpperCase() + adminDisplayName.slice(1);
      await connection.query(
        `INSERT INTO EMPLOYEE (company_id, user_id, branch_id, department_id, emp_code, full_name, designation, role, email, status, join_date, employment_type)
         VALUES (?, ?, ?, NULL, 'ADM-001', ?, 'System Administrator', 'Super Admin', ?, 'active', CURDATE(), 'Permanent')`,
        [companyId, userResult.insertId, branchResult.insertId || 1, cleanName, admin_email]
      );
    } catch (empErr) {
      console.error('Error creating super admin employee:', empErr.message);
    }

    // Commit Transaction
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

    // 🔍 Resolve / Link Employee Record
    let employeeId = null;
    let employeeFullName = null;
    try {
      let [empRows] = await db.query(
        'SELECT employee_id, user_id, full_name FROM EMPLOYEE WHERE user_id = ? OR email = ? LIMIT 1',
        [user.user_id, user.email]
      );
      if (empRows.length > 0) {
        employeeId = empRows[0].employee_id;
        employeeFullName = empRows[0].full_name;
        if (!empRows[0].user_id) {
          await db.query('UPDATE EMPLOYEE SET user_id = ? WHERE employee_id = ?', [user.user_id, employeeId]);
        }
      } else {
        // Auto-create employee record for this user if missing
        const rawName = user.email ? user.email.split('@')[0] : 'Admin';
        const cleanName = rawName.charAt(0).toUpperCase() + rawName.slice(1);
        const isSuper = user.role_name === 'Super Admin' || user.role_name === 'Admin';
        const empCode = `${isSuper ? 'ADM' : 'EMP'}-${String(user.user_id).padStart(3, '0')}`;
        const desig = isSuper ? 'System Administrator' : (user.role_name || 'Staff');
        const [insEmp] = await db.query(
          `INSERT INTO EMPLOYEE (user_id, branch_id, emp_code, full_name, designation, role, email, status, join_date, employment_type)
           VALUES (?, 1, ?, ?, ?, ?, ?, 'active', CURDATE(), 'Permanent')`,
          [user.user_id, empCode, cleanName, desig, user.role_name, user.email]
        );
        employeeId = insEmp.insertId;
        employeeFullName = cleanName;
      }
    } catch (e) {
      console.warn('Error resolving employee record:', e.message);
    }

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

        if (user.role_name === 'Super Admin') {
          permissions = defaultPermissions;
        } else {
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

         employee_id: employeeId
       },
       permissions
     }
   });

  } catch (error) {
    console.error('Login Error:', error);
    return res.status(500).json({ success: false, message: 'Internal Server Error', error: error.message });
  }
};
