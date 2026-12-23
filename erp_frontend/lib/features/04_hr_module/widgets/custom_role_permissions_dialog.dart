import 'package:flutter/material.dart';

/// Default permission map for a newly defined Custom Role.
Map<String, bool> defaultCustomRolePermissions() => {
      'hr_view_directory': true,
      'leaves_apply': true,
      'tasks_view': true,
      'tasks_create_self': false,
      'tasks_log_timesheet': true,
      'tasks_review': true,
      'tasks_approve': true,
      'payslip_view_self': true,
      'expense_claim_create': true,
    };

/// Reusable modal for configuring custom role permissions across onboarding,
/// employee editing, and directory role changes.
Future<Map<String, bool>?> showCustomRolePermissionsDialog(
  BuildContext context, {
  required bool isDark,
  required Map<String, bool> initialPermissions,
  String? roleName,
}) async {
  final tempPerms = Map<String, bool>.from(initialPermissions);
  final groups = <String, List<Map<String, dynamic>>>{
    'Staff & HR': [
      {'key': 'hr_view_directory', 'label': 'View Employee Directory', 'desc': 'See all employees in company directory'},
      {'key': 'hr_manage_staff', 'label': 'Add & Edit Staff', 'desc': 'Onboard, edit staff details or mark exit'},
      {'key': 'hr_manage_departments', 'label': 'Manage Departments', 'desc': 'Create or edit company departments'},
      {'key': 'hr_view_lifecycle', 'label': 'View Full Staff Profile', 'desc': 'See employee documents, salary & work history'},
      {'key': 'salary_templates_manage', 'label': 'Manage Salary Templates', 'desc': 'Create salary templates and assign staff'},
      {'key': 'salary_components_manage', 'label': 'Manage Salary Components', 'desc': 'Add or edit earnings and deductions (PF, ESI, HRA)'},
      {'key': 'salary_manage_increment', 'label': 'Manage Salary Increments', 'desc': 'Process hikes & appraisals'},
    ],
    'Attendance & Biometric': [
      {'key': 'attendance_view_logs', 'label': 'View Daily Attendance', 'desc': 'View daily punch and attendance records'},
      {'key': 'attendance_import_excel', 'label': 'Import Attendance Excel', 'desc': 'Upload biometric attendance sheets'},
      {'key': 'attendance_override', 'label': 'Fix Attendance', 'desc': 'Edit missed punches and manual attendance'},
      {'key': 'attendance_settings_manage', 'label': 'Attendance Settings', 'desc': 'Configure shift timing, grace & late rules'},
      {'key': 'attendance_biometric_manage', 'label': 'Biometric Device Setup', 'desc': 'Connect biometric machine and sync staff IDs'},
    ],
    'Leaves': [
      {'key': 'leaves_apply', 'label': 'Apply Leaves', 'desc': 'Submit leave requests'},
      {'key': 'leaves_approve', 'label': 'Approve / Reject Leaves', 'desc': 'Manage team leave applications'},
    ],
    'Projects & Tasks': [
      {
        'key': 'tasks_view',
        'keys': ['tasks_view', 'tasks_log_timesheet'],
        'label': 'View Projects & Tasks',
        'desc': 'Open projects, view assigned tasks & log work hours',
      },
      {
        'key': 'projects_view_all',
        'label': 'View All Projects',
        'desc': 'View all company projects regardless of assignment',
      },
      {
        'key': 'tasks_view_all_general',
        'label': 'View All General Tasks',
        'desc': 'View all company general tasks regardless of assignment',
      },
      {
        'key': 'projects_create',
        'keys': ['projects_create', 'projects_edit'],
        'label': 'Manage Projects',
        'desc': 'Create and edit projects',
      },
      {
        'key': 'projects_delete',
        'label': 'Deactivate Projects',
        'desc': 'Deactivate and reactivate projects',
      },
      {
        'key': 'tasks_create_assign',
        'label': 'Create & Assign Tasks',
        'desc': 'Create new tasks and assign them to team members',
      },
      {
        'key': 'tasks_edit',
        'keys': ['tasks_edit', 'tasks_delete'],
        'label': 'Manage Tasks',
        'desc': 'Edit and delete existing tasks',
      },
      {
        'key': 'tasks_create_self',
        'label': 'Personal Tasks',
        'desc': 'Create own personal or general tasks',
      },
      {
        'key': 'tasks_approve',
        'keys': ['tasks_review', 'tasks_approve'],
        'label': 'Review & Approve Tasks',
        'desc': 'Review submitted tasks and approve or reject them',
      },
      {
        'key': 'employee_report',
        'label': 'Employee Report',
        'desc': 'View project & general task report for all employees',
      },
    ],
    'Inventory & Manufacturing': [
      {'key': 'inventory_view_stock', 'label': 'View Inventory & Stock', 'desc': 'Check raw material & stock levels'},
      {'key': 'inventory_manage_material', 'label': 'Manage Materials', 'desc': 'Issue & update stock'},
      {'key': 'manufacturing_view_bom', 'label': 'View BOM', 'desc': 'View Bill of Materials'},
      {'key': 'manufacturing_work_orders', 'label': 'Work Orders', 'desc': 'Manage floor production orders'},
    ],
    'Accounts & Payroll': [
      {'key': 'finance_view_reports', 'label': 'Bank & Expenses (View Only)', 'desc': 'View Bank & Cash balances, transactions and reports'},
      {'key': 'chart_of_accounts_view', 'label': 'Chart of Accounts (View Only)', 'desc': 'View Chart of Accounts list and balances'},
      {'key': 'finance_manage_accounts', 'label': 'Chart of Accounts: Create & Edit', 'desc': 'Create and edit accounts in Chart of Accounts'},
      {'key': 'finance_create_voucher', 'label': 'Add Bank & Expense', 'desc': 'Add money, expenses, transfers & bank accounts'},
      {'key': 'salary_rules_view', 'label': 'View Salary Rules & Rates', 'desc': 'View statutory PF, ESI, PT, TDS & Bonus rules'},
      {'key': 'salary_calc_view', 'label': 'Salary Calculation: View', 'desc': 'View monthly salary calculations & reports'},
      {'key': 'salary_calc_create', 'label': 'Salary Calculation: Create', 'desc': 'Create new monthly salary calculation runs'},
      {'key': 'salary_calc_edit', 'label': 'Salary Calculation: Edit', 'desc': 'Recalculate, adjust bonuses/deductions & submit for approval'},
      {'key': 'salary_calc_delete', 'label': 'Salary Calculation: Delete', 'desc': 'Delete draft salary calculation runs'},
      {'key': 'payroll_approval_view', 'label': 'Payroll Approval: View', 'desc': 'View payroll runs waiting for review & approval'},
      {'key': 'payroll_approval_approve', 'label': 'Payroll Approval: Approve / Reopen', 'desc': 'Approve, send back or reopen processed payroll'},
      {'key': 'salary_payment_view', 'label': 'Salary Payments: View', 'desc': 'View salary disbursement queue & payment status'},
      {'key': 'salary_payment_create', 'label': 'Salary Payments: Create', 'desc': 'Record salary payments via Bank, Cash or UPI'},
      {'key': 'salary_payment_edit', 'label': 'Salary Payments: Edit', 'desc': 'Update salary payment status (Hold / Pending)'},
      {'key': 'salary_payment_delete', 'label': 'Salary Payments: Delete', 'desc': 'Delete unposted salary payment records'},
      {'key': 'payslip_view_self', 'label': 'View Own Payslip', 'desc': 'Allow employee to view/download own payslip'},

      {'key': 'expense_claim_create', 'label': 'Submit Expense Claims', 'desc': 'Submit own claims and view own claim history'},
      {'key': 'expense_claim_approve_all', 'label': 'Approve All Expense Claims', 'desc': 'Approve or reject claims of every employee (HR and Admin)'},
      {'key': 'expense_claim_approve', 'label': 'Approve Team Expense Claims', 'desc': 'Approve or reject claims of employees who report to this person'},
      {'key': 'expense_claim_view_all', 'label': 'View Expense Claim History', 'desc': 'See the complete claim history in Accounts'},
      {'key': 'system_audit_logs', 'label': 'System Audit Logs', 'desc': 'View system security & audit events'},
    ],
  };

  final trimmedName = (roleName ?? '').trim();
  return showDialog<Map<String, bool>>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
        surfaceTintColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.admin_panel_settings_outlined, color: Color(0xFF0F766E)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                trimmedName.isNotEmpty
                    ? 'Permissions: $trimmedName'
                    : 'Configure Custom Role Permissions',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 520,
          height: 460,
          child: ListView(
            children: groups.entries.map((entry) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 10, bottom: 4),
                    child: Text(
                      entry.key,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F766E),
                      ),
                    ),
                  ),
                  ...entry.value.map((p) {
                    final k = p['key'] as String;
                    final keys = (p['keys'] as List<String>?) ?? [k];
                    final val = keys.any((key) => tempPerms[key] ?? false);
                    return SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      activeThumbColor: const Color(0xFF0F766E),
                      title: Text(
                        p['label'] as String,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                      subtitle: Text(
                        p['desc'] as String,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isDark ? Colors.white60 : const Color(0xFF64748B),
                        ),
                      ),
                      value: val,
                      onChanged: (v) => setS(() {
                        for (final key in keys) {
                          tempPerms[key] = v;
                        }
                      }),
                    );
                  }),
                  const Divider(height: 16),
                ],
              );
            }).toList(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0F766E),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, tempPerms),
            child: const Text('Save Permissions'),
          ),
        ],
      ),
    ),
  );
}
