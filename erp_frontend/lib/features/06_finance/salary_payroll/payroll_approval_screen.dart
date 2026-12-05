import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/network/api_client.dart';
import 'payroll_shared.dart';

class PayrollApprovalScreen extends StatefulWidget {
  const PayrollApprovalScreen({super.key});

  @override
  State<PayrollApprovalScreen> createState() => _PayrollApprovalScreenState();
}

class _PayrollApprovalScreenState extends State<PayrollApprovalScreen> {
  static const _ink = Color(0xFF101714);
  static const _muted = Color(0xFF6F7A73);
  static const _line = Color(0xFFCBD5E1);
  static const _soft = Color(0xFFF1F5F9);
  static const _em = Color(0xFF16A34A);
  static const _emTint = Color(0xFFDFF3EA);
  static const _greenText = Color(0xFF15803D);
  static const _red = Color(0xFFE5483B);

  bool _loading = true;
  String? _error;

  bool _canView = false;
  bool _canApprove = false;

  List<dynamic> _runs = [];
  int? _selectedRunId;
  Map<String, dynamic>? _activeRun;
  List<dynamic> _runEmployees = [];
  String _search = '';

  static const _months = [
    '',
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  String _periodLabel(Map<String, dynamic>? run) {
    if (run == null) return 'No payroll run selected';
    final m = int.tryParse('${run['pay_month'] ?? 0}') ?? 0;
    final y = '${run['pay_year'] ?? ''}';
    final monthName = (m >= 1 && m <= 12) ? _months[m] : '${run['pay_month']}';
    return '$monthName $y • ${run['run_code'] ?? ''}';
  }

  @override
  void initState() {
    super.initState();
    _initAndLoad();
  }

  Future<void> _initAndLoad() async {
    final perms = await loadPayrollPermissions([
      'payroll_approval_view',
      'payroll_approval_approve',
    ]);
    if (!mounted) return;
    _canView = perms['payroll_approval_view'] ?? false;
    _canApprove = perms['payroll_approval_approve'] ?? false;

    if (!_canView) {
      setState(() {
        _loading = false;
        _error = 'Access denied: You do not have permission to view Payroll Approval.';
      });
      return;
    }
    await _loadAll();
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiClient.get(
        Uri.parse('${ApiClient.apiHost}/api/payroll/processing/runs'),
      );
      final runsBody = jsonDecode(res.body);
      final runs = (runsBody['data'] as List?) ?? [];

      int? targetRunId = _selectedRunId;
      if (targetRunId == null || !runs.any((r) => r['run_id'] == targetRunId)) {
        final pendingReview = runs.firstWhere(
          (r) => r['status'] == 'UNDER_REVIEW' || r['status'] == 'DRAFT',
          orElse: () => runs.isNotEmpty ? runs.first : null,
        );
        targetRunId = pendingReview != null ? pendingReview['run_id'] as int : null;
      }

      Map<String, dynamic>? activeRun;
      List<dynamic> runEmps = [];
      if (targetRunId != null) {
        final detRes = await ApiClient.get(
          Uri.parse('${ApiClient.apiHost}/api/payroll/processing/runs/$targetRunId'),
        );
        final detBody = jsonDecode(detRes.body);
        if (detRes.statusCode == 200 && detBody['success'] == true) {
          activeRun = Map<String, dynamic>.from(detBody['data']['run']);
          runEmps = (detBody['data']['employees'] as List?) ?? [];
        }
      }

      if (!mounted) return;
      setState(() {
        _runs = runs;
        _selectedRunId = targetRunId;
        _activeRun = activeRun;
        _runEmployees = runEmps;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _changeStatus(String action, {String reason = ''}) async {
    if (!_canApprove || _selectedRunId == null) return;
    final res = await ApiClient.post(
      Uri.parse('${ApiClient.apiHost}/api/payroll/processing/runs/$_selectedRunId/status'),
      body: jsonEncode({'action': action, 'reason': reason}),
    );
    final body = jsonDecode(res.body);
    if (!mounted) return;
    showPayrollSnack(
      context,
      body['message'] ?? 'Payroll status updated!',
      isError: res.statusCode != 200,
    );
    await _loadAll();
  }

  Future<void> _promptReasonAndRun(String action, String title, String hint) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        title: Text(title),
        content: TextField(
          controller: ctrl,
          decoration: InputDecoration(labelText: hint, border: const OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _changeStatus(action, reason: ctrl.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    final run = _activeRun;
    final runStatus = '${run?['status'] ?? 'NO RUN'}';
    final isWide = MediaQuery.sizeOf(context).width >= 820;
    final filtered = _runEmployees.where((e) {
      if (_search.trim().isEmpty) return true;
      final q = _search.toLowerCase();
      return '${e['full_name']} ${e['emp_code']} ${e['department_name'] ?? ''}'
          .toLowerCase()
          .contains(q);
    }).toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator(color: _em))
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!, style: const TextStyle(color: _red, fontWeight: FontWeight.w600)),
                    ),
                  )
                : Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120),
                      child: ListView(
                        padding: EdgeInsets.fromLTRB(isWide ? 28 : 16, isWide ? 24 : 14, isWide ? 28 : 16, 40),
                        children: [
                          // 1. HEADER
                          Row(
                            crossAxisAlignment: isWide ? CrossAxisAlignment.end : CrossAxisAlignment.center,
                            children: [
                              if (!isWide && Navigator.canPop(context)) ...[
                                IconButton(
                                  icon: const Icon(Icons.arrow_back_rounded, size: 21, color: _ink),
                                  onPressed: () => Navigator.pop(context),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            'Payroll approval',
                                            style: TextStyle(
                                              fontSize: isWide ? 28 : 20,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: -0.6,
                                              color: _ink,
                                              height: 1.15,
                                            ),
                                          ),
                                        ),
                                        if (run != null) ...[
                                          const SizedBox(width: 12),
                                          payrollStatusBadge(runStatus),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      _periodLabel(run),
                                      style: const TextStyle(color: _muted, fontSize: 13.5, fontWeight: FontWeight.w500),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              IconButton(
                                tooltip: 'Refresh',
                                onPressed: _loadAll,
                                style: IconButton.styleFrom(
                                  backgroundColor: _soft,
                                  foregroundColor: _ink,
                                ),
                                icon: const Icon(Icons.refresh_rounded, size: 19),
                              ),
                              if (isWide && run != null && _canApprove && !['APPROVED', 'PAID'].contains(runStatus)) ...[
                                if (runStatus == 'UNDER_REVIEW') ...[
                                  const SizedBox(width: 8),
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFFB87100),
                                      side: const BorderSide(color: Color(0xFFFDE68A)),
                                      backgroundColor: const Color(0xFFFFFBEB),
                                      shape: const StadiumBorder(),
                                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                                    ),
                                    onPressed: () => _promptReasonAndRun(
                                      'REJECT',
                                      'Send Back to Draft?',
                                      'Reason for revision',
                                    ),
                                    icon: const Icon(Icons.undo_rounded, size: 17),
                                    label: const Text('Send back', style: TextStyle(fontWeight: FontWeight.w700)),
                                  ),
                                ],
                                const SizedBox(width: 8),
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: _em,
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: const StadiumBorder(),
                                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
                                  ),
                                  onPressed: () => _changeStatus('APPROVE'),
                                  icon: const Icon(Icons.verified_outlined, size: 18),
                                  label: const Text('Approve payroll', style: TextStyle(fontWeight: FontWeight.w700)),
                                ),
                              ],
                              if (isWide && run != null && _canApprove && runStatus == 'APPROVED') ...[
                                const SizedBox(width: 8),
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: _ink,
                                    side: const BorderSide(color: _line),
                                    shape: const StadiumBorder(),
                                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                                  ),
                                  onPressed: () => _promptReasonAndRun(
                                    'REOPEN',
                                    'Reopen Approved Payroll?',
                                    'Reason for reopening',
                                  ),
                                  icon: const Icon(Icons.lock_open_rounded, size: 17),
                                  label: const Text('Reopen payroll', style: TextStyle(fontWeight: FontWeight.w700)),
                                ),
                              ],
                            ],
                          ),

                          if (!isWide && run != null && _canApprove) ...[
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                if (!['APPROVED', 'PAID'].contains(runStatus)) ...[
                                  ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _em,
                                      foregroundColor: Colors.white,
                                      elevation: 0,
                                      shape: const StadiumBorder(),
                                    ),
                                    onPressed: () => _changeStatus('APPROVE'),
                                    icon: const Icon(Icons.verified_outlined, size: 17),
                                    label: const Text('Approve payroll', style: TextStyle(fontWeight: FontWeight.w700)),
                                  ),
                                  if (runStatus == 'UNDER_REVIEW')
                                    OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: const Color(0xFFB87100),
                                        side: const BorderSide(color: Color(0xFFFDE68A)),
                                        shape: const StadiumBorder(),
                                      ),
                                      onPressed: () => _promptReasonAndRun('REJECT', 'Send Back to Draft?', 'Reason for revision'),
                                      icon: const Icon(Icons.undo_rounded, size: 16),
                                      label: const Text('Send back'),
                                    ),
                                ],
                                if (runStatus == 'APPROVED')
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: _ink,
                                      side: const BorderSide(color: _line),
                                      shape: const StadiumBorder(),
                                    ),
                                    onPressed: () => _promptReasonAndRun('REOPEN', 'Reopen Approved Payroll?', 'Reason for reopening'),
                                    icon: const Icon(Icons.lock_open_rounded, size: 16),
                                    label: const Text('Reopen payroll'),
                                  ),
                              ],
                            ),
                          ],

                          const SizedBox(height: 20),

                          // 2. SUMMARY STRIP
                          Container(
                            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
                            decoration: BoxDecoration(
                              color: _soft.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: _line),
                            ),
                            child: isWide
                                ? IntrinsicHeight(
                                    child: Row(
                                      children: [
                                        Expanded(child: _statItem('Staff count', '${run?['total_employees'] ?? 0} employees', _ink)),
                                        const VerticalDivider(width: 28, color: _line),
                                        Expanded(child: _statItem('Total gross', formatPayrollInr(payrollNum(run?['total_gross'])), _ink)),
                                        const VerticalDivider(width: 28, color: _line),
                                        Expanded(child: _statItem('Total deductions', '-${formatPayrollInr(payrollNum(run?['total_deductions']))}', _red)),
                                        const VerticalDivider(width: 28, color: _line),
                                        Expanded(child: _statItem('Net payable', formatPayrollInr(payrollNum(run?['total_net_pay'])), _greenText)),
                                      ],
                                    ),
                                  )
                                : Wrap(
                                    spacing: 20,
                                    runSpacing: 12,
                                    children: [
                                      _statItem('Staff', '${run?['total_employees'] ?? 0}', _ink),
                                      _statItem('Gross', formatPayrollInr(payrollNum(run?['total_gross'])), _ink),
                                      _statItem('Deductions', '-${formatPayrollInr(payrollNum(run?['total_deductions']))}', _red),
                                      _statItem('Net payable', formatPayrollInr(payrollNum(run?['total_net_pay'])), _greenText),
                                    ],
                                  ),
                          ),

                          const SizedBox(height: 18),

                          // 3. FILTER TOOLBAR
                          Wrap(
                            spacing: 12,
                            runSpacing: 10,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (_runs.isNotEmpty)
                                SizedBox(
                                  width: isWide ? 320 : double.infinity,
                                  height: 44,
                                  child: DropdownButtonFormField<int>(
                                    key: ValueKey('app_run_$_selectedRunId'),
                                    initialValue: _selectedRunId,
                                    isExpanded: true,
                                    decoration: InputDecoration(
                                      filled: true,
                                      fillColor: Colors.white,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: _line)),
                                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: _line)),
                                    ),
                                    items: _runs
                                        .map<DropdownMenuItem<int>>(
                                          (r) => DropdownMenuItem(
                                            value: r['run_id'] as int,
                                            child: Text(
                                              '${r['pay_month']}/${r['pay_year']} — ${r['run_code']} (${r['status']})',
                                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: _ink),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        )
                                        .toList(),
                                    onChanged: (v) {
                                      if (v != null) {
                                        _selectedRunId = v;
                                        _loadAll();
                                      }
                                    },
                                  ),
                                ),
                              SizedBox(
                                width: isWide ? 300 : double.infinity,
                                height: 44,
                                child: TextField(
                                  style: const TextStyle(fontSize: 13.5, color: _ink),
                                  decoration: InputDecoration(
                                    hintText: 'Search employee or department...',
                                    hintStyle: const TextStyle(color: _muted, fontSize: 13.5),
                                    prefixIcon: const Icon(Icons.search_rounded, size: 19, color: _muted),
                                    filled: true,
                                    fillColor: Colors.white,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: _line)),
                                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: _line)),
                                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: _em, width: 1.4)),
                                  ),
                                  onChanged: (v) => setState(() => _search = v),
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 16),

                          // 4. EMPLOYEES TABLE (DESKTOP) / CARDS (MOBILE)
                          if (_runs.isEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 48),
                              child: Center(
                                child: Text(
                                  'No payroll runs available for review.',
                                  style: TextStyle(color: _muted, fontSize: 14),
                                ),
                              ),
                            )
                          else if (filtered.isEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 48),
                              child: Center(
                                child: Text('No matching employees found.', style: TextStyle(color: _muted, fontSize: 14)),
                              ),
                            )
                          else if (isWide)
                            Container(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: _line),
                              ),
                              child: Column(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                                    decoration: const BoxDecoration(
                                      color: Color(0xFFFAFBF9),
                                      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                                      border: Border(bottom: BorderSide(color: _line)),
                                    ),
                                    child: const Row(
                                      children: [
                                        Expanded(flex: 3, child: Text('Employee', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                        Expanded(flex: 2, child: Text('Department', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                        Expanded(flex: 2, child: Text('Attendance', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                        Expanded(flex: 2, child: Text('Gross', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                        Expanded(flex: 2, child: Text('Deductions', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                        Expanded(flex: 2, child: Text('Net payable', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                        SizedBox(width: 110, child: Text('Review', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                      ],
                                    ),
                                  ),
                                  ...filtered.map((e) {
                                    final canPayslip = ['APPROVED', 'PAID'].contains(runStatus);
                                    return Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                                      decoration: const BoxDecoration(
                                        border: Border(bottom: BorderSide(color: _line)),
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            flex: 3,
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text('${e['full_name'] ?? '-'}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: _ink)),
                                                Text('${e['emp_code'] ?? ''}', style: const TextStyle(fontSize: 12, color: _muted)),
                                              ],
                                            ),
                                          ),
                                          Expanded(
                                            flex: 2,
                                            child: Text('${e['department_name'] ?? '-'}', style: const TextStyle(fontSize: 13.5, color: _ink)),
                                          ),
                                          Expanded(
                                            flex: 2,
                                            child: Text('${e['present_days']} / ${e['working_days']} days', style: const TextStyle(fontSize: 13, color: _muted, fontWeight: FontWeight.w600)),
                                          ),
                                          Expanded(
                                            flex: 2,
                                            child: Text(
                                              formatPayrollInr(payrollNum(e['gross_earnings'])),
                                              textAlign: TextAlign.right,
                                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: _ink),
                                            ),
                                          ),
                                          Expanded(
                                            flex: 2,
                                            child: Text(
                                              '-${formatPayrollInr(payrollNum(e['total_deductions']))}',
                                              textAlign: TextAlign.right,
                                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: _red),
                                            ),
                                          ),
                                          Expanded(
                                            flex: 2,
                                            child: Text(
                                              formatPayrollInr(payrollNum(e['net_payable'])),
                                              textAlign: TextAlign.right,
                                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: _greenText),
                                            ),
                                          ),
                                          SizedBox(
                                            width: 110,
                                            child: Row(
                                              mainAxisAlignment: MainAxisAlignment.end,
                                              children: [
                                                IconButton(
                                                  tooltip: 'Salary Breakup',
                                                  style: IconButton.styleFrom(backgroundColor: _soft),
                                                  icon: const Icon(Icons.visibility_outlined, size: 17, color: _ink),
                                                  onPressed: () => showPayrollBreakupDialog(context, e, periodLabel: _periodLabel(run)),
                                                ),
                                                if (canPayslip) ...[
                                                  const SizedBox(width: 6),
                                                  IconButton(
                                                    tooltip: 'Payslip',
                                                    style: IconButton.styleFrom(backgroundColor: _emTint),
                                                    icon: const Icon(Icons.receipt_long_outlined, size: 17, color: _greenText),
                                                    onPressed: () => openPayrollPayslipDialog(context, e),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  }),
                                ],
                              ),
                            )
                          else
                            ...filtered.map((e) {
                              final canPayslip = ['APPROVED', 'PAID'].contains(runStatus);
                              return Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: _line),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text('${e['full_name'] ?? '-'}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: _ink)),
                                              Text('${e['emp_code'] ?? ''} • ${e['department_name'] ?? '-'}', style: const TextStyle(fontSize: 12, color: _muted)),
                                            ],
                                          ),
                                        ),
                                        Text(
                                          formatPayrollInr(payrollNum(e['net_payable'])),
                                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _greenText),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Row(
                                      children: [
                                        Text('Work: ${e['present_days']}/${e['working_days']}', style: const TextStyle(fontSize: 12, color: _muted)),
                                        const Spacer(),
                                        TextButton.icon(
                                          onPressed: () => showPayrollBreakupDialog(context, e, periodLabel: _periodLabel(run)),
                                          icon: const Icon(Icons.visibility_outlined, size: 16),
                                          label: const Text('Breakup'),
                                        ),
                                        if (canPayslip)
                                          TextButton.icon(
                                            onPressed: () => openPayrollPayslipDialog(context, e),
                                            icon: const Icon(Icons.receipt_long_outlined, size: 16, color: _greenText),
                                            label: const Text('Payslip', style: TextStyle(color: _greenText)),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            }),
                        ],
                      ),
                    ),
                  ),
      ),
    );
  }

  Widget _statItem(String label, String value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _muted)),
        const SizedBox(height: 4),
        Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.4, color: color)),
      ],
    );
  }
}
