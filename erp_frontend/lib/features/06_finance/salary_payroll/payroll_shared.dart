import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/session_manager.dart';
import 'payslip_screen.dart';

double payrollNum(dynamic v) => double.tryParse('${v ?? 0}') ?? 0.0;

String formatPayrollInr(num value) {
  final rounded = value.round();
  final isNeg = rounded < 0;
  final digits = rounded.abs().toString();
  if (digits.length <= 3) return '${isNeg ? '-' : ''}₹$digits';
  final last3 = digits.substring(digits.length - 3);
  var rest = digits.substring(0, digits.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) parts.insert(0, rest);
  return '${isNeg ? '-' : ''}₹${parts.join(',')},$last3';
}

void showPayrollSnack(BuildContext context, String text, {bool isError = false}) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(text),
      backgroundColor: isError ? Colors.red.shade700 : const Color(0xFF0F766E),
    ),
  );
}

Future<Map<String, bool>> loadPayrollPermissions(List<String> keys) async {
  final session = await SessionManager.getUserSession();
  final role = (session['role'] ?? '').toString().trim().toLowerCase();
  final isSuper = role == 'super admin' || role == 'admin';
  final result = <String, bool>{};
  for (final k in keys) {
    result[k] = isSuper || await SessionManager.hasPermission(k);
  }
  return result;
}

Widget payrollKpiCard(String title, String val, Color c) {
  return Container(
    width: 170,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: const Color(0xFFCBD5E1)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
        const SizedBox(height: 4),
        Text(val, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: c)),
      ],
    ),
  );
}

Widget payrollStatusBadge(String status) {
  final s = status.toUpperCase();
  Color bg;
  Color fg;
  switch (s) {
    case 'APPROVED':
    case 'PAID':
      bg = const Color(0xFFDCFCE7);
      fg = const Color(0xFF166534);
      break;
    case 'UNDER_REVIEW':
      bg = const Color(0xFFFEF3C7);
      fg = const Color(0xFF92400E);
      break;
    case 'ON_HOLD':
      bg = const Color(0xFFFEE2E2);
      fg = const Color(0xFF991B1B);
      break;
    default:
      bg = const Color(0xFFE2E8F0);
      fg = const Color(0xFF334155);
  }
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
    child: Text(s, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fg)),
  );
}

Future<void> showPayrollBreakupDialog(
  BuildContext context,
  dynamic emp, {
  String? periodLabel,
}) async {
  const ink = Color(0xFF101714);
  const muted = Color(0xFF6F7A73);
  const line = Color(0xFFCBD5E1);
  const green = Color(0xFF15803D);

  Widget kvRow(String label, String val, {Color? valueColor, bool bold = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: line)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: muted, fontWeight: FontWeight.w500)),
          Text(
            val,
            style: TextStyle(
              color: valueColor ?? ink,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  final subParts = <String>['Code ${emp['emp_code'] ?? '-'}'];
  if (periodLabel != null && periodLabel.trim().isNotEmpty) {
    subParts.add(periodLabel.trim());
  }

  Map<String, dynamic> snapshot = {};
  final rawSnap = emp['breakup_snapshot_json'];
  if (rawSnap is Map<String, dynamic>) {
    snapshot = rawSnap;
  } else if (rawSnap is Map) {
    snapshot = Map<String, dynamic>.from(rawSnap);
  } else if (rawSnap is String && rawSnap.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(rawSnap);
      if (decoded is Map) snapshot = Map<String, dynamic>.from(decoded);
    } catch (_) {}
  }

  final earningsMap = snapshot['earnings'] is Map
      ? Map<String, dynamic>.from(snapshot['earnings'] as Map)
      : <String, dynamic>{};
  final deductionsMap = snapshot['deductions'] is Map
      ? Map<String, dynamic>.from(snapshot['deductions'] as Map)
      : <String, dynamic>{};

  final earningRows = <({String label, double amount})>[];
  void addEarning(String label, dynamic val) {
    final amt = payrollNum(val);
    if (amt.abs() > 0.005) earningRows.add((label: label, amount: amt));
  }

  addEarning('Basic', earningsMap['basic']);
  addEarning('HRA', earningsMap['hra']);
  addEarning('DA', earningsMap['da']);
  addEarning('Conveyance', earningsMap['conveyance']);
  for (final key in const ['custom_allowances', 'other_earnings']) {
    final list = earningsMap[key];
    if (list is List) {
      for (final item in list) {
        if (item is Map) {
          addEarning('${item['name'] ?? 'Allowance'}', item['amount']);
        }
      }
    }
  }
  addEarning('Special Allowance', earningsMap['special_allowance']);
  addEarning('Overtime', earningsMap['overtime_amount'] ?? emp['overtime_amount']);
  addEarning('Bonus', earningsMap['bonus_amount'] ?? emp['bonus_amount']);
  addEarning('Arrears', earningsMap['arrears_amount'] ?? emp['arrears_amount']);
  addEarning(
    'Manual Adjustment',
    earningsMap['manual_adjustment'] ?? emp['manual_adjustment'],
  );
  addEarning(
    'Expense Reimbursement',
    earningsMap['reimbursement_amount'] ?? emp['reimbursement_amount'],
  );

  final deductionRows = <({String label, double amount})>[];
  void addDeduction(String label, dynamic val) {
    final amt = payrollNum(val);
    if (amt > 0.005) deductionRows.add((label: label, amount: amt));
  }

  addDeduction(
    'Attendance / LOP',
    deductionsMap['unpaid_leave_and_attendance'] ?? emp['attendance_deduction'],
  );
  addDeduction('PF (Employee)', deductionsMap['pf_employee'] ?? emp['pf_employee']);
  addDeduction('ESI (Employee)', deductionsMap['esi_employee'] ?? emp['esi_employee']);
  addDeduction('Professional Tax', deductionsMap['pt_amount'] ?? emp['pt_amount']);
  addDeduction('TDS', deductionsMap['tds_amount'] ?? emp['tds_amount']);
  addDeduction(
    'Advance Recovery',
    deductionsMap['loan_advance_recovery'] ?? emp['advance_recovery'],
  );
  if (deductionsMap['other_deductions'] is List) {
    for (final item in deductionsMap['other_deductions'] as List) {
      if (item is Map) {
        addDeduction('${item['name'] ?? 'Deduction'}', item['amount']);
      }
    }
  }

  Widget sectionTitle(String title) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 2),
        child: Text(
          title,
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: ink),
        ),
      );

  await showDialog(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${emp['full_name'] ?? 'Employee'}',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: ink),
                ),
                const SizedBox(height: 2),
                Text(
                  subParts.join(' · '),
                  style: const TextStyle(color: muted, fontSize: 13.5, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 12),
                kvRow('Monthly gross', formatPayrollInr(payrollNum(emp['monthly_gross']))),
                kvRow('Days present', '${emp['present_days'] ?? 0} of ${emp['working_days'] ?? 0}'),
                kvRow('Paid leave', '${emp['paid_leave_days'] ?? 0} days'),
                kvRow('Unpaid leave', '${emp['unpaid_leave_days'] ?? 0} days'),
                sectionTitle('Earnings'),
                for (final r in earningRows)
                  kvRow(r.label, formatPayrollInr(r.amount)),
                kvRow(
                  'Gross',
                  formatPayrollInr(payrollNum(emp['gross_earnings'])),
                  bold: true,
                ),
                sectionTitle('Deductions'),
                for (final r in deductionRows)
                  kvRow(r.label, '− ${formatPayrollInr(r.amount)}'),
                kvRow(
                  'Total',
                  formatPayrollInr(payrollNum(emp['total_deductions'])),
                  bold: true,
                ),
                kvRow(
                  'Net payable',
                  formatPayrollInr(payrollNum(emp['net_payable'])),
                  valueColor: green,
                  bold: true,
                ),
                const SizedBox(height: 18),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: ink,
                      side: const BorderSide(color: line),
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                    ),
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Close', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

// Future<void> openPayrollPayslipDialog(BuildContext context, dynamic emp) async {
//   final res = await ApiClient.get(
//     Uri.parse('${ApiClient.apiHost}/api/payroll/processing/payslip/${emp['run_emp_id']}'),
//   );
//   final body = jsonDecode(res.body);
//   if (res.statusCode != 200 || body['success'] != true) {
//     if (context.mounted) {
//       showPayrollSnack(context, body['message'] ?? 'Payslip unavailable', isError: true);
//     }
//     return;
//   }
//   final d = body['data'];
//   if (!context.mounted) return;
//   await showDialog(
//     context: context,
//     builder: (ctx) => AlertDialog(
//       backgroundColor: Colors.white,
//       surfaceTintColor: Colors.white,
//       title: Text('${d['company_name'] ?? 'Company'} — Payslip'),
//       content: SizedBox(
//         width: 440,
//         child: Column(
//           mainAxisSize: MainAxisSize.min,
//           crossAxisAlignment: CrossAxisAlignment.start,
//           children: [
//             Text('Employee: ${d['full_name']} (${d['emp_code']})', style: const TextStyle(fontWeight: FontWeight.bold)),
//             Text('Department: ${d['department_name'] ?? '-'} | Period: ${d['pay_month']}/${d['pay_year']}'),
//             Text('Run Code: ${d['run_code']} | Status: ${d['payment_status']}'),
//             const Divider(height: 18),
//             Text('Gross Earnings: ₹${payrollNum(d['gross_earnings']).toStringAsFixed(2)}'),
//             Text('Total Deductions: ₹${payrollNum(d['total_deductions']).toStringAsFixed(2)}'),
//             const SizedBox(height: 6),
//             Text(
//               'Net Salary Paid: ₹${payrollNum(d['net_payable']).toStringAsFixed(2)}',
//               style: const TextStyle(
//                 fontWeight: FontWeight.bold,
//                 fontSize: 17,
//                 color: Color(0xFF0F766E),
//               ),
//             ),
//           ],
//         ),
//       ),
//       actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
//     ),
//   );
// }
Future<void> openPayrollPayslipDialog(BuildContext context, dynamic emp) async {
  final id = int.tryParse('${emp['run_emp_id']}');
  if (id == null) {
    showPayrollSnack(context, 'Payslip unavailable', isError: true);
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => PayslipScreen(runEmpId: id)),
  );
}

class PayrollDropdownOption<T> {
  final T value;
  final String label;
  const PayrollDropdownOption({required this.value, required this.label});
}

class PayrollSearchDropdown<T> extends StatelessWidget {
  final String title;
  final T value;
  final List<PayrollDropdownOption<T>> options;
  final ValueChanged<T> onChanged;
  final String searchHint;

  const PayrollSearchDropdown({
    super.key,
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
    this.searchHint = 'Search...',
  });

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF101714);
    const muted = Color(0xFF6F7A73);
    const line = Color(0xFFCBD5E1);
    const soft = Color(0xFFF1F5F9);
    const em = Color(0xFF16A34A);
    const emTint = Color(0xFFDFF3EA);

    final selected = options.cast<PayrollDropdownOption<T>?>().firstWhere(
          (o) => o?.value == value,
          orElse: () => options.isNotEmpty ? options.first : null,
        );

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () async {
        String query = '';
        final picked = await showDialog<PayrollDropdownOption<T>>(
          context: context,
          barrierColor: Colors.black.withValues(alpha: 0.28),
          builder: (ctx) => StatefulBuilder(
            builder: (ctx, setS) {
              final filtered = options.where((o) {
                if (query.trim().isEmpty) return true;
                return o.label.toLowerCase().contains(query.trim().toLowerCase());
              }).toList();

              return Dialog(
                backgroundColor: Colors.white,
                surfaceTintColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360, maxHeight: 440),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: ink)),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.close_rounded, size: 19, color: muted),
                              onPressed: () => Navigator.pop(ctx),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          autofocus: true,
                          decoration: InputDecoration(
                            hintText: searchHint,
                            prefixIcon: const Icon(Icons.search_rounded, size: 18, color: muted),
                            isDense: true,
                            filled: true,
                            fillColor: soft,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                          ),
                          onChanged: (v) => setS(() => query = v),
                        ),
                        const SizedBox(height: 10),
                        Flexible(
                          child: filtered.isEmpty
                              ? const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 24),
                                  child: Center(
                                    child: Text('No matching options', style: TextStyle(color: muted)),
                                  ),
                                )
                              : ListView.separated(
                                  shrinkWrap: true,
                                  itemCount: filtered.length,
                                  separatorBuilder: (_, __) => const SizedBox(height: 4),
                                  itemBuilder: (_, i) {
                                    final item = filtered[i];
                                    final isSel = item.value == value;
                                    return InkWell(
                                      borderRadius: BorderRadius.circular(12),
                                      onTap: () => Navigator.pop(ctx, item),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                        decoration: BoxDecoration(
                                          color: isSel ? emTint : Colors.transparent,
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                item.label,
                                                style: TextStyle(
                                                  fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
                                                  color: isSel ? const Color(0xFF0B5A32) : ink,
                                                ),
                                              ),
                                            ),
                                            if (isSel)
                                              const Icon(Icons.check_rounded, size: 18, color: em),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        );
        if (picked != null) {
          onChanged(picked.value);
        }
      },
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: line),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                selected?.label ?? 'Select...',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: ink, fontWeight: FontWeight.w600, fontSize: 13.5),
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: muted),
          ],
        ),
      ),
    );
  }
}
