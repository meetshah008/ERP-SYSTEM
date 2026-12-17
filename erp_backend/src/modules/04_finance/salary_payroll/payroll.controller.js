'use strict';

const db = require('../../../config/db');
const { num } = require('../accounting/finance.utils');
const finance = require('../accounting/finance.controller');
const { effectivePermissions } = require('../../../utils/auth');

const {
  companyIdOf,
  fail,
  seedDefaultAccountsIfEmpty,
  ensureActiveFinancialYear,
  postVoucher,
  reverseAndCancelVoucher,
  accountIdByCode,
  writeAudit
} = finance._shared;

function round2(v) {
  return Math.round((num(v) + Number.EPSILON) * 100) / 100;
}

async function ensurePayrollSetup(companyId) {
  await seedDefaultAccountsIfEmpty(companyId);

  // Add extra columns needed for period dates, snapshots, category & payment tracking
  const alters = [
    "ALTER TABLE payroll_runs ADD COLUMN period_start DATE NULL AFTER pay_month",
    "ALTER TABLE payroll_runs ADD COLUMN period_end DATE NULL AFTER period_start",
    "ALTER TABLE payroll_runs ADD COLUMN payment_date DATE NULL AFTER period_end",
    "ALTER TABLE payroll_runs ADD COLUMN description VARCHAR(255) NULL AFTER payment_date",
    "ALTER TABLE payroll_runs ADD COLUMN status_reason VARCHAR(255) NULL AFTER description",
    "ALTER TABLE payroll_runs MODIFY COLUMN status ENUM('DRAFT','CALCULATED','UNDER_REVIEW','APPROVED','PAID','ON_HOLD','LOCKED','CANCELLED') NOT NULL DEFAULT 'DRAFT'",
    "ALTER TABLE payroll_run_employees ADD COLUMN department_name VARCHAR(100) NULL AFTER structure_id",
    "ALTER TABLE payroll_run_employees ADD COLUMN category_name VARCHAR(100) NULL AFTER department_name",
    "ALTER TABLE payroll_run_employees ADD COLUMN template_name VARCHAR(100) NULL AFTER category_name",
    "ALTER TABLE payroll_run_employees ADD COLUMN monthly_gross DECIMAL(15,2) NOT NULL DEFAULT 0.00 AFTER salary_type",
    "ALTER TABLE payroll_run_employees ADD COLUMN arrears_amount DECIMAL(15,2) NOT NULL DEFAULT 0.00 AFTER bonus_amount",
    "ALTER TABLE payroll_run_employees ADD COLUMN breakup_snapshot_json LONGTEXT NULL AFTER adjustment_note",
    "ALTER TABLE payroll_run_employees ADD COLUMN hold_reason VARCHAR(255) NULL AFTER payment_status",
    "ALTER TABLE payroll_run_employees MODIFY COLUMN payment_status ENUM('PENDING','UNPAID','PARTIAL','PAID','FAILED','ON_HOLD') NOT NULL DEFAULT 'PENDING'",
    "ALTER TABLE salary_payments ADD COLUMN payment_status ENUM('PENDING','PAID','FAILED','ON_HOLD') NOT NULL DEFAULT 'PAID' AFTER voucher_id",
    "ALTER TABLE salary_payments ADD COLUMN notes VARCHAR(255) NULL AFTER payment_status"
  ];
  for (const sql of alters) {
    try { await db.query(sql); } catch (_) {}
  }

  await db.query(
    `INSERT IGNORE INTO payroll_settings (company_id, days_in_month_mode, standard_shift_hours, ot_multiplier, late_grace_count, late_deduction_days)
     VALUES (?, 'CALENDAR_DAYS', 8.00, 1.50, 3, 0.50)`,
    [companyId]
  );

  const defaultSlabs = JSON.stringify([
    { min: 0, max: 7500, tax: 0 },
    { min: 7501, max: 10000, tax: 175 },
    { min: 10001, max: 99999999, tax: 200 }
  ]);
  await db.query(
    `INSERT IGNORE INTO statutory_settings (company_id, pf_enabled, pf_employee_rate, pf_employer_rate, pf_wage_ceiling, esi_enabled, esi_employee_rate, esi_employer_rate, esi_wage_ceiling, pt_enabled, pt_slabs_json)
     VALUES (?, 1, 12.00, 12.00, 15000.00, 1, 0.75, 3.25, 21000.00, 1, ?)`,
    [companyId, defaultSlabs]
  );
    try {
      await db.query(
        'ALTER TABLE payroll_run_employees ADD COLUMN reimbursement_amount DECIMAL(15,2) NOT NULL DEFAULT 0.00 AFTER manual_adjustment'
      );
    } catch (_) {}
}

function calcPtFromSlabs(gross, slabsJson) {
  try {
    const slabs = Array.isArray(slabsJson) ? slabsJson : JSON.parse(slabsJson || '[]');
    for (const s of slabs) {
      if (gross >= num(s.min) && gross <= num(s.max)) return round2(num(s.tax));
    }
  } catch (_) {}
  return 0;
}

function daysBetween(startStr, endStr) {
  const s = new Date(`${startStr}T00:00:00Z`);
  const e = new Date(`${endStr}T00:00:00Z`);
  return Math.max(1, Math.round((e - s) / 86400000) + 1);
}

// 1. GET /api/payroll/processing/settings
exports.getSettings = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    await ensurePayrollSetup(companyId);
    const [[payroll]] = await db.query('SELECT * FROM payroll_settings WHERE company_id = ? LIMIT 1', [companyId]);
    const [[statutory]] = await db.query('SELECT * FROM statutory_settings WHERE company_id = ? LIMIT 1', [companyId]);
    const [banks] = await db.query(
      `SELECT account_id AS bank_account_id, account_name, account_code
       FROM finance_account
       WHERE company_id = ? AND sub_group = 'Cash & Bank' AND is_active = 1
       ORDER BY account_code ASC`,
      [companyId]
    );
    return res.status(200).json({ success: true, data: { payroll, statutory, banks } });
  } catch (err) {
    return fail(res, err, 'getPayrollSettings');
  }
};

// 2. PUT /api/payroll/processing/settings
exports.saveSettings = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    await ensurePayrollSetup(companyId);
    const { payroll = {}, statutory = {} } = req.body || {};
    await db.query(
      `UPDATE payroll_settings
       SET days_in_month_mode = ?, standard_shift_hours = ?, ot_multiplier = ?, ot_fixed_hourly_rate = ?,
           late_grace_count = ?, late_deduction_days = ?, early_going_deduction_days = ?
       WHERE company_id = ?`,
      [
        payroll.days_in_month_mode || 'CALENDAR_DAYS',
        num(payroll.standard_shift_hours || 8),
        num(payroll.ot_multiplier || 1.5),
        num(payroll.ot_fixed_hourly_rate || 0),
        parseInt(payroll.late_grace_count ?? 3, 10),
        num(payroll.late_deduction_days ?? 0.5),
        num(payroll.early_going_deduction_days ?? 0.5),
        companyId
      ]
    );
    await db.query(
      `UPDATE statutory_settings
       SET pf_enabled = ?, pf_employee_rate = ?, pf_employer_rate = ?, pf_wage_ceiling = ?,
           esi_enabled = ?, esi_employee_rate = ?, esi_employer_rate = ?, esi_wage_ceiling = ?,
           pt_enabled = ?, pt_slabs_json = ?
       WHERE company_id = ?`,
      [
        statutory.pf_enabled ? 1 : 0,
        num(statutory.pf_employee_rate ?? 12),
        num(statutory.pf_employer_rate ?? 12),
        num(statutory.pf_wage_ceiling ?? 15000),
        statutory.esi_enabled ? 1 : 0,
        num(statutory.esi_employee_rate ?? 0.75),
        num(statutory.esi_employer_rate ?? 3.25),
        num(statutory.esi_wage_ceiling ?? 21000),
        statutory.pt_enabled ? 1 : 0,
        typeof statutory.pt_slabs_json === 'string'
          ? statutory.pt_slabs_json
          : JSON.stringify(statutory.pt_slabs_json || []),
        companyId
      ]
    );
    return res.status(200).json({ success: true, message: 'Payroll & statutory rules updated!' });
  } catch (err) {
    return fail(res, err, 'savePayrollSettings');
  }
};

// Core calculation for all active employees in a payroll run
async function calculateRunEmployees(conn, companyId, run, userId) {
  const [[pSet]] = await conn.query('SELECT * FROM payroll_settings WHERE company_id = ? LIMIT 1', [companyId]);
  const [[aSet]] = await conn.query('SELECT * FROM attendance_settings WHERE company_id = ? LIMIT 1', [companyId]).catch(() => [[]]);
  const [[sSet]] = await conn.query('SELECT * FROM statutory_settings WHERE company_id = ? LIMIT 1', [companyId]);

  const startStr = run.period_start instanceof Date
    ? run.period_start.toISOString().slice(0, 10)
    : String(run.period_start || `${run.pay_year}-${String(run.pay_month).padStart(2, '0')}-01`).slice(0, 10);
  const endStr = run.period_end instanceof Date
    ? run.period_end.toISOString().slice(0, 10)
    : String(run.period_end || new Date(Date.UTC(run.pay_year, run.pay_month, 0)).toISOString().slice(0, 10)).slice(0, 10);

  const calendarDays = daysBetween(startStr, endStr);

  // Holidays & Weekly Offs in period
  const [holidays] = await conn.query(
    `SELECT DATE_FORMAT(holiday_date, '%Y-%m-%d') AS d FROM att_master_holiday
     WHERE company_id = ? AND holiday_date BETWEEN ? AND ?`,
    [companyId, startStr, endStr]
  ).catch(() => [[]]);
  const holidaySet = new Set(holidays.map((h) => h.d));

  const [weeklyOffRows] = await conn.query(
    'SELECT off_days FROM att_master_weekly_off WHERE company_id = ? LIMIT 1',
    [companyId]
  ).catch(() => [[]]);
  const offDaysStr = String(weeklyOffRows[0]?.off_days || 'Sunday').toLowerCase();
  const dayNames = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'];

  let weeklyOffCount = 0;
  for (let i = 0; i < calendarDays; i++) {
    const d = new Date(`${startStr}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + i);
    const iso = d.toISOString().slice(0, 10);
    if (!holidaySet.has(iso) && offDaysStr.includes(dayNames[d.getUTCDay()])) {
      weeklyOffCount += 1;
    }
  }
  const workingDays = pSet.days_in_month_mode === 'FIXED_30'
    ? 30
    : (pSet.days_in_month_mode === 'WORKING_DAYS'
        ? Math.max(1, calendarDays - holidaySet.size - weeklyOffCount)
        : calendarDays);

  // Active employees + assigned salary structure + template + department
  const [employees] = await conn.query(
    `SELECT e.employee_id, e.emp_code, e.full_name, e.salary_base,
            d.name AS department_name,
            s.structure_id, s.template_id, t.template_name, s.salary_type,
            s.base_pay, s.gross_monthly, s.pf_applicable, s.esi_applicable, s.pt_applicable, s.tds_monthly,
            t.basic_percent, t.hra_percent, t.da_percent, t.conveyance_fixed, t.custom_allowances_json,
            t.pf_employer_applicable, t.esi_employer_applicable
     FROM EMPLOYEE e
     LEFT JOIN DEPARTMENT d ON d.department_id = e.department_id
     -- LEFT JOIN hr_categories hc ON hc.category_id = e.hr_category_id AND hc.company_id = e.company_id
     LEFT JOIN employee_salary_structures s
       ON s.employee_id = e.employee_id AND s.company_id = e.company_id AND s.is_current = 1
     LEFT JOIN salary_templates t ON t.template_id = s.template_id
     WHERE e.company_id = ? AND LOWER(COALESCE(e.status, 'active')) = 'active'
       ${run.department_id ? 'AND e.department_id = ?' : ''}
     ORDER BY e.full_name ASC`,
    run.department_id ? [companyId, run.department_id] : [companyId]
  );

  // Preserve any manual adjustments already entered on this run before recalculate
  const [existingLines] = await conn.query(
    'SELECT employee_id, bonus_amount, arrears_amount, advance_recovery, manual_adjustment, adjustment_note, payment_status, hold_reason FROM payroll_run_employees WHERE run_id = ?',
    [run.run_id]
  );
  const prevMap = Object.fromEntries(existingLines.map((x) => [x.employee_id, x]));

  const [leaveTypes] = await conn.query(
    'SELECT leave_name, leave_code, is_paid FROM att_master_leave_type WHERE company_id = ?',
    [companyId]
  ).catch(() => [[]]);
  const paidLeaveMap = {};
  for (const lt of leaveTypes) {
    paidLeaveMap[String(lt.leave_name || '').toLowerCase()] = lt.is_paid === 1;
    paidLeaveMap[String(lt.leave_code || '').toLowerCase()] = lt.is_paid === 1;
  }

  let totGross = 0;
  let totDed = 0;
  let totEmpContrib = 0;
  let totNet = 0;

  for (const emp of employees) {
    const monthlyGross = round2(num(emp.gross_monthly) > 0 ? emp.gross_monthly : num(emp.salary_base));

    // Attendance aggregation
    const [attRows] = await conn.query(
      `SELECT status, overtime_hours FROM ATTENDANCE
       WHERE employee_id = ? AND work_date BETWEEN ? AND ?`,
      [emp.employee_id, startStr, endStr]
    ).catch(() => [[]]);

    let presentDays = 0;
    let halfDays = 0;
    let absentDays = 0;
    let lateMarks = 0;
    let otHours = 0;

    for (const a of attRows) {
      const st = String(a.status || '').toLowerCase();
      otHours += num(a.overtime_hours);
      if (st === 'present' || st === 'on time') presentDays += 1;
      else if (st === 'late') { presentDays += 1; lateMarks += 1; }
      else if (st.includes('half')) { halfDays += 1; presentDays += 0.5; }
      else if (st === 'absent') absentDays += 1;
    }

    // Approved leaves overlapping period
    const [leaveRows] = await conn.query(
      `SELECT leave_type,
              DATE_FORMAT(start_date, '%Y-%m-%d') AS start_date,
              DATE_FORMAT(end_date, '%Y-%m-%d') AS end_date,
              total_days
       FROM LEAVE_REQUEST
       WHERE employee_id = ? AND status = 'APPROVED' AND start_date <= ? AND end_date >= ?`,
      [emp.employee_id, endStr, startStr]
    ).catch(() => [[]]);

    let paidLeaveDays = 0;
    let unpaidLeaveDays = 0;
    for (const lv of leaveRows) {
      const lvStart = String(lv.start_date || '').slice(0, 10);
      const lvEnd = String(lv.end_date || '').slice(0, 10);
      const s = lvStart > startStr ? lvStart : startStr;
      const e = lvEnd < endStr ? lvEnd : endStr;
      const dCount = daysBetween(s, e);
      const key = String(lv.leave_type || '').toLowerCase();
      const isPaid = paidLeaveMap[key] !== undefined ? paidLeaveMap[key] : !key.includes('unpaid') && !key.includes('lwp');
      if (isPaid) paidLeaveDays += dCount;
      else unpaidLeaveDays += dCount;
    }

    // Late penalty synced from Attendance Setting & Rules (fallback to payroll_settings)
    const lateRuleEnabled = aSet ? Number(aSet.enable_late_warning_quota ?? 1) === 1 : true;
    const grace = aSet
      ? parseInt(aSet.late_warning_limit ?? 3, 10)
      : parseInt(pSet.late_grace_count || 3, 10);
    let penaltyPerLate = num(pSet.late_deduction_days || 0);
    if (aSet) {
      const act = String(aSet.late_penalty_action || '').toLowerCase();
      if (act.includes('half')) penaltyPerLate = 0.5;
      else if (act.includes('short')) penaltyPerLate = 0.25;
      else if (act.includes('absent') || act.includes('full')) penaltyPerLate = 1.0;
    }
    const excessLates = lateRuleEnabled ? Math.max(0, lateMarks - grace) : 0;
    const latePenaltyDays = round2(excessLates * penaltyPerLate);

    // If no attendance logged at all, default to workingDays minus unpaid leaves (Accounts can review/override)
    const hasAttendance = attRows.length > 0;
    const effectivePresent = hasAttendance ? presentDays : Math.max(0, workingDays - unpaidLeaveDays - paidLeaveDays);
    const lopDays = round2(unpaidLeaveDays + (hasAttendance ? absentDays : 0) + latePenaltyDays);
    const payableDays = round2(Math.max(0, workingDays - lopDays));
    const perDayRate = workingDays > 0 ? monthlyGross / workingDays : 0;
    const attendanceDeduction = round2(Math.min(monthlyGross, lopDays * perDayRate));

    // Structure items breakup
    let basic = round2((monthlyGross * num(emp.basic_percent || 50)) / 100);
    let hra = round2((basic * num(emp.hra_percent || 40)) / 100);
    let da = round2((basic * num(emp.da_percent ?? 0)) / 100);
    let conv = round2(Math.min(num(emp.conveyance_fixed || 1600), Math.max(0, monthlyGross - basic - hra - da)));
    let customList = [];
    try { customList = JSON.parse(emp.custom_allowances_json || '[]'); } catch (_) {}
    let customAmt = 0;
    for (const c of customList) customAmt = round2(customAmt + num(c.amount));

    // Linked salary_components from employee_salary_structure_items
    const [structItems] = emp.structure_id ? await conn.query(
      `SELECT esi.*, sc.code, sc.name, sc.component_type
       FROM employee_salary_structure_items esi
       JOIN salary_components sc ON sc.component_id = esi.component_id
       WHERE esi.structure_id = ?`,
      [emp.structure_id]
    ) : [[]];

    const otherEarnings = [];
    const otherDeductions = [];
    const coreCodes = new Set(['BASIC', 'HRA', 'DA', 'CONV', 'SPECIAL', 'PF_EE', 'ESI_EE', 'PT', 'TDS']);

    for (const si of structItems) {
      const code = String(si.code || '').toUpperCase();
      if (coreCodes.has(code)) continue;
      if (si.component_type === 'EARNING') {
        otherEarnings.push({ name: si.name, code, amount: round2(si.computed_amount) });
      } else if (si.component_type === 'DEDUCTION') {
        otherDeductions.push({ name: si.name, code, amount: round2(si.computed_amount) });
      }
    }
    const otherEarnSum = round2(otherEarnings.reduce((s, x) => s + x.amount, 0));
    const otherDedSum = round2(otherDeductions.reduce((s, x) => s + x.amount, 0));
    const special = round2(Math.max(0, monthlyGross - basic - hra - da - conv - customAmt - otherEarnSum));

    // Overtime synced from Attendance Setting & Rules (fallback to payroll_settings)
    const otFixed = aSet && num(aSet.overtime_fixed_hourly_rate) > 0
      ? num(aSet.overtime_fixed_hourly_rate)
      : num(pSet.ot_fixed_hourly_rate);
    const otMult = aSet && num(aSet.overtime_rate_multiplier) > 0
      ? num(aSet.overtime_rate_multiplier)
      : num(pSet.ot_multiplier || 1.5);
    const shiftHrs = aSet && num(aSet.full_day_minutes) > 0
      ? num(aSet.full_day_minutes) / 60
      : Math.max(1, num(pSet.standard_shift_hours || 8));
    const hourlyRate = otFixed > 0
      ? otFixed
      : (perDayRate / shiftHrs) * otMult;
    const otAmount = round2(otHours * hourlyRate);

    const prev = prevMap[emp.employee_id] || {};
    const bonusAmount = round2(prev.bonus_amount || 0);
    const arrearsAmount = round2(prev.arrears_amount || 0);
    const advanceRecovery = round2(prev.advance_recovery || 0);
    const manualAdjustment = round2(prev.manual_adjustment || 0);
        const [[claimRow]] = await conn.query(
          `SELECT COALESCE(SUM(amount), 0) AS total
           FROM expense_claims
           WHERE company_id = ? AND employee_id = ?
             AND status = 'APPROVED' AND payroll_run_id IS NULL
             AND expense_date <= ?`,
          [companyId, emp.employee_id, endStr]
        ).catch(() => [[{ total: 0 }]]);
        const reimbursementAmount = round2(claimRow?.total || 0);

    const grossEarnings = round2(monthlyGross + otAmount + bonusAmount + arrearsAmount + manualAdjustment);

//       // Read statutory deductions from Admin-managed Salary Rules & Rates (statutory_settings)
//       const [[sSet]] = await conn.query('SELECT * FROM statutory_settings WHERE company_id = ? LIMIT 1', [companyId]);

       const pfBase = Math.min(basic, num(sSet?.pf_wage_ceiling || 15000));
       const pfEmployee = (sSet?.pf_enabled && emp.pf_applicable)
         ? round2((pfBase * num(sSet.pf_employee_rate ?? 12)) / 100)
         : 0;
       const pfEmployer = (sSet?.pf_enabled && (emp.pf_employer_applicable ?? emp.pf_applicable))
         ? round2((pfBase * num(sSet.pf_employer_rate ?? 12)) / 100)
         : 0;

       const esiCeiling = num(sSet?.esi_wage_ceiling || 21000);
       const esiEligible = esiCeiling <= 0 || monthlyGross <= esiCeiling;
       const esiEmployee = (sSet?.esi_enabled && emp.esi_applicable && esiEligible)
         ? round2((grossEarnings * num(sSet.esi_employee_rate ?? 0.75)) / 100)
         : 0;
       const esiEmployer = (sSet?.esi_enabled && (emp.esi_employer_applicable ?? emp.esi_applicable) && esiEligible)
         ? round2((grossEarnings * num(sSet.esi_employer_rate ?? 3.25)) / 100)
         : 0;


       const ptAmount = (sSet?.pt_enabled && emp.pt_applicable)
         ? calcPtFromSlabs(grossEarnings, sSet.pt_slabs_json)
         : 0;
       const tdsAmount = round2(
         num(emp.tds_monthly) > 0
           ? emp.tds_monthly
           : (sSet?.tds_enabled ? round2((grossEarnings * num(sSet.tds_default_rate || 0)) / 100) : 0)
       );

           const totalDeductions = round2(
             attendanceDeduction + pfEmployee + esiEmployee + ptAmount + tdsAmount + advanceRecovery + otherDedSum
           );
          const netPayable = round2(Math.max(0, grossEarnings - totalDeductions + reimbursementAmount));

           const snapshot = JSON.stringify({
             calculated_at: new Date().toISOString(),
             period: { start: startStr, end: endStr, working_days: workingDays },
             earnings: {
               basic,
               hra,
               da,
               conveyance: conv,
               custom_allowances: customList,
               special_allowance: special,
               other_earnings: otherEarnings,
               overtime_amount: otAmount,
               bonus_amount: bonusAmount,
               arrears_amount: arrearsAmount,
               manual_adjustment: manualAdjustment,
               reimbursement_amount: reimbursementAmount,
             },
             deductions: {
               unpaid_leave_and_attendance: attendanceDeduction,
               pf_employee: pfEmployee,
               esi_employee: esiEmployee,
               pt_amount: ptAmount,
               tds_amount: tdsAmount,
               loan_advance_recovery: advanceRecovery,
               other_deductions: otherDeductions
             },
             employer_contributions: {
               pf_employer: pfEmployer,
               esi_employer: esiEmployer
             },
             summary: {
               monthly_gross: monthlyGross,
               gross_earnings: grossEarnings,
               total_deductions: totalDeductions,
               net_payable: netPayable
             }
           });

           await conn.query(
             `INSERT INTO payroll_run_employees
               (company_id, run_id, employee_id, structure_id, department_name, category_name, template_name,
                salary_type, monthly_gross, total_days, working_days, present_days, absent_days, half_days,
                paid_leave_days, unpaid_leave_days, weekly_off_days, holiday_days, late_marks, late_penalty_days,
                payable_days, overtime_hours, overtime_amount, bonus_amount, arrears_amount, manual_adjustment,reimbursement_amount,
                adjustment_note, breakup_snapshot_json, gross_earnings, pf_employee, pf_employer,
                esi_employee, esi_employer, pt_amount, tds_amount, advance_recovery, attendance_deduction,
                total_deductions, net_payable, payment_status, hold_reason, created_by)
              VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,?,?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
              ON DUPLICATE KEY UPDATE
                structure_id = VALUES(structure_id),
                department_name = VALUES(department_name),
                category_name = VALUES(category_name),
                template_name = VALUES(template_name),
                monthly_gross = VALUES(monthly_gross),
                working_days = VALUES(working_days),
                present_days = VALUES(present_days),
                absent_days = VALUES(absent_days),
                half_days = VALUES(half_days),
                paid_leave_days = VALUES(paid_leave_days),
                unpaid_leave_days = VALUES(unpaid_leave_days),
                late_marks = VALUES(late_marks),
                late_penalty_days = VALUES(late_penalty_days),
                payable_days = VALUES(payable_days),
                overtime_hours = VALUES(overtime_hours),
                overtime_amount = VALUES(overtime_amount),
                breakup_snapshot_json = VALUES(breakup_snapshot_json),
                gross_earnings = VALUES(gross_earnings),
                pf_employee = VALUES(pf_employee),
                pf_employer = VALUES(pf_employer),
                esi_employee = VALUES(esi_employee),
                esi_employer = VALUES(esi_employer),
                pt_amount = VALUES(pt_amount),
                tds_amount = VALUES(tds_amount),
                attendance_deduction = VALUES(attendance_deduction),
                total_deductions = VALUES(total_deductions),
                reimbursement_amount = VALUES(reimbursement_amount),
                net_payable = VALUES(net_payable)`,
             [
               companyId, run.run_id, emp.employee_id, emp.structure_id || null,
               emp.department_name || '-', emp.category_name || '-', emp.template_name || 'Not Assigned',
               emp.salary_type || 'MONTHLY', monthlyGross, calendarDays, workingDays,
               round2(effectivePresent), absentDays, halfDays, paidLeaveDays, unpaidLeaveDays,
               weeklyOffCount, holidaySet.size, lateMarks, latePenaltyDays, payableDays,
               round2(otHours), otAmount, bonusAmount, arrearsAmount, manualAdjustment,reimbursementAmount,
               prev.adjustment_note || null, snapshot, grossEarnings, pfEmployee, pfEmployer,
               esiEmployee, esiEmployer, ptAmount, tdsAmount, advanceRecovery, attendanceDeduction,
               totalDeductions, netPayable, prev.payment_status || 'PENDING', prev.hold_reason || null, userId
             ]
           );

           totGross = round2(totGross + grossEarnings);
           totDed = round2(totDed + totalDeductions);
           totEmpContrib = round2(totEmpContrib + pfEmployer + esiEmployer);
           totNet = round2(totNet + netPayable);
         }

         await conn.query(
           `UPDATE payroll_runs
            SET status = 'CALCULATED', total_employees = ?, total_gross = ?, total_deductions = ?,
                total_employer_contrib = ?, total_net_pay = ?
            WHERE run_id = ? AND company_id = ?`,
           [employees.length, totGross, totDed, totEmpContrib, totNet, run.run_id, companyId]
         );
       }

// 3. GET /api/payroll/processing/runs
exports.listRuns = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    await ensurePayrollSetup(companyId);
    const [runs] = await db.query(
      `SELECT r.*, d.name AS department_name
       FROM payroll_runs r
       LEFT JOIN DEPARTMENT d ON d.department_id = r.department_id
       WHERE r.company_id = ?
       ORDER BY r.pay_year DESC, r.pay_month DESC, r.run_id DESC`,
      [companyId]
    );
    return res.status(200).json({ success: true, data: runs });
  } catch (err) {
    return fail(res, err, 'listPayrollRuns');
  }
};

// 4. POST /api/payroll/processing/runs
exports.createRun = async (req, res) => {
  const companyId = companyIdOf(req);
  const conn = await db.getConnection();
  try {
    await ensurePayrollSetup(companyId);
    const {
      pay_year,
      pay_month,
      period_start,
      period_end,
      payment_date,
      description = '',
      department_id = null
    } = req.body || {};

    const yr = parseInt(pay_year, 10);
    const mo = parseInt(pay_month, 10);
    if (!yr || mo < 1 || mo > 12) {
      return res.status(400).json({ success: false, message: 'Valid Payroll Month and Year are required.' });
    }

    const [dup] = await conn.query(
      `SELECT run_id, run_code FROM payroll_runs
       WHERE company_id = ? AND pay_year = ? AND pay_month = ?
         AND COALESCE(department_id, 0) = ? AND status != 'CANCELLED' LIMIT 1`,
      [companyId, yr, mo, department_id ? parseInt(department_id, 10) : 0]
    );
    if (dup.length) {
      return res.status(409).json({
        success: false,
        message: `Payroll run (${dup[0].run_code}) already exists for ${mo}/${yr}.`
      });
    }

    const defStart = `${yr}-${String(mo).padStart(2, '0')}-01`;
    const defEnd = new Date(Date.UTC(yr, mo, 0)).toISOString().slice(0, 10);
    const runCode = `PAY-${yr}-${String(mo).padStart(2, '0')}-${Date.now().toString().slice(-4)}`;

    await conn.beginTransaction();
    const [ins] = await conn.query(
      `INSERT INTO payroll_runs
        (company_id, run_code, pay_year, pay_month, period_start, period_end, payment_date, description, department_id, status, created_by)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'DRAFT', ?)`,
      [companyId, runCode, yr, mo, period_start || defStart, period_end || defEnd, payment_date || null, String(description || '').slice(0, 255), department_id || null, req.user.userId]
    );

    const [[newRun]] = await conn.query('SELECT * FROM payroll_runs WHERE run_id = ?', [ins.insertId]);
    await calculateRunEmployees(conn, companyId, newRun, req.user.userId);
    await writeAudit(conn, companyId, {
      entity: 'PAYROLL_RUN',
      entityId: ins.insertId,
      action: 'CREATE',
      summary: `Created & calculated payroll run ${runCode}`,
      userId: req.user.userId
    });
    await conn.commit();
    return res.status(201).json({ success: true, message: `Payroll ${runCode} calculated!`, run_id: ins.insertId });
  } catch (err) {
    await conn.rollback();
    return fail(res, err, 'createPayrollRun');
  } finally {
    conn.release();
  }
};

// 5. GET /api/payroll/processing/runs/:id
exports.getRunDetail = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    await ensurePayrollSetup(companyId);
    const runId = parseInt(req.params.id, 10);
    const [[run]] = await db.query('SELECT * FROM payroll_runs WHERE run_id = ? AND company_id = ? LIMIT 1', [runId, companyId]);
    if (!run) return res.status(404).json({ success: false, message: 'Payroll run not found.' });

    const [employees] = await db.query(
      `SELECT pre.*, e.emp_code, e.full_name, e.bank_name, e.bank_account_no, e.bank_ifsc
       FROM payroll_run_employees pre
       JOIN EMPLOYEE e ON e.employee_id = pre.employee_id
       WHERE pre.run_id = ? AND pre.company_id = ?
       ORDER BY e.full_name ASC`,
      [runId, companyId]
    );
    return res.status(200).json({ success: true, data: { run, employees } });
  } catch (err) {
    return fail(res, err, 'getPayrollRunDetail');
  }
};

// 6. PUT /api/payroll/processing/runs/:runId/employees/:runEmpId (Edit adjustments before approval)
exports.updateRunEmployee = async (req, res) => {
  const companyId = companyIdOf(req);
  const conn = await db.getConnection();
  try {
    const runId = parseInt(req.params.runId, 10);
    const runEmpId = parseInt(req.params.runEmpId, 10);
    const [[run]] = await conn.query('SELECT * FROM payroll_runs WHERE run_id = ? AND company_id = ? LIMIT 1', [runId, companyId]);
    if (!run) return res.status(404).json({ success: false, message: 'Payroll run not found.' });
    if (['APPROVED', 'PAID', 'LOCKED'].includes(run.status)) {
      return res.status(400).json({ success: false, message: 'Approved/Paid payroll cannot be modified. Reopen first.' });
    }

    const { bonus_amount = 0, arrears_amount = 0, advance_recovery = 0, manual_adjustment = 0, adjustment_note = '', on_hold = false, hold_reason = '' } = req.body || {};
    await conn.beginTransaction();
    await conn.query(
      `UPDATE payroll_run_employees
       SET bonus_amount = ?, arrears_amount = ?, advance_recovery = ?, manual_adjustment = ?, adjustment_note = ?,
           payment_status = ?, hold_reason = ?
       WHERE run_emp_id = ? AND run_id = ? AND company_id = ?`,
      [
        round2(bonus_amount), round2(arrears_amount), round2(advance_recovery), round2(manual_adjustment),
        String(adjustment_note || '').slice(0, 255),
        on_hold ? 'ON_HOLD' : 'PENDING',
        on_hold ? String(hold_reason || '').slice(0, 255) : null,
        runEmpId, runId, companyId
      ]
    );
    await calculateRunEmployees(conn, companyId, run, req.user.userId);
    await conn.commit();
    return res.status(200).json({ success: true, message: 'Employee payroll adjusted & recalculated!' });
  } catch (err) {
    await conn.rollback();
    return fail(res, err, 'updateRunEmployee');
  } finally {
    conn.release();
  }
};

// 7. POST /api/payroll/processing/runs/:id/recalculate
exports.recalculateRun = async (req, res) => {
  const companyId = companyIdOf(req);
  const conn = await db.getConnection();
  try {
    const runId = parseInt(req.params.id, 10);
    const [[run]] = await conn.query('SELECT * FROM payroll_runs WHERE run_id = ? AND company_id = ? LIMIT 1', [runId, companyId]);
    if (!run) return res.status(404).json({ success: false, message: 'Payroll run not found.' });
    if (['APPROVED', 'PAID', 'LOCKED'].includes(run.status)) {
      return res.status(400).json({ success: false, message: 'Approved payroll cannot be recalculated.' });
    }
    await conn.beginTransaction();
    await calculateRunEmployees(conn, companyId, run, req.user.userId);
    await conn.commit();
    return res.status(200).json({ success: true, message: 'Payroll recalculated!' });
  } catch (err) {
    await conn.rollback();
    return fail(res, err, 'recalculateRun');
  } finally {
    conn.release();
  }
};

// 8. POST /api/payroll/processing/runs/:id/status (UNDER_REVIEW / APPROVED / REOPEN)
exports.changeRunStatus = async (req, res) => {
  const companyId = companyIdOf(req);
  const conn = await db.getConnection();
  try {
    const runId = parseInt(req.params.id, 10);
    const { action, reason = '' } = req.body || {};
    const [[run]] = await conn.query('SELECT * FROM payroll_runs WHERE run_id = ? AND company_id = ? LIMIT 1', [runId, companyId]);
    if (!run) return res.status(404).json({ success: false, message: 'Payroll run not found.' });

    const roleName = String(req.user?.role || req.user?.roleName || '').toLowerCase();
    const isSuper = roleName === 'super admin' || roleName === 'admin';
    const perms = req.permissions || (await effectivePermissions(req));
    if (action === 'SUBMIT_REVIEW') {
      if (!isSuper && !perms.salary_calc_edit) {
        return res.status(403).json({ success: false, message: 'Permission denied: salary_calc_edit required.' });
      }
    } else if (['APPROVE', 'REOPEN', 'REJECT'].includes(action)) {
      if (!isSuper && !perms.payroll_approval_approve) {
        return res.status(403).json({ success: false, message: 'Permission denied: payroll_approval_approve required.' });
      }
    }

    await conn.beginTransaction();

    if (action === 'SUBMIT_REVIEW') {
      await conn.query("UPDATE payroll_runs SET status = 'UNDER_REVIEW', status_reason = NULL WHERE run_id = ?", [runId]);
      await writeAudit(conn, companyId, { entity: 'PAYROLL_RUN', entityId: runId, action: 'REVIEW', summary: `Submitted ${run.run_code} for review`, userId: req.user.userId });
    } else if (action === 'REJECT') {
      if (['APPROVED', 'PAID'].includes(run.status)) {
        await conn.rollback();
        return res.status(400).json({ success: false, message: 'Approved or paid payroll cannot be sent back to draft.' });
      }
   await conn.query("UPDATE payroll_runs SET status = 'DRAFT', status_reason = ? WHERE run_id = ?", [reason || 'Needs revision', runId]);
      await writeAudit(conn, companyId, { entity: 'PAYROLL_RUN', entityId: runId, action: 'REJECT', summary: `Returned ${run.run_code} to draft: ${reason || 'Needs revision'}`, userId: req.user.userId });
    }  else if (action === 'APPROVE') {
       if (['APPROVED', 'PAID'].includes(run.status)) {
         await conn.rollback();
         return res.status(400).json({ success: false, message: 'Payroll is already approved or paid.' });
       }
            const vDate = new Date().toISOString().slice(0, 10);
            await ensureActiveFinancialYear(companyId, vDate);
            const salExpId = await accountIdByCode(conn, companyId, '5001');
            const salPayId = await accountIdByCode(conn, companyId, '2100');
            const pfPayId = await accountIdByCode(conn, companyId, '2110');
            const esiPayId = await accountIdByCode(conn, companyId, '2120');
            const ptPayId = await accountIdByCode(conn, companyId, '2130');
            const tdsPayId = await accountIdByCode(conn, companyId, '2140');

            const [[sums]] = await conn.query(
              `SELECT SUM(pf_employee) AS pf, SUM(esi_employee) AS esi, SUM(pt_amount) AS pt, SUM(tds_amount) AS tds
               FROM payroll_run_employees WHERE run_id = ?`,
              [runId]
            );
            const pf = round2(sums?.pf || 0);
            const esi = round2(sums?.esi || 0);
            const pt = round2(sums?.pt || 0);
            const tds = round2(sums?.tds || 0);
            const netPay = round2(run.total_net_pay);
            const balancedDebit = round2(netPay + pf + esi + pt + tds);
            const periodEndStr = run.period_end instanceof Date
              ? run.period_end.toISOString().slice(0, 10)
              : String(run.period_end || new Date(Date.UTC(run.pay_year, run.pay_month, 0)).toISOString().slice(0, 10)).slice(0, 10);

            // Approved expense claims ko unki asli category (Travel, Food, etc.) ke hisab se group karo
            const [claimSplits] = await conn.query(
              `SELECT c.expense_account_id, a.account_name, SUM(c.amount) AS total
               FROM expense_claims c
               JOIN finance_account a ON a.account_id = c.expense_account_id
               WHERE c.company_id = ? AND c.status = 'APPROVED' AND c.payroll_run_id IS NULL
                 AND c.expense_date <= ?
                 AND c.employee_id IN (SELECT employee_id FROM payroll_run_employees WHERE run_id = ?)
               GROUP BY c.expense_account_id, a.account_name`,
               [companyId, periodEndStr, runId]
            ).catch(() => [[]]);

            const claimsTotal = round2(claimSplits.reduce((s, r) => s + num(r.total), 0));
            const salaryDebit = round2(Math.max(0, balancedDebit - claimsTotal));

            const items = [];
            if (salaryDebit > 0) {
              items.push({ account_id: salExpId, debit_amount: salaryDebit, credit_amount: 0, description: `Payroll ${run.run_code}` });
            }
            for (const c of claimSplits) {
              const amt = round2(c.total);
              if (amt > 0) {
                items.push({
                  account_id: c.expense_account_id,
                  debit_amount: amt,
                  credit_amount: 0,
                  description: `Expense reimbursement: ${c.account_name} (${run.run_code})`
                });
              }
            }
            items.push({ account_id: salPayId, debit_amount: 0, credit_amount: netPay, description: 'Net salaries payable' });
            if (pf > 0) items.push({ account_id: pfPayId, debit_amount: 0, credit_amount: pf, description: 'Employee PF payable' });
            if (esi > 0) items.push({ account_id: esiPayId, debit_amount: 0, credit_amount: esi, description: 'Employee ESI payable' });
            if (pt > 0) items.push({ account_id: ptPayId, debit_amount: 0, credit_amount: pt, description: 'PT payable' });
            if (tds > 0) items.push({ account_id: tdsPayId, debit_amount: 0, credit_amount: tds, description: 'TDS payable' });

            const { voucherId } = await postVoucher(conn, companyId, {
              voucher_type: 'Journal',
              voucher_date: vDate,
              narration: `Payroll approved (${run.run_code})`,
              items,
              userId: req.user.userId
            });

            await conn.query(
              "UPDATE payroll_runs SET status = 'APPROVED', status_reason = NULL, approval_voucher_id = ?, approved_by = ?, approved_at = NOW() WHERE run_id = ?",
              [voucherId, req.user.userId, runId]
            );
                  await conn.query(
                    `UPDATE expense_claims
                     SET status = 'PAID', payroll_run_id = ?, paid_at = NOW()
                     WHERE company_id = ? AND status = 'APPROVED' AND payroll_run_id IS NULL
                       AND expense_date <= ?
                       AND employee_id IN (SELECT employee_id FROM payroll_run_employees WHERE run_id = ?)`,
                     [runId, companyId, periodEndStr, runId]
                  ).catch(() => {});
      await writeAudit(conn, companyId, { entity: 'PAYROLL_RUN', entityId: runId, action: 'APPROVE', summary: `Approved ${run.run_code} (Voucher #${voucherId})`, userId: req.user.userId });
    } else if (action === 'REOPEN') {
        const [paidRows] = await conn.query(
          'SELECT 1 FROM payroll_run_employees WHERE run_id = ? AND paid_amount > 0 LIMIT 1',
          [runId]
        );
        if (run.status === 'PAID' || paidRows.length > 0) {
          await conn.rollback();
          return res.status(400).json({ success: false, message: 'Payroll with paid salaries cannot be reopened.' });
        }
        if (run.approval_voucher_id) {
          await reverseAndCancelVoucher(conn, companyId, run.approval_voucher_id, reason || 'Payroll reopened', req.user.userId);
        }
        await conn.query(
          `UPDATE expense_claims
           SET status = 'APPROVED', payroll_run_id = NULL, paid_at = NULL
           WHERE company_id = ? AND payroll_run_id = ? AND status = 'PAID'`,
          [companyId, runId]
        ).catch(() => {});
        await conn.query(
          "UPDATE payroll_runs SET status = 'UNDER_REVIEW', status_reason = ?, approval_voucher_id = NULL WHERE run_id = ?",
          [reason || 'Adjustment', runId]
        );
        await writeAudit(conn, companyId, { entity: 'PAYROLL_RUN', entityId: runId, action: 'REOPEN', summary: `Reopened ${run.run_code}: ${reason || 'Adjustment'}`, userId: req.user.userId });
        } else {
      await conn.rollback();
      return res.status(400).json({ success: false, message: 'Invalid payroll status action.' });
    }

    await conn.commit();
    return res.status(200).json({ success: true, message: `Payroll status updated (${action})!` });
  } catch (err) {
    await conn.rollback();
    return fail(res, err, 'changeRunStatus');
  } finally {
    conn.release();
  }
};

// 9. POST /api/payroll/processing/payments (Record salary payment - does NOT auto-pay on approve)
exports.recordPayment = async (req, res) => {
  const companyId = companyIdOf(req);
  const conn = await db.getConnection();
  try {
    const {
      run_id,
      run_emp_id,
      bank_account_id,
      payment_date,
      payment_mode = 'Bank Transfer',
      reference_no = '',
      payment_status = 'PAID'
    } = req.body || {};

    const [[run]] = await conn.query('SELECT * FROM payroll_runs WHERE run_id = ? AND company_id = ? LIMIT 1', [run_id, companyId]);
    if (!run || !['APPROVED', 'PAID'].includes(run.status)) {
      return res.status(400).json({ success: false, message: 'Payroll must be Approved before recording payments.' });
    }
    const [[row]] = await conn.query(
      `SELECT pre.*, e.full_name FROM payroll_run_employees pre
       JOIN EMPLOYEE e ON e.employee_id = pre.employee_id
       WHERE pre.run_emp_id = ? AND pre.run_id = ? AND pre.company_id = ? LIMIT 1`,
      [run_emp_id, run_id, companyId]
    );
    if (!row) return res.status(404).json({ success: false, message: 'Payroll employee row not found.' });

    const payDate = payment_date || new Date().toISOString().slice(0, 10);
    const amount = round2(Math.max(0, num(row.net_payable) - num(row.paid_amount)));

    await conn.beginTransaction();
    let voucherId = null;

       if (payment_status === 'PAID' && amount > 0) {
         const [[bank]] = await conn.query(
           `SELECT account_id FROM finance_account
            WHERE account_id = ? AND company_id = ? AND sub_group = 'Cash & Bank' LIMIT 1`,
           [bank_account_id, companyId]
         );
         if (!bank) {
           await conn.rollback();
           return res.status(400).json({ success: false, message: 'Select a valid Bank/Cash account.' });
         }
         await ensureActiveFinancialYear(companyId, payDate);
         const salPayId = await accountIdByCode(conn, companyId, '2100');
         const posted = await postVoucher(conn, companyId, {
           voucher_type: 'Payment',
           voucher_date: payDate,
           narration: `Salary paid to ${row.full_name} (${run.run_code})`,
           items: [
             { account_id: salPayId, debit_amount: amount, credit_amount: 0, description: row.full_name },
             { account_id: bank.account_id, debit_amount: 0, credit_amount: amount, description: `${payment_mode} ${reference_no}` }
           ],
           userId: req.user.userId
         });
         voucherId = posted.voucherId;

         await conn.query(
           "UPDATE payroll_run_employees SET paid_amount = net_payable, payment_status = 'PAID' WHERE run_emp_id = ?",
           [run_emp_id]
         );
       }else {
      await conn.query('UPDATE payroll_run_employees SET payment_status = ? WHERE run_emp_id = ?', [payment_status, run_emp_id]);
    }

    await conn.query(
      `INSERT INTO salary_payments (company_id, run_id, run_emp_id, employee_id, bank_account_id, payment_date, amount, payment_mode, reference_no, voucher_id, payment_status, created_by)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      [companyId, run_id, run_emp_id, row.employee_id, bank_account_id || 0, payDate, amount, payment_mode, reference_no || null, voucherId, payment_status, req.user.userId]
    );

    const [[unpaidCnt]] = await conn.query(
      "SELECT COUNT(*) AS cnt FROM payroll_run_employees WHERE run_id = ? AND payment_status != 'PAID'",
      [run_id]
    );
    if (Number(unpaidCnt.cnt) === 0) {
      await conn.query("UPDATE payroll_runs SET status = 'PAID' WHERE run_id = ?", [run_id]);
    }

    await conn.commit();
    return res.status(200).json({ success: true, message: `Payment status (${payment_status}) recorded!` });
  } catch (err) {
    await conn.rollback();
    return fail(res, err, 'recordSalaryPayment');
  } finally {
    conn.release();
  }
};

//// 10. GET /api/payroll/processing/payslip/:runEmpId (JSON + printable HTML)
//exports.getPayslip = async (req, res) => {
//  const companyId = companyIdOf(req);
//  try {
//    const runEmpId = parseInt(req.params.runEmpId, 10);
//    const [[row]] = await db.query(
//      `SELECT pre.*, r.run_code, r.pay_year, r.pay_month, r.period_start, r.period_end, r.status AS run_status,
//              e.emp_code, e.full_name, e.designation,
//              c.name AS company_name
//       FROM payroll_run_employees pre
//       JOIN payroll_runs r ON r.run_id = pre.run_id
//       JOIN EMPLOYEE e ON e.employee_id = pre.employee_id
//       LEFT JOIN COMPANY c ON c.company_id = pre.company_id
//       WHERE pre.run_emp_id = ? AND pre.company_id = ? LIMIT 1`,
//      [runEmpId, companyId]
//    );
//    if (!row) return res.status(404).json({ success: false, message: 'Payslip not found.' });
//    if (!['APPROVED', 'PAID', 'LOCKED'].includes(row.run_status)) {
//      return res.status(400).json({ success: false, message: 'Payslip is available only after payroll approval.' });
//    }
//    return res.status(200).json({ success: true, data: row });
//  } catch (err) {
//    return fail(res, err, 'getPayslip');
//  }
//};

// Converts the snapshot JSON string into clean earnings and deductions lists
function buildPayslipLines(snapshotJson) {
  let snap = {};
  try { snap = JSON.parse(snapshotJson || '{}'); } catch (_) {}
  const e = snap.earnings || {};
  const d = snap.deductions || {};
  const add = (list, name, amount) => {
    const a = round2(amount);
    if (a > 0) list.push({ name, amount: a });
  };

  const earnings = [];
  add(earnings, 'Basic', e.basic);
  add(earnings, 'HRA', e.hra);
  add(earnings, 'DA', e.da);
  add(earnings, 'Conveyance', e.conveyance);
  (e.custom_allowances || []).forEach((c) => add(earnings, c.name || c.label || 'Allowance', c.amount));
  add(earnings, 'Special Allowance', e.special_allowance);
  (e.other_earnings || []).forEach((c) => add(earnings, c.name, c.amount));
  add(earnings, 'Overtime', e.overtime_amount);
  add(earnings, 'Bonus', e.bonus_amount);
  add(earnings, 'Arrears', e.arrears_amount);
  add(earnings, 'Adjustment', e.manual_adjustment);

  const deductions = [];
  add(deductions, 'Leave / Attendance deduction', d.unpaid_leave_and_attendance);
  add(deductions, 'PF (Employee)', d.pf_employee);
  add(deductions, 'ESI (Employee)', d.esi_employee);
  add(deductions, 'Professional Tax', d.pt_amount);
  add(deductions, 'TDS', d.tds_amount);
  add(deductions, 'Advance / Loan recovery', d.loan_advance_recovery);
  (d.other_deductions || []).forEach((c) => add(deductions, c.name, c.amount));

  return { earnings, deductions };
}

// 10. GET /api/payroll/processing/payslip/:runEmpId
exports.getPayslip = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    const runEmpId = parseInt(req.params.runEmpId, 10);
    const [[row]] = await db.query(
      `SELECT pre.*, r.run_code, r.pay_year, r.pay_month, r.period_start, r.period_end, r.status AS run_status,
              e.emp_code, e.full_name, e.designation,
              e.bank_name, e.bank_account_no, e.bank_ifsc,
              c.name AS company_name
       FROM payroll_run_employees pre
       JOIN payroll_runs r ON r.run_id = pre.run_id
       JOIN EMPLOYEE e ON e.employee_id = pre.employee_id
       LEFT JOIN COMPANY c ON c.company_id = pre.company_id
       WHERE pre.run_emp_id = ? AND pre.company_id = ? LIMIT 1`,
      [runEmpId, companyId]
    );
    if (!row) return res.status(404).json({ success: false, message: 'Payslip not found.' });
    if (!['APPROVED', 'PAID', 'LOCKED'].includes(row.run_status)) {
      return res.status(400).json({ success: false, message: 'Payslip is available only after payroll approval.' });
    }

    const { earnings, deductions } = buildPayslipLines(row.breakup_snapshot_json);
    const acct = String(row.bank_account_no || '');
    const bankMasked = acct ? 'XXXX' + acct.slice(-4) : '-';

    return res.status(200).json({
      success: true,
      data: {
        ...row,
        bank_account_no: undefined,      // poora number bahar nahi bhejna
        bank_account_masked: bankMasked,
        earnings_lines: earnings,
        deduction_lines: deductions
      }
    });
  } catch (err) {
    return fail(res, err, 'getPayslip');
  }
};

// 11. GET /api/payroll/processing/reports
exports.getReports = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    const { year, month, department, status } = req.query || {};
    const where = ['pre.company_id = ?'];
    const params = [companyId];
    if (year) { where.push('r.pay_year = ?'); params.push(parseInt(year, 10)); }
    if (month) { where.push('r.pay_month = ?'); params.push(parseInt(month, 10)); }
    if (department) { where.push('pre.department_name = ?'); params.push(department); }
    if (status) { where.push('pre.payment_status = ?'); params.push(status); }

    const [rows] = await db.query(
      `SELECT r.run_code, r.pay_year, r.pay_month, r.status AS run_status,
              e.emp_code, e.full_name, pre.department_name, pre.category_name, pre.template_name,
              pre.monthly_gross, pre.gross_earnings, pre.total_deductions, pre.net_payable, pre.payment_status
       FROM payroll_run_employees pre
       JOIN payroll_runs r ON r.run_id = pre.run_id
       JOIN EMPLOYEE e ON e.employee_id = pre.employee_id
       WHERE ${where.join(' AND ')}
       ORDER BY r.pay_year DESC, r.pay_month DESC, e.full_name ASC`,
      params
    );
    const [deptSummary] = await db.query(
      `SELECT pre.department_name, COUNT(*) AS employees, SUM(pre.gross_earnings) AS gross,
              SUM(pre.total_deductions) AS deductions, SUM(pre.net_payable) AS net_payable
       FROM payroll_run_employees pre
       JOIN payroll_runs r ON r.run_id = pre.run_id
       WHERE ${where.join(' AND ')}
       GROUP BY pre.department_name`,
      params
    );
    return res.status(200).json({ success: true, data: { rows, deptSummary } });
  } catch (err) {
    return fail(res, err, 'getPayrollReports');
  }
};

// 12. DELETE /api/payroll/processing/runs/:id (Delete draft / under-review run)
exports.deleteRun = async (req, res) => {
  const companyId = companyIdOf(req);
  const conn = await db.getConnection();
  try {
    const runId = parseInt(req.params.id, 10);
    const [[run]] = await conn.query(
      'SELECT * FROM payroll_runs WHERE run_id = ? AND company_id = ? LIMIT 1',
      [runId, companyId]
    );
    if (!run) return res.status(404).json({ success: false, message: 'Payroll run not found.' });
    if (['APPROVED', 'PAID'].includes(run.status)) {
      return res.status(400).json({ success: false, message: 'Approved or paid payroll run cannot be deleted.' });
    }

    await conn.beginTransaction();
    await conn.query('DELETE FROM payroll_run_employees WHERE run_id = ? AND company_id = ?', [runId, companyId]);
    await conn.query('DELETE FROM payroll_runs WHERE run_id = ? AND company_id = ?', [runId, companyId]);
    await writeAudit(conn, companyId, {
      entity: 'PAYROLL_RUN',
      entityId: runId,
      action: 'DELETE',
      summary: `Deleted payroll run ${run.run_code}`,
      userId: req.user.userId
    });
    await conn.commit();
    return res.status(200).json({ success: true, message: `Payroll run ${run.run_code} deleted.` });
  } catch (err) {
    await conn.rollback();
    return fail(res, err, 'deletePayrollRun');
  } finally {
    conn.release();
  }
};

// 13. GET /api/payroll/processing/payments?run_id=...
exports.listPayments = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    await ensurePayrollSetup(companyId);
    const runId = req.query?.run_id ? parseInt(req.query.run_id, 10) : null;
    const where = ['sp.company_id = ?'];
    const params = [companyId];
    if (runId) {
      where.push('sp.run_id = ?');
      params.push(runId);
    }
    const [rows] = await db.query(
      `SELECT sp.*, sp.salary_payment_id AS payment_id, e.full_name, e.emp_code, r.run_code, r.pay_month, r.pay_year,
              fa.account_name AS bank_account_name
       FROM salary_payments sp
       JOIN EMPLOYEE e ON e.employee_id = sp.employee_id
       JOIN payroll_runs r ON r.run_id = sp.run_id
       LEFT JOIN finance_account fa ON fa.account_id = sp.bank_account_id
       WHERE ${where.join(' AND ')}
       ORDER BY sp.salary_payment_id DESC`,
      params
    );
    return res.status(200).json({ success: true, data: rows });
  } catch (err) {
    return fail(res, err, 'listSalaryPayments');
  }
};

// 14. PUT /api/payroll/processing/payments/:runEmpId (Update payment status like ON_HOLD / PENDING)
exports.updatePaymentStatus = async (req, res) => {
  const companyId = companyIdOf(req);
  try {
    const runEmpId = parseInt(req.params.runEmpId, 10);
    const { payment_status } = req.body || {};
    const allowed = ['PENDING', 'ON_HOLD'];
    if (!allowed.includes(payment_status)) {
      return res.status(400).json({ success: false, message: 'Status must be PENDING or ON_HOLD. Use Record Payment to mark PAID.' });
    }
    const [[row]] = await db.query(
      'SELECT * FROM payroll_run_employees WHERE run_emp_id = ? AND company_id = ? LIMIT 1',
      [runEmpId, companyId]
    );
    if (!row) return res.status(404).json({ success: false, message: 'Payroll employee row not found.' });
    if (row.payment_status === 'PAID') {
      return res.status(400).json({ success: false, message: 'Already paid salary cannot be moved back via status edit.' });
    }
    await db.query(
      'UPDATE payroll_run_employees SET payment_status = ? WHERE run_emp_id = ? AND company_id = ?',
      [payment_status, runEmpId, companyId]
    );
    return res.status(200).json({ success: true, message: `Payment status updated to ${payment_status}.` });
  } catch (err) {
    return fail(res, err, 'updatePaymentStatus');
  }
};

// 15. DELETE /api/payroll/processing/payments/:paymentId (Delete non-voucher payment log)
exports.deletePayment = async (req, res) => {
  const companyId = companyIdOf(req);
  const conn = await db.getConnection();
  try {
    const paymentId = parseInt(req.params.paymentId, 10);
    const [[payment]] = await conn.query(
      'SELECT * FROM salary_payments WHERE salary_payment_id = ? AND company_id = ? LIMIT 1',
      [paymentId, companyId]
    );
    if (!payment) return res.status(404).json({ success: false, message: 'Payment record not found.' });
    if (payment.voucher_id || payment.payment_status === 'PAID') {
      return res.status(400).json({ success: false, message: 'Posted PAID salary payment with accounting voucher cannot be deleted.' });
    }

    await conn.beginTransaction();
    await conn.query('DELETE FROM salary_payments WHERE salary_payment_id = ? AND company_id = ?', [paymentId, companyId]);
    await conn.query(
      "UPDATE payroll_run_employees SET payment_status = 'PENDING' WHERE run_emp_id = ? AND company_id = ? AND payment_status != 'PAID'",
      [payment.run_emp_id, companyId]
    );
    await conn.commit();
    return res.status(200).json({ success: true, message: 'Payment record deleted.' });
  } catch (err) {
    await conn.rollback();
    return fail(res, err, 'deleteSalaryPayment');
  } finally {
    conn.release();
  }
};