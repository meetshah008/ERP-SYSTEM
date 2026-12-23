const DEFAULT_LEAVE_QUOTAS = {
  casual: 0,
  sick: 0,
  paid: 18,
//  unpaidLimit: 10,
};

const MODULE_PERMISSION_MAP = {
  hr_employees: [
    'hr_view_directory',
    'hr_manage_staff',
    'hr_view_lifecycle',
    'attendance_view_logs',
    'leaves_apply',
    'leaves_approve',
    'hr_manage_departments',
  ],
  projects_tasks: [
    'tasks_view',
    'projects_create',
    'projects_edit',
    'tasks_create_assign',
    'tasks_create_self',
    'tasks_edit',
    'tasks_log_timesheet',
    'tasks_review',
    'tasks_approve',
  ],
  inventory_stock: [
    'inventory_view_stock',
    'inventory_manage_material',
  ],
  manufacturing_bom: [
    'manufacturing_view_bom',
    'manufacturing_work_orders',
  ],
  accounts_finance: [
    'finance_view_reports',
    'finance_manage_accounts',
    'finance_create_voucher',
    'finance_manage_bills',
    'finance_manage_invoices',
    'finance_record_payment',
    'salary_calc_view',
    'payroll_approval_view',
    'salary_payment_view',
  ],
};

function classifyLeaveType(leaveType) {
  const t = String(leaveType || '').toLowerCase();
  if (t.includes('unpaid') || t.includes('lwp')) return 'unpaid';
  if (t.includes('sick') || t.includes('medical')) return 'sick';
  if (t.includes('paid') || t.includes('annual') || t.includes('earned')) return 'paid';
  return 'casual';
}

function restoreColumnForLeaveType(leaveType) {
  const kind = classifyLeaveType(leaveType);
  if (kind === 'sick') return 'leave_balance_sick';
  if (kind === 'paid') return 'leave_balance_paid';
  return 'leave_balance_casual';
}

function toNonNegInt(val, fallback = 0) {
  if (val === null || val === undefined || val === '') return fallback;
  const n = Number(val);
  return Number.isFinite(n) ? Math.max(0, Math.round(n)) : fallback;
}

function buildLeaveBalanceSummary(empRow = {}, approvedLeaveRows = []) {
  const casualLeft = toNonNegInt(empRow.leave_balance_casual, DEFAULT_LEAVE_QUOTAS.casual);
  const sickLeft = toNonNegInt(empRow.leave_balance_sick, DEFAULT_LEAVE_QUOTAS.sick);
  const paidLeft = toNonNegInt(empRow.leave_balance_paid, DEFAULT_LEAVE_QUOTAS.paid);
  // const unpaidLimit = toNonNegInt(empRow.unpaid_leave_limit, DEFAULT_LEAVE_QUOTAS.unpaidLimit); // unpaid leave limit disabled

  let casualTaken = 0;
  let sickTaken = 0;
  let paidTaken = 0;
  let unpaidTaken = 0;

  for (const row of approvedLeaveRows || []) {
    const totalDays = toNonNegInt(row.total_days, 1);
    const kind = classifyLeaveType(row.leave_type);

    if (kind === 'unpaid') {
      unpaidTaken += totalDays;
      continue;
    }

    const rowUnpaid = row.unpaid_days !== undefined && row.unpaid_days !== null
      ? toNonNegInt(row.unpaid_days, 0)
      : 0;
    const rowPaid = row.paid_days !== undefined && row.paid_days !== null
      ? toNonNegInt(row.paid_days, Math.max(0, totalDays - rowUnpaid))
      : Math.max(0, totalDays - rowUnpaid);

    unpaidTaken += rowUnpaid;
    if (kind === 'sick') sickTaken += rowPaid;
    else if (kind === 'paid') paidTaken += rowPaid;
    else casualTaken += rowPaid;
  }

  return {
    casual_left: casualLeft,
    casual_total: Math.max(DEFAULT_LEAVE_QUOTAS.casual, casualLeft + casualTaken),
    casual_taken: casualTaken,
    sick_left: sickLeft,
    sick_total: Math.max(DEFAULT_LEAVE_QUOTAS.sick, sickLeft + sickTaken),
    sick_taken: sickTaken,
    paid_left: paidLeft,
    paid_total: Math.max(DEFAULT_LEAVE_QUOTAS.paid, paidLeft + paidTaken),
    paid_taken: paidTaken,
    unpaid_taken: unpaidTaken,
    // unpaid_limit: unpaidLimit, // unpaid leave limit disabled
    approved_leave_days_this_year: casualTaken + sickTaken + paidTaken + unpaidTaken,
  };
}

module.exports = {
  DEFAULT_LEAVE_QUOTAS,
  MODULE_PERMISSION_MAP,
  classifyLeaveType,
  restoreColumnForLeaveType,
  buildLeaveBalanceSummary,
};
