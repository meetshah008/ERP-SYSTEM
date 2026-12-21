'use strict';

const db = require('../../../config/db');
const { num } = require('../accounting/finance.utils');
const finance = require('../accounting/finance.controller');
const { effectivePermissions } = require('../../../utils/auth');

const { companyIdOf, fail, seedDefaultAccountsIfEmpty, writeAudit } = finance._shared;

let tablesReady = false;

function round2(v) {
  return Math.round((num(v) + Number.EPSILON) * 100) / 100;
}

function applyExpenseDateFilter(where, params, query) {
  const { from, to } = query || {};
  if (/^\d{4}-\d{2}-\d{2}$/.test(String(from || ''))) {
    where.push('c.expense_date >= ?');
    params.push(from);
  }
  if (/^\d{4}-\d{2}-\d{2}$/.test(String(to || ''))) {
    where.push('c.expense_date <= ?');
    params.push(to);
  }
}

async function ensureClaimTables() {
  if (tablesReady) return;
  await db.query(
    `CREATE TABLE IF NOT EXISTS expense_claims (
      claim_id INT AUTO_INCREMENT PRIMARY KEY,
      company_id INT NOT NULL,
      employee_id INT NOT NULL,
      expense_date DATE NOT NULL,
      expense_account_id INT NOT NULL,
      amount DECIMAL(15,2) NOT NULL,
      description VARCHAR(255) NOT NULL,
      status ENUM('PENDING','APPROVED','REJECTED','PAID') NOT NULL DEFAULT 'PENDING',
      reject_reason VARCHAR(255) NULL,
      decided_by INT NULL,
      decided_at DATETIME NULL,
      payroll_run_id INT NULL,
      paid_at DATETIME NULL,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      INDEX idx_ec_company_status (company_id, status),
      INDEX idx_ec_employee (employee_id),
      INDEX idx_ec_run (payroll_run_id)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`
  );
  await db.query(
    `CREATE TABLE IF NOT EXISTS expense_claim_attachments (
      attachment_id INT AUTO_INCREMENT PRIMARY KEY,
      company_id INT NOT NULL,
      claim_id INT NOT NULL,
      file_name VARCHAR(255) NOT NULL,
      mime_type VARCHAR(120) NULL,
      file_size INT NOT NULL DEFAULT 0,
      file_data LONGBLOB NOT NULL,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      UNIQUE KEY uk_eca_claim (claim_id)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`
  );
  tablesReady = true;
}

/** The employee profile linked to the logged-in user. */
async function currentEmployee(req) {
  const [rows] = await db.query(
    'SELECT employee_id, full_name, reporting_manager_id FROM EMPLOYEE WHERE user_id = ? AND company_id = ? LIMIT 1',
    [req.user.userId, companyIdOf(req)]
  );
  return rows[0] || null;
}

function isAdminRole(req) {
  const role = String((req.user && (req.user.role || req.user.roleName)) || '').toLowerCase();
  return role === 'super admin' || role === 'admin';
}

function hasPermission(req, key) {
  const perms = req.permissions || (req.user && req.user.permissions);
  return Boolean(perms && perms[key]);
}

// account module deactivated: isAdminRole(req) bypass comment kiya hai
// function canApproveAll(req) {
//   return isAdminRole(req) || hasPermission(req, 'expense_claim_approve_all');
// }
function canApproveAll(req) {
  return hasPermission(req, 'expense_claim_approve_all');
}

/** True when "me" is the reporting manager of the claim's employee. */
async function isManagerOf(me, claim) {
  if (!me) return false;
  const [rows] = await db.query(
    'SELECT 1 FROM EMPLOYEE WHERE employee_id = ? AND company_id = ? AND reporting_manager_id = ? LIMIT 1',
    [claim.employee_id, claim.company_id, me.employee_id]
  );
  return rows.length > 0;
}

/** Nobody can decide their own claim. Admin/HR decide any other claim; managers decide their team's. */
async function canDecide(req, claim, me) {
  if (me && me.employee_id === claim.employee_id) return false;
  if (canApproveAll(req)) return true;
  if (!hasPermission(req, 'expense_claim_approve')) return false;
  return isManagerOf(me, claim);
}

async function canSeeClaim(req, claim, me) {
  if (canApproveAll(req) || hasPermission(req, 'expense_claim_view_all')) return true;
  if (me && me.employee_id === claim.employee_id) return true;
  return isManagerOf(me, claim);
}

// GET /api/expense-claims/categories
exports.getCategories = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    await seedDefaultAccountsIfEmpty(companyId);

    // Employee expense claims ke liye default 6 categories (agar missing hon toh add karein)
    const claimDefaults = [
      ['5005', 'Travel', 'Employee Expense'],
      ['5006', 'Food', 'Employee Expense'],
      ['5007', 'Stay', 'Employee Expense'],
      ['5008', 'Office Supplies', 'Operating Expense'],
      ['5009', 'Telephone / Internet', 'Operating Expense'],
      ['5010', 'Other Expenses', 'Operating Expense'],
    ];
      for (const [code, name, subGroup] of claimDefaults) {
        const [exists] = await db.query(
          'SELECT 1 FROM finance_account WHERE company_id = ? AND account_code = ? LIMIT 1',
          [companyId, code]
        );
        if (!exists.length) {
          await db.query(
            `INSERT IGNORE INTO finance_account (company_id, account_code, account_name, account_type, sub_group)
             VALUES (?, ?, ?, 'Expense', ?)`,
            [companyId, code, name, subGroup]
          );
        }
      }

    // 5001-5004 company/payroll accounts hain, isliye claim dropdown me sirf employee categories dikhao
    const [rows] = await db.query(
      `SELECT account_id, account_name
       FROM finance_account
       WHERE company_id = ? AND account_type = 'Expense' AND is_active = 1
         AND account_code NOT IN ('5001', '5002', '5003', '5004')
       ORDER BY account_name ASC`,
      [companyId]
    );
    return res.status(200).json({ success: true, data: rows });
  } catch (err) {
    return fail(res, err, 'getClaimCategories');
  }
};

// POST /api/expense-claims
exports.createClaim = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    await ensureClaimTables();
    const me = await currentEmployee(req);
    if (!me) {
      return res.status(400).json({
        success: false,
        message: 'Your user account is not linked to an employee profile.'
      });
    }

    const { expense_date, expense_account_id, amount, description } = req.body || {};
    const cleanAmount = round2(amount);
    const cleanDesc = String(description || '').trim().slice(0, 255);
    const cleanDate = /^\d{4}-\d{2}-\d{2}$/.test(String(expense_date || '')) ? expense_date : null;

    if (!cleanDate || !expense_account_id || cleanAmount <= 0 || !cleanDesc) {
      return res.status(400).json({
        success: false,
        message: 'Date, category, a positive amount and a description are required.'
      });
    }

    const [cats] = await db.query(
      `SELECT account_id FROM finance_account
       WHERE account_id = ? AND company_id = ? AND account_type = 'Expense' AND is_active = 1
         AND account_code NOT IN ('5001', '5004') LIMIT 1`,
      [expense_account_id, companyId]
    );
    if (!cats.length) {
      return res.status(400).json({ success: false, message: 'Select a valid expense category.' });
    }

    const [result] = await db.query(
      `INSERT INTO expense_claims
        (company_id, employee_id, expense_date, expense_account_id, amount, description)
       VALUES (?, ?, ?, ?, ?, ?)`,
      [companyId, me.employee_id, cleanDate, expense_account_id, cleanAmount, cleanDesc]
    );
    await writeAudit(null, companyId, {
      entity: 'EXPENSE_CLAIM',
      entityId: result.insertId,
      action: 'CREATE',
      summary: `${me.full_name} submitted an expense claim of ${cleanAmount}`,
      userId: req.user.userId
    });
    try {
      await db.query(
        `INSERT INTO NOTIFICATION (company_id, title, message, type, reference_id, target_role, sender_user_id)
         VALUES (?, 'New Expense Claim', ?, 'EXPENSE_CLAIM_REQUEST', ?, 'ADMIN_MANAGER', ?)`,
        [companyId, `${me.full_name} submitted an expense claim of ₹${cleanAmount}.`, result.insertId, req.user.userId]
      );
      if (me.reporting_manager_id) {
        const [[mgr]] = await db.query(
          'SELECT user_id FROM EMPLOYEE WHERE employee_id = ? LIMIT 1',
          [me.reporting_manager_id]
        );
        if (mgr && mgr.user_id) {
          await db.query(
            `INSERT INTO NOTIFICATION (company_id, title, message, type, reference_id, target_user_id, sender_user_id)
             VALUES (?, 'Team Expense Claim', ?, 'EXPENSE_CLAIM_REQUEST', ?, ?, ?)`,
            [companyId, `${me.full_name} submitted an expense claim of ₹${cleanAmount}.`, result.insertId, mgr.user_id, req.user.userId]
          );
        }
      }
    } catch (_) {}
    return res.status(201).json({
      success: true,
      message: 'Claim submitted for approval.',
      claim_id: result.insertId
    });
  } catch (err) {
    return fail(res, err, 'createClaim');
  }
};

// GET /api/expense-claims/mine
exports.getMyClaims = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    await ensureClaimTables();
    const me = await currentEmployee(req);
    if (!me) return res.status(200).json({ success: true, data: [] });

    const where = ['c.company_id = ?', 'c.employee_id = ?'];
    const params = [companyId, me.employee_id];
    applyExpenseDateFilter(where, params, req.query);

    const [rows] = await db.query(
      `SELECT c.claim_id, DATE_FORMAT(c.expense_date, '%Y-%m-%d') AS expense_date,
              c.amount, c.description, c.status, c.reject_reason,
              DATE_FORMAT(c.decided_at, '%Y-%m-%d') AS decided_on,
              COALESCE(de.full_name, du.email) AS decided_by_name,
              COALESCE(a.account_name, 'Expense') AS category_name,
              r.run_code, att.file_name AS attachment_name
       FROM expense_claims c
       LEFT JOIN finance_account a ON a.account_id = c.expense_account_id
       LEFT JOIN payroll_runs r ON r.run_id = c.payroll_run_id
       LEFT JOIN expense_claim_attachments att ON att.claim_id = c.claim_id
       LEFT JOIN USER du ON du.user_id = c.decided_by
       LEFT JOIN EMPLOYEE de ON de.user_id = c.decided_by AND de.company_id = c.company_id
       WHERE ${where.join(' AND ')}
       ORDER BY c.expense_date DESC, c.claim_id DESC
       LIMIT 200`,
      params
    );
    return res.status(200).json({ success: true, data: rows });
  } catch (err) {
    return fail(res, err, 'getMyClaims');
  }
};

// GET /api/expense-claims/pending  (claims this user is allowed to decide)
exports.getPendingClaims = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    await ensureClaimTables();
    if (!req.permissions) req.permissions = await effectivePermissions(req);
    if (!canApproveAll(req) && !hasPermission(req, 'expense_claim_approve')) {
      return res.status(200).json({ success: true, data: [] });
    }
    const me = await currentEmployee(req);
    const myId = me ? me.employee_id : 0;

    let sql =
      `SELECT c.claim_id, DATE_FORMAT(c.expense_date, '%Y-%m-%d') AS expense_date,
              c.amount, c.description, c.status,
              e.full_name, e.emp_code,
              COALESCE(a.account_name, 'Expense') AS category_name,
              att.file_name AS attachment_name
       FROM expense_claims c
       JOIN EMPLOYEE e ON e.employee_id = c.employee_id
       LEFT JOIN finance_account a ON a.account_id = c.expense_account_id
       LEFT JOIN expense_claim_attachments att ON att.claim_id = c.claim_id
       WHERE c.company_id = ? AND c.status = 'PENDING' AND c.employee_id <> ?`;
    const params = [companyId, myId];
    if (!canApproveAll(req)) {
      sql += ' AND e.reporting_manager_id = ?';
      params.push(myId);
    }
    sql += ' ORDER BY c.expense_date ASC, c.claim_id ASC';

    const [rows] = await db.query(sql, params);
    return res.status(200).json({ success: true, data: rows });
  } catch (err) {
    return fail(res, err, 'getPendingClaims');
  }
};

// POST /api/expense-claims/:id/decision   body: { action: 'APPROVE' | 'REJECT', reason }
exports.decideClaim = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    await ensureClaimTables();
    if (!req.permissions) req.permissions = await effectivePermissions(req);
    const claimId = parseInt(req.params.id, 10);
    const { action, reason = '' } = req.body || {};
    if (!['APPROVE', 'REJECT'].includes(action)) {
      return res.status(400).json({ success: false, message: 'Invalid action.' });
    }
    const cleanReason = String(reason).trim().slice(0, 255);
    if (action === 'REJECT' && !cleanReason) {
      return res.status(400).json({ success: false, message: 'A reason is required to reject a claim.' });
    }

    const [[claim]] = await db.query(
      'SELECT * FROM expense_claims WHERE claim_id = ? AND company_id = ? LIMIT 1',
      [claimId, companyId]
    );
    if (!claim) return res.status(404).json({ success: false, message: 'Claim not found.' });
    if (claim.status !== 'PENDING') {
      return res.status(400).json({ success: false, message: 'This claim has already been decided.' });
    }

    const me = await currentEmployee(req);
    if (!(await canDecide(req, claim, me))) {
      return res.status(403).json({ success: false, message: 'You are not allowed to decide this claim.' });
    }

    const newStatus = action === 'APPROVE' ? 'APPROVED' : 'REJECTED';
    try {
      const [[empUser]] = await db.query(
        'SELECT user_id FROM EMPLOYEE WHERE employee_id = ? LIMIT 1',
        [claim.employee_id]
      );
      if (empUser && empUser.user_id) {
        await db.query(
          `INSERT INTO NOTIFICATION (company_id, title, message, type, reference_id, target_user_id, sender_user_id)
           VALUES (?, ?, ?, 'EXPENSE_CLAIM_STATUS', ?, ?, ?)`,
          [
            companyId,
            action === 'APPROVE' ? 'Expense Claim Approved' : 'Expense Claim Rejected',
            action === 'APPROVE'
              ? `Your expense claim of ₹${claim.amount} was approved.`
              : `Your expense claim of ₹${claim.amount} was rejected: ${cleanReason}`,
            claimId,
            empUser.user_id,
            req.user.userId
          ]
        );
      }
    } catch (_) {}
    const [upd] = await db.query(
      `UPDATE expense_claims
       SET status = ?, reject_reason = ?, decided_by = ?, decided_at = NOW()
       WHERE claim_id = ? AND company_id = ? AND status = 'PENDING'`,
      [newStatus, action === 'REJECT' ? cleanReason : null, req.user.userId || null, claimId, companyId]
    );
    if (!upd.affectedRows) {
      return res.status(409).json({ success: false, message: 'This claim was just decided by someone else.' });
    }

    await writeAudit(null, companyId, {
      entity: 'EXPENSE_CLAIM',
      entityId: claimId,
      action,
      summary: `Expense claim #${claimId} ${newStatus.toLowerCase()}${cleanReason ? `: ${cleanReason}` : ''}`,
      userId: req.user.userId
    });
    return res.status(200).json({ success: true, message: `Claim ${newStatus.toLowerCase()}.` });
  } catch (err) {
    return fail(res, err, 'decideClaim');
  }
};

// GET /api/expense-claims?status=&from=&to=&employee_id=   (Accounts history)
exports.getAllClaims = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    await ensureClaimTables();
    const { status, employee_id } = req.query || {};
    const where = ['c.company_id = ?'];
    const params = [companyId];

    const cleanStatus = String(status || '').toUpperCase();
    if (['PENDING', 'APPROVED', 'REJECTED', 'PAID'].includes(cleanStatus)) {
      where.push('c.status = ?');
      params.push(cleanStatus);
    }
    applyExpenseDateFilter(where, params, req.query);
    if (employee_id && !Number.isNaN(parseInt(employee_id, 10))) {
      where.push('c.employee_id = ?');
      params.push(parseInt(employee_id, 10));
    }

    const [rows] = await db.query(
      `SELECT c.claim_id, DATE_FORMAT(c.expense_date, '%Y-%m-%d') AS expense_date,
              c.amount, c.description, c.status, c.reject_reason,
              DATE_FORMAT(c.decided_at, '%Y-%m-%d') AS decided_on,
              COALESCE(de.full_name, du.email) AS decided_by_name,
              e.full_name, e.emp_code,
              COALESCE(a.account_name, 'Expense') AS category_name,
              r.run_code, att.file_name AS attachment_name
       FROM expense_claims c
       JOIN EMPLOYEE e ON e.employee_id = c.employee_id
       LEFT JOIN finance_account a ON a.account_id = c.expense_account_id
       LEFT JOIN payroll_runs r ON r.run_id = c.payroll_run_id
       LEFT JOIN expense_claim_attachments att ON att.claim_id = c.claim_id
       LEFT JOIN USER du ON du.user_id = c.decided_by
       LEFT JOIN EMPLOYEE de ON de.user_id = c.decided_by AND de.company_id = c.company_id
       WHERE ${where.join(' AND ')}
       ORDER BY c.expense_date DESC, c.claim_id DESC
       LIMIT 500`,
      params
    );

    const [summary] = await db.query(
      `SELECT status, COUNT(*) AS cnt, COALESCE(SUM(amount), 0) AS total
       FROM expense_claims WHERE company_id = ? GROUP BY status`,
      [companyId]
    );
    return res.status(200).json({ success: true, data: rows, summary });
  } catch (err) {
    return fail(res, err, 'getAllClaims');
  }
};

// POST /api/expense-claims/:id/attachment
exports.uploadAttachment = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    await ensureClaimTables();
    const claimId = parseInt(req.params.id, 10);
    if (!req.file) {
      return res.status(400).json({ success: false, message: 'No bill file uploaded.' });
    }
    const [[claim]] = await db.query(
      'SELECT * FROM expense_claims WHERE claim_id = ? AND company_id = ? LIMIT 1',
      [claimId, companyId]
    );
    if (!claim) return res.status(404).json({ success: false, message: 'Claim not found.' });

    const me = await currentEmployee(req);
    if (!me || me.employee_id !== claim.employee_id) {
      return res.status(403).json({ success: false, message: 'You can attach bills only to your own claims.' });
    }
    if (claim.status !== 'PENDING') {
      return res.status(400).json({ success: false, message: 'A bill can be changed only while the claim is pending.' });
    }

    await db.query(
      `INSERT INTO expense_claim_attachments
        (company_id, claim_id, file_name, mime_type, file_size, file_data)
       VALUES (?, ?, ?, ?, ?, ?)
       ON DUPLICATE KEY UPDATE
         file_name = VALUES(file_name),
         mime_type = VALUES(mime_type),
         file_size = VALUES(file_size),
         file_data = VALUES(file_data)`,
      [
        companyId,
        claimId,
        req.file.originalname,
        req.file.mimetype || 'application/octet-stream',
        req.file.size || req.file.buffer.length,
        req.file.buffer
      ]
    );
    return res.status(201).json({ success: true, message: 'Bill attached.' });
  } catch (err) {
    return fail(res, err, 'uploadClaimAttachment');
  }
};

// GET /api/expense-claims/:id/attachment
exports.downloadAttachment = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    await ensureClaimTables();
    if (!req.permissions) req.permissions = await effectivePermissions(req);
    const claimId = parseInt(req.params.id, 10);
    const [[claim]] = await db.query(
      'SELECT * FROM expense_claims WHERE claim_id = ? AND company_id = ? LIMIT 1',
      [claimId, companyId]
    );
    if (!claim) return res.status(404).json({ success: false, message: 'Claim not found.' });

    const me = await currentEmployee(req);
    if (!(await canSeeClaim(req, claim, me))) {
      return res.status(403).json({ success: false, message: 'You are not allowed to view this bill.' });
    }

    const [rows] = await db.query(
      `SELECT file_name, mime_type, file_data
       FROM expense_claim_attachments
       WHERE claim_id = ? AND company_id = ? LIMIT 1`,
      [claimId, companyId]
    );
    if (!rows.length) {
      return res.status(404).json({ success: false, message: 'No bill attached to this claim.' });
    }
    const file = rows[0];
    res.setHeader('Content-Type', file.mime_type || 'application/octet-stream');
    res.setHeader('Content-Disposition', `inline; filename="${encodeURIComponent(file.file_name)}"`);
    return res.send(file.file_data);
  } catch (err) {
    return fail(res, err, 'downloadClaimAttachment');
  }
};