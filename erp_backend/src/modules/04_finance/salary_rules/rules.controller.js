'use strict';

const db = require('../../../config/db');
const { num } = require('../accounting/finance.utils');
const finance = require('../accounting/finance.controller');
const { ensureDefaultComponents } = require('../salary_components/components.controller');

const { companyIdOf, fail, writeAudit } = finance._shared;

function round2(v) {
  return Math.round((num(v) + Number.EPSILON) * 100) / 100;
}

function isAdminUser(req) {
  const role = String(req.user?.role || req.user?.roleName || '').trim().toLowerCase();
  return role.includes('admin') || role.includes('executive');
}

async function ensureStatutoryRules(companyId) {
  const alters = [
    'ALTER TABLE statutory_settings ADD COLUMN tds_enabled TINYINT(1) NOT NULL DEFAULT 0 AFTER pt_slabs_json',
    "ALTER TABLE statutory_settings ADD COLUMN tds_mode VARCHAR(30) NOT NULL DEFAULT 'SLAB' AFTER tds_enabled",
    'ALTER TABLE statutory_settings ADD COLUMN tds_default_rate DECIMAL(5,2) NOT NULL DEFAULT 0.00 AFTER tds_mode',
    'ALTER TABLE statutory_settings ADD COLUMN gratuity_enabled TINYINT(1) NOT NULL DEFAULT 0 AFTER tds_default_rate',
    'ALTER TABLE statutory_settings ADD COLUMN gratuity_rate DECIMAL(5,2) NOT NULL DEFAULT 4.81 AFTER gratuity_enabled',
    'ALTER TABLE statutory_settings ADD COLUMN gratuity_min_years INT NOT NULL DEFAULT 5 AFTER gratuity_rate',
    'ALTER TABLE statutory_settings ADD COLUMN min_wage_enabled TINYINT(1) NOT NULL DEFAULT 0 AFTER gratuity_min_years',
    'ALTER TABLE statutory_settings ADD COLUMN min_wage_amount DECIMAL(15,2) NOT NULL DEFAULT 0.00 AFTER min_wage_enabled',
    'ALTER TABLE statutory_settings ADD COLUMN statutory_bonus_enabled TINYINT(1) NOT NULL DEFAULT 0 AFTER min_wage_amount',
    'ALTER TABLE statutory_settings ADD COLUMN statutory_bonus_rate DECIMAL(5,2) NOT NULL DEFAULT 8.33 AFTER statutory_bonus_enabled',
    'ALTER TABLE statutory_settings ADD COLUMN statutory_bonus_ceiling DECIMAL(15,2) NOT NULL DEFAULT 21000.00 AFTER statutory_bonus_rate'
  ];
  for (const sql of alters) {
    try { await db.query(sql); } catch (_) {}
  }

  const defaultSlabs = JSON.stringify([
    { min: 0, max: 7500, tax: 0 },
    { min: 7501, max: 10000, tax: 175 },
    { min: 10001, max: 99999999, tax: 200 }
  ]);

  await db.query(
    `INSERT IGNORE INTO statutory_settings
      (company_id, pf_enabled, pf_employee_rate, pf_employer_rate, pf_wage_ceiling,
       esi_enabled, esi_employee_rate, esi_employer_rate, esi_wage_ceiling,
       pt_enabled, pt_slabs_json)
     VALUES (?, 1, 12.00, 12.00, 15000.00, 1, 0.75, 3.25, 21000.00, 1, ?)`,
    [companyId, defaultSlabs]
  );
}

exports.ensureStatutoryRules = ensureStatutoryRules;

async function ensureCustomRulesTable() {
  await db.query(`
    CREATE TABLE IF NOT EXISTS salary_custom_rules (
      rule_id INT AUTO_INCREMENT PRIMARY KEY,
      company_id INT NOT NULL,
      rule_name VARCHAR(100) NOT NULL,
      rule_code VARCHAR(40) NOT NULL,
      rule_category ENUM('EARNING', 'DEDUCTION') NOT NULL DEFAULT 'DEDUCTION',
      calc_mode ENUM('PERCENT_OF_BASIC', 'PERCENT_OF_GROSS', 'FIXED') NOT NULL DEFAULT 'PERCENT_OF_BASIC',
      rate_or_amount DECIMAL(15,2) NOT NULL DEFAULT 0.00,
      wage_ceiling DECIMAL(15,2) NOT NULL DEFAULT 0.00,
      is_active TINYINT(1) NOT NULL DEFAULT 1,
      created_by INT NULL,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
      UNIQUE KEY uk_scr_company_code (company_id, rule_code),
      INDEX idx_scr_company (company_id)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
  `);
}

async function syncRuleToSalaryComponent(companyId, rule, userId = null, previousCode = null) {
  await ensureDefaultComponents(companyId);
  try {
    await db.query(
      "ALTER TABLE salary_components MODIFY COLUMN calc_mode ENUM('FIXED', 'PERCENT_OF_BASIC', 'PERCENT_OF_GROSS') NOT NULL DEFAULT 'FIXED'"
    );
  } catch (_) {}

  const code = String(rule.rule_code || '').trim().toUpperCase().slice(0, 30);
  const oldCode = previousCode ? String(previousCode).trim().toUpperCase().slice(0, 30) : null;
  if (oldCode && oldCode !== code) {
    await db.query(
      'UPDATE salary_components SET code = ? WHERE company_id = ? AND code = ? AND is_statutory = 0',
      [code, companyId, oldCode]
    ).catch(() => {});
  }

  await db.query(
    `INSERT INTO salary_components
      (company_id, code, name, component_type, calc_mode, default_value, is_taxable, is_statutory, is_active, created_by)
     VALUES (?, ?, ?, ?, ?, ?, 1, 0, ?, ?)
     ON DUPLICATE KEY UPDATE
       name = VALUES(name),
       component_type = VALUES(component_type),
       calc_mode = VALUES(calc_mode),
       default_value = VALUES(default_value),
       is_active = VALUES(is_active)`,
    [
      companyId,
      code,
      String(rule.rule_name || '').trim().slice(0, 100),
      rule.rule_category,
      rule.calc_mode,
      round2(rule.rate_or_amount ?? 0),
      rule.is_active ? 1 : 0,
      userId
    ]
  );
}

exports.getSalaryRules = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    await ensureStatutoryRules(companyId);
    await ensureCustomRulesTable();
    const [[rules]] = await db.query(
      'SELECT * FROM statutory_settings WHERE company_id = ? LIMIT 1',
      [companyId]
    );
    const [customRules] = await db.query(
      'SELECT * FROM salary_custom_rules WHERE company_id = ? ORDER BY rule_id ASC',
      [companyId]
    );
    // Backfill sync any existing custom rules to salary_components so they appear in Salary Components & Templates
    for (const cr of customRules || []) {
      await syncRuleToSalaryComponent(companyId, cr, req.user?.userId || null).catch(() => {});
    }
    return res.status(200).json({
      success: true,
      can_edit: isAdminUser(req),
      data: rules || {},
      custom_rules: customRules || []
    });
  } catch (err) {
    return fail(res, err, 'getSalaryRules');
  }
};

exports.saveSalaryRules = async (req, res) => {
  const companyId = companyIdOf(req);
  if (!isAdminUser(req)) {
    return res.status(403).json({
      success: false,
      message: 'Only Admin / Super Admin can modify Statutory Salary Rules & Rates.'
    });
  }
  try {
    await ensureStatutoryRules(companyId);
    const b = req.body || {};
    const slabs = typeof b.pt_slabs_json === 'string'
      ? b.pt_slabs_json
      : JSON.stringify(Array.isArray(b.pt_slabs) ? b.pt_slabs : []);

    await db.query(
      `UPDATE statutory_settings
       SET pf_enabled = ?, pf_employee_rate = ?, pf_employer_rate = ?, pf_wage_ceiling = ?,
           esi_enabled = ?, esi_employee_rate = ?, esi_employer_rate = ?, esi_wage_ceiling = ?,
           pt_enabled = ?, pt_slabs_json = ?,
           tds_enabled = ?, tds_mode = ?, tds_default_rate = ?,
           gratuity_enabled = ?, gratuity_rate = ?, gratuity_min_years = ?,
           min_wage_enabled = ?, min_wage_amount = ?,
           statutory_bonus_enabled = ?, statutory_bonus_rate = ?, statutory_bonus_ceiling = ?
       WHERE company_id = ?`,
      [
        b.pf_enabled ? 1 : 0,
        round2(b.pf_employee_rate ?? 12),
        round2(b.pf_employer_rate ?? 12),
        round2(b.pf_wage_ceiling ?? 15000),
        b.esi_enabled ? 1 : 0,
        round2(b.esi_employee_rate ?? 0.75),
        round2(b.esi_employer_rate ?? 3.25),
        round2(b.esi_wage_ceiling ?? 21000),
        b.pt_enabled ? 1 : 0,
        slabs || '[]',
        b.tds_enabled ? 1 : 0,
        String(b.tds_mode || 'SLAB').slice(0, 30),
        round2(b.tds_default_rate ?? 0),
        b.gratuity_enabled ? 1 : 0,
        round2(b.gratuity_rate ?? 4.81),
        parseInt(b.gratuity_min_years ?? 5, 10) || 5,
        b.min_wage_enabled ? 1 : 0,
        round2(b.min_wage_amount ?? 0),
        b.statutory_bonus_enabled ? 1 : 0,
        round2(b.statutory_bonus_rate ?? 8.33),
        round2(b.statutory_bonus_ceiling ?? 21000),
        companyId
      ]
    );

    await writeAudit(null, companyId, {
      entity: 'STATUTORY_RULES',
      entityId: companyId,
      action: 'UPDATE',
      summary: 'Updated statutory salary rules & rates',
      userId: req.user.userId
    });

    return res.status(200).json({
      success: true,
      message: 'Statutory Salary Rules & Rates updated!'
    });
  } catch (err) {
    return fail(res, err, 'saveSalaryRules');
  }
};

exports.createCustomRule = async (req, res) => {
  const companyId = companyIdOf(req);
  if (!isAdminUser(req)) {
    return res.status(403).json({
      success: false,
      message: 'Only Admin / Super Admin can add Salary Rules.'
    });
  }
  try {
    await ensureCustomRulesTable();
    const b = req.body || {};
    const ruleName = String(b.rule_name || '').trim();
    const ruleCode = String(b.rule_code || '').trim().toUpperCase().replace(/\s+/g, '_');
    const ruleCategory = String(b.rule_category || 'DEDUCTION').trim().toUpperCase();
    const calcMode = String(b.calc_mode || 'PERCENT_OF_BASIC').trim().toUpperCase();

    if (!ruleName || !ruleCode) {
      return res.status(400).json({ success: false, message: 'Rule Name and Rule Code are required.' });
    }
    if (!['EARNING', 'DEDUCTION'].includes(ruleCategory)) {
      return res.status(400).json({ success: false, message: 'Rule category must be EARNING or DEDUCTION.' });
    }
    if (!['PERCENT_OF_BASIC', 'PERCENT_OF_GROSS', 'FIXED'].includes(calcMode)) {
      return res.status(400).json({ success: false, message: 'Invalid calculation mode.' });
    }

    const rateOrAmount = round2(b.rate_or_amount ?? 0);
    const wageCeiling = round2(b.wage_ceiling ?? 0);
    const isActive = b.is_active === false || b.is_active === 0 ? 0 : 1;

    const [result] = await db.query(
      `INSERT INTO salary_custom_rules
        (company_id, rule_name, rule_code, rule_category, calc_mode, rate_or_amount, wage_ceiling, is_active, created_by)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      [companyId, ruleName, ruleCode, ruleCategory, calcMode, rateOrAmount, wageCeiling, isActive, req.user.userId || null]
    );

    await syncRuleToSalaryComponent(companyId, {
      rule_name: ruleName,
      rule_code: ruleCode,
      rule_category: ruleCategory,
      calc_mode: calcMode,
      rate_or_amount: rateOrAmount,
      is_active: isActive
    }, req.user.userId || null);

    await writeAudit(null, companyId, {
      entity: 'SALARY_CUSTOM_RULE',
      entityId: result.insertId,
      action: 'CREATE',
      summary: `Added ${ruleCategory} rule ${ruleName} (${ruleCode})`,
      userId: req.user.userId
    });

    return res.status(201).json({
      success: true,
      message: 'Salary rule added successfully!',
      rule_id: result.insertId
    });
  } catch (err) {
    if (err.code === 'ER_DUP_ENTRY') {
      return res.status(409).json({
        success: false,
        message: 'A rule with this code already exists.'
      });
    }
    return fail(res, err, 'createCustomRule');
  }
};

exports.updateCustomRule = async (req, res) => {
  const companyId = companyIdOf(req);
  if (!isAdminUser(req)) {
    return res.status(403).json({
      success: false,
      message: 'Only Admin / Super Admin can update Salary Rules.'
    });
  }
  try {
    await ensureCustomRulesTable();
    const ruleId = parseInt(req.params.id, 10);
    if (!ruleId) {
      return res.status(400).json({ success: false, message: 'Invalid rule ID.' });
    }
    const b = req.body || {};
    const ruleName = String(b.rule_name || '').trim();
    const ruleCode = String(b.rule_code || '').trim().toUpperCase().replace(/\s+/g, '_');
    const ruleCategory = String(b.rule_category || 'DEDUCTION').trim().toUpperCase();
    const calcMode = String(b.calc_mode || 'PERCENT_OF_BASIC').trim().toUpperCase();

    if (!ruleName || !ruleCode) {
      return res.status(400).json({ success: false, message: 'Rule Name and Rule Code are required.' });
    }
    if (!['EARNING', 'DEDUCTION'].includes(ruleCategory)) {
      return res.status(400).json({ success: false, message: 'Rule category must be EARNING or DEDUCTION.' });
    }
    if (!['PERCENT_OF_BASIC', 'PERCENT_OF_GROSS', 'FIXED'].includes(calcMode)) {
      return res.status(400).json({ success: false, message: 'Invalid calculation mode.' });
    }

    const rateOrAmount = round2(b.rate_or_amount ?? 0);
    const wageCeiling = round2(b.wage_ceiling ?? 0);
    const isActive = b.is_active === false || b.is_active === 0 ? 0 : 1;

    const [[prevRule]] = await db.query(
      'SELECT rule_code FROM salary_custom_rules WHERE rule_id = ? AND company_id = ? LIMIT 1',
      [ruleId, companyId]
    );

    const [result] = await db.query(
      `UPDATE salary_custom_rules
       SET rule_name = ?, rule_code = ?, rule_category = ?, calc_mode = ?,
           rate_or_amount = ?, wage_ceiling = ?, is_active = ?
       WHERE rule_id = ? AND company_id = ?`,
      [ruleName, ruleCode, ruleCategory, calcMode, rateOrAmount, wageCeiling, isActive, ruleId, companyId]
    );
    if (result.affectedRows === 0) {
      return res.status(404).json({ success: false, message: 'Salary rule not found.' });
    }

    await syncRuleToSalaryComponent(companyId, {
      rule_name: ruleName,
      rule_code: ruleCode,
      rule_category: ruleCategory,
      calc_mode: calcMode,
      rate_or_amount: rateOrAmount,
      is_active: isActive
    }, req.user.userId || null, prevRule?.rule_code || null);

    await writeAudit(null, companyId, {
      entity: 'SALARY_CUSTOM_RULE',
      entityId: ruleId,
      action: 'UPDATE',
      summary: `Updated ${ruleCategory} rule ${ruleName} (${ruleCode})`,
      userId: req.user.userId
    });

    return res.status(200).json({ success: true, message: 'Salary rule updated!' });
  } catch (err) {
    if (err.code === 'ER_DUP_ENTRY') {
      return res.status(409).json({
        success: false,
        message: 'A rule with this code already exists.'
      });
    }
    return fail(res, err, 'updateCustomRule');
  }
};

exports.deleteCustomRule = async (req, res) => {
  const companyId = companyIdOf(req);
  if (!isAdminUser(req)) {
    return res.status(403).json({
      success: false,
      message: 'Only Admin / Super Admin can delete Salary Rules.'
    });
  }
  try {
    await ensureCustomRulesTable();
    const ruleId = parseInt(req.params.id, 10);
    if (!ruleId) {
      return res.status(400).json({ success: false, message: 'Invalid rule ID.' });
    }
    const [[prevRule]] = await db.query(
      'SELECT rule_code FROM salary_custom_rules WHERE rule_id = ? AND company_id = ? LIMIT 1',
      [ruleId, companyId]
    );
    const [result] = await db.query(
      'DELETE FROM salary_custom_rules WHERE rule_id = ? AND company_id = ?',
      [ruleId, companyId]
    );
    if (result.affectedRows === 0) {
      return res.status(404).json({ success: false, message: 'Salary rule not found.' });
    }
    if (prevRule?.rule_code) {
      await db.query(
        'DELETE FROM salary_components WHERE company_id = ? AND code = ? AND is_statutory = 0',
        [companyId, String(prevRule.rule_code).trim().toUpperCase().slice(0, 30)]
      ).catch(() => {});
    }
    await writeAudit(null, companyId, {
      entity: 'SALARY_CUSTOM_RULE',
      entityId: ruleId,
      action: 'DELETE',
      summary: `Deleted custom salary rule #${ruleId}`,
      userId: req.user.userId
    });
    return res.status(200).json({ success: true, message: 'Salary rule deleted!' });
  } catch (err) {
    return fail(res, err, 'deleteCustomRule');
  }
};
