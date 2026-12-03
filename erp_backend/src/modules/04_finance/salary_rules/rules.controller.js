'use strict';

const db = require('../../../config/db');
const { num } = require('../accounting/finance.utils');
const finance = require('../accounting/finance.controller');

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

exports.getSalaryRules = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    await ensureStatutoryRules(companyId);
    const [[rules]] = await db.query(
      'SELECT * FROM statutory_settings WHERE company_id = ? LIMIT 1',
      [companyId]
    );
    return res.status(200).json({
      success: true,
      can_edit: isAdminUser(req),
      data: rules || {}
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
