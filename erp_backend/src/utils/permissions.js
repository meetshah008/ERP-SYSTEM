/**
 * Role-Based Default Permission Presets
 */
function getDefaultPermissions(roleName = 'Employee', deptName = '', managerModule = '') {
  const normRole = (roleName || '').trim().toLowerCase();
  const normDept = (deptName || '').trim().toLowerCase();
  const normMod = (managerModule || '').trim().toLowerCase();
  const isSuperAdmin = normRole.includes('admin') || normRole.includes('executive');
  const isManager = !isSuperAdmin && (normRole.includes('manager') || normRole.includes('supervisor'));

  // 1. SUPER ADMIN (Full Executive Privileges)
  if (isSuperAdmin) {
    return {
      hr_view_directory: true,
      hr_manage_staff: true,
      hr_manage_departments: true,
      hr_view_lifecycle: true,
      attendance_view_logs: true,
      attendance_import_excel: true,
      attendance_override: true,
      attendance_settings_manage: true,
      attendance_biometric_manage: true,
      leaves_apply: true,
      leaves_approve: true,
      tasks_view: true,
      projects_view_all: true,
      tasks_view_all_general: true,
      projects_create: true,
      projects_edit: true,
      projects_delete: true,
      tasks_create_assign: true,
      tasks_create_self: true,
      tasks_edit: true,
      tasks_delete: true,
      tasks_log_timesheet: true,
      tasks_review: true,
      tasks_approve: true,
      inventory_view_stock: true,
      inventory_manage_material: true,
      manufacturing_view_bom: true,
      manufacturing_work_orders: true,
      finance_view_reports: true,
      finance_manage_accounts: true,
      finance_create_voucher: true,
      finance_manage_bills: true,
      finance_manage_invoices: true,
      finance_record_payment: true,
      finance_close_fy: true,
      salary_manage_increment: true,
      salary_templates_manage: true,
      salary_components_manage: true,
      salary_rules_view: true,
      salary_calc_view: true,
      salary_calc_create: true,
      salary_calc_edit: true,
      salary_calc_delete: true,
      payroll_approval_view: true,
      payroll_approval_approve: true,
      salary_payment_view: true,
      salary_payment_create: true,
      salary_payment_edit: true,
      salary_payment_delete: true,
      payslip_view_self: true,
      system_audit_logs: true,
      expense_claim_create: true,
      expense_claim_approve: true,
      expense_claim_approve_all: true,
      expense_claim_view_all: true,
    };
  }

  // 2. MODULE MANAGER (Supervisor for a SPECIFIC Chosen Module)
  if (isManager) {
    // Determine which module this manager oversees
    let mod = normMod;
    if (!mod) {
      if (normDept.includes('hr') || normDept.includes('human') || normDept.includes('personnel')) mod = 'hr';
      else if (normDept.includes('it') || normDept.includes('tech') || normDept.includes('eng') || normDept.includes('project') || normDept.includes('soft')) mod = 'projects';
      else if (normDept.includes('invent') || normDept.includes('store') || normDept.includes('ware') || normDept.includes('stock')) mod = 'inventory';
      else if (normDept.includes('manuf') || normDept.includes('prod') || normDept.includes('plant') || normDept.includes('operat')) mod = 'manufacturing';
      else if (normDept.includes('fin') || normDept.includes('acc') || normDept.includes('bill') || normDept.includes('pay')) mod = 'finance';
      else mod = 'hr';
    }

    const isHR = mod === 'hr';
    const isProjects = mod === 'projects';
    const isInventory = mod === 'inventory';
    const isManufacturing = mod === 'manufacturing';
    const isFinance = mod === 'finance';

    return {
      // General Common Base for Managers
      leaves_apply: true,
      tasks_create_self: isHR,
      tasks_log_timesheet: true,

      // HR Module:
      hr_view_directory: true,
      hr_manage_staff: isHR,
      hr_view_lifecycle: isHR,
      attendance_view_logs: isHR,
      attendance_import_excel: isHR,
      attendance_biometric_manage: isHR,
      leaves_approve: isHR,
      hr_manage_departments: isHR,
      attendance_override: false,   // Super Admin only
      attendance_settings_manage: isHR,

      // Projects & Tasks Module:
      tasks_view: true,
      projects_view_all: isProjects,
      tasks_view_all_general: isProjects,
      projects_create: isProjects,
      projects_edit: isProjects,
      projects_delete: false,       // Super Admin only
      tasks_create_assign: isProjects,
      tasks_edit: isProjects,
      tasks_delete: false,          // Super Admin only
      tasks_review: true,
      tasks_approve: true,

      // Inventory Module:
      inventory_view_stock: isInventory || isManufacturing,
      inventory_manage_material: isInventory,

      // Manufacturing Module:
      manufacturing_view_bom: isManufacturing,
      manufacturing_work_orders: isManufacturing,

      // Finance & Appraisal Module:
      finance_view_reports: isFinance,
      finance_manage_accounts: isFinance,
      finance_create_voucher: isFinance,
      finance_manage_bills: isFinance,
      finance_manage_invoices: isFinance,
      finance_record_payment: isFinance,
      finance_close_fy: false, // Super Admin only
      salary_manage_increment: isFinance || isHR,
      salary_templates_manage: isFinance || isHR,
      salary_components_manage: isFinance || isHR,
      salary_rules_view: isFinance || isHR,
      salary_calc_view: isFinance || isHR,
      salary_calc_create: isFinance || isHR,
      salary_calc_edit: isFinance || isHR,
      salary_calc_delete: false, // Super Admin only
      payroll_approval_view: isFinance,
      payroll_approval_approve: isFinance,
      salary_payment_view: isFinance,
      salary_payment_create: isFinance,
      salary_payment_edit: isFinance,
      salary_payment_delete: false, // Super Admin only
      payslip_view_self: true,
            // Expense claims
      expense_claim_create: true,
      expense_claim_approve: true,          // can approve claims of own team (reporting manager)
      expense_claim_approve_all: isHR,      // only the HR module manager can approve every claim
      expense_claim_view_all: isFinance,

      // System Security
      system_audit_logs: false
    };
  }

  // 3. EMPLOYEE (Standard Staff): Strictly filtered as requested by user
  return {
    hr_view_directory: true,              // View Employee Directory
    hr_manage_staff: false,
    hr_manage_departments: false,
    hr_view_lifecycle: false,
    attendance_view_logs: false,          // View punch logs - admin can grant manually
    attendance_import_excel: false,
    attendance_override: false,
    attendance_settings_manage: false,
    attendance_biometric_manage: false,
    leaves_apply: true,                   // Apply For Leaves
    leaves_approve: false,
    tasks_view: true,                     // View Projects & Kanban Tasks
    projects_view_all: false,
    tasks_view_all_general: false,
    projects_create: false,
    projects_edit: false,
    projects_delete: false,
    tasks_create_assign: false,          // Cannot assign tasks to others
    tasks_create_self: false,             // Can create self personal tasks
    tasks_edit: false,
    tasks_delete: false,
    tasks_log_timesheet: true,            // Log Work Timesheets
    tasks_review: true,                   // Chosen reviewers / assigners can approve
    tasks_approve: true,
    inventory_view_stock: false,
    inventory_manage_material: false,
    manufacturing_view_bom: false,
    manufacturing_work_orders: false,
    finance_view_reports: false,
    finance_manage_accounts: false,
    finance_create_voucher: false,
    finance_manage_bills: false,
    finance_manage_invoices: false,
    finance_record_payment: false,
    finance_close_fy: false,
    salary_manage_increment: false,
    salary_templates_manage: false,
    salary_components_manage: false,
    salary_rules_view: false,
    salary_calc_view: false,
    salary_calc_create: false,
    salary_calc_edit: false,
    salary_calc_delete: false,
    payroll_approval_view: false,
    payroll_approval_approve: false,
    salary_payment_view: false,
    salary_payment_create: false,
    salary_payment_edit: false,
    salary_payment_delete: false,
    payslip_view_self: true,
    expense_claim_create: true,
    expense_claim_approve: false,
    expense_claim_approve_all: false,
    expense_claim_view_all: false,
    system_audit_logs: false
  };
}

module.exports = {
  getDefaultPermissions
};
