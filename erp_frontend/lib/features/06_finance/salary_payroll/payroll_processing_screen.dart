import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../../core/network/api_client.dart';
import '../../../core/utils/web_open_helper.dart';
import 'payroll_shared.dart';

typedef SalaryCalculationScreen = PayrollProcessingScreen;

class PayrollProcessingScreen extends StatefulWidget {
  const PayrollProcessingScreen({super.key});

  @override
  State<PayrollProcessingScreen> createState() => _PayrollProcessingScreenState();
}

class _PayrollProcessingScreenState extends State<PayrollProcessingScreen>
    with SingleTickerProviderStateMixin {
  static const _ink = Color(0xFF101714);
  static const _muted = Color(0xFF6F7A73);
  static const _line = Color(0xFFCBD5E1);
  static const _soft = Color(0xFFF1F5F9);
  static const _em = Color(0xFF16A34A);
  static const _emDark = Color(0xFF0B3D2C);
  static const _emTint = Color(0xFFDFF3EA);
  static const _lime = Color(0xFFDCF58A);
  static const _red = Color(0xFFE5483B);
  static const _redTint = Color(0xFFFDEBE8);

  late TabController _tabs;
  bool _loading = true;
  String? _error;

  bool _canView = false;
  bool _canCreate = false;
  bool _canEdit = false;
  bool _canDelete = false;

  List<dynamic> _runs = [];
  int? _selectedRunId;
  Map<String, dynamic>? _activeRun;
  List<dynamic> _runEmployees = [];
  Map<String, dynamic> _payrollSettings = {};
  Map<String, dynamic> _statutorySettings = {};
  List<dynamic> _reportRows = [];
  List<dynamic> _deptSummary = [];

  String _search = '';
  String? _deptFilter;
  String? _tplFilter;
  String? _statusFilter;
  String _selectedDaysMode = 'CALENDAR_DAYS';
  String _savedDaysMode = 'CALENDAR_DAYS';

  static const _monthNames = [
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

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
    _initAndLoad();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _initAndLoad() async {
    final perms = await loadPayrollPermissions([
      'salary_calc_view',
      'salary_calc_create',
      'salary_calc_edit',
      'salary_calc_delete',
    ]);
    if (!mounted) return;
    _canView = perms['salary_calc_view'] ?? false;
    _canCreate = perms['salary_calc_create'] ?? false;
    _canEdit = perms['salary_calc_edit'] ?? false;
    _canDelete = perms['salary_calc_delete'] ?? false;

    if (!_canView) {
      setState(() {
        _loading = false;
        _error = 'Access denied: You do not have permission to view Salary Calculation.';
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
      final res = await Future.wait([
        ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/payroll/processing/runs')),
        ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/payroll/processing/settings')),
        ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/payroll/processing/reports')),
      ]);
      final runsBody = jsonDecode(res[0].body);
      final setBody = jsonDecode(res[1].body);
      final repBody = res[2].statusCode == 200 ? jsonDecode(res[2].body) : {};

      final runs = (runsBody['data'] as List?) ?? [];
      int? targetRunId = _selectedRunId;
      if (targetRunId == null || !runs.any((r) => r['run_id'] == targetRunId)) {
        targetRunId = runs.isNotEmpty ? runs.first['run_id'] as int : null;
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

      final pSettings = Map<String, dynamic>.from(setBody['data']?['payroll'] ?? {});
      final mode = '${pSettings['days_in_month_mode'] ?? 'CALENDAR_DAYS'}';

      if (!mounted) return;
      setState(() {
        _runs = runs;
        _selectedRunId = targetRunId;
        _activeRun = activeRun;
        _runEmployees = runEmps;
        _payrollSettings = pSettings;
        _statutorySettings = Map<String, dynamic>.from(setBody['data']?['statutory'] ?? {});
        _selectedDaysMode = mode;
        _savedDaysMode = mode;
        _reportRows = (repBody['data']?['rows'] as List?) ?? [];
        _deptSummary = (repBody['data']?['deptSummary'] as List?) ?? [];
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

  Future<void> _selectRun(int runId) async {
    _selectedRunId = runId;
    await _loadAll();
  }

  String _formatInr(num value) {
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

  String _periodSubtitle(dynamic run) {
    if (run == null) return 'Create a payroll run to calculate monthly salaries';
    final m = int.tryParse('${run['pay_month'] ?? 0}') ?? 0;
    final y = '${run['pay_year'] ?? ''}';
    final mName = (m >= 1 && m <= 12) ? _monthNames[m] : 'Month $m';
    return 'Payroll for $mName $y';
  }

  Future<void> _showCreateRunDialog() async {
    if (!_canCreate) return;
    final now = DateTime.now();
    int month = now.month;
    int year = now.year;
    final descCtrl = TextEditingController();
    bool submitting = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: const Text('New payroll run', style: TextStyle(fontWeight: FontWeight.w800, color: _ink)),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        initialValue: month,
                        decoration: InputDecoration(
                          labelText: 'Month',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        items: List.generate(
                          12,
                          (i) => DropdownMenuItem(value: i + 1, child: Text(_monthNames[i + 1])),
                        ),
                        onChanged: (v) => setS(() => month = v ?? month),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        initialValue: year,
                        decoration: InputDecoration(
                          labelText: 'Year',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        items: [year - 1, year, year + 1]
                            .map((y) => DropdownMenuItem(value: y, child: Text('$y')))
                            .toList(),
                        onChanged: (v) => setS(() => year = v ?? year),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descCtrl,
                  decoration: InputDecoration(
                    labelText: 'Notes / Description',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _em,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              ),
              onPressed: submitting
                  ? null
                  : () async {
                      setS(() => submitting = true);
                      final res = await ApiClient.post(
                        Uri.parse('${ApiClient.apiHost}/api/payroll/processing/runs'),
                        body: jsonEncode({
                          'pay_month': month,
                          'pay_year': year,
                          'description': descCtrl.text.trim(),
                        }),
                      );
                      final body = jsonDecode(res.body);
                      if (res.statusCode == 201 && body['success'] == true) {
                        _selectedRunId = body['run_id'];
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) showPayrollSnack(context, body['message'] ?? 'Salary calculated!');
                        await _loadAll();
                      } else {
                        setS(() => submitting = false);
                        if (mounted) showPayrollSnack(context, body['message'] ?? 'Failed', isError: true);
                      }
                    },
              child: Text(submitting ? 'Calculating...' : 'Calculate salary'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _submitForReview() async {
    if (!_canEdit || _selectedRunId == null) return;
    final res = await ApiClient.post(
      Uri.parse('${ApiClient.apiHost}/api/payroll/processing/runs/$_selectedRunId/status'),
      body: jsonEncode({'action': 'SUBMIT_REVIEW'}),
    );
    final body = jsonDecode(res.body);
    if (!mounted) return;
    showPayrollSnack(context, body['message'] ?? 'Submitted for approval!', isError: res.statusCode != 200);
    await _loadAll();
  }

  Future<void> _recalculate() async {
    if (!_canEdit || _selectedRunId == null) return;
    final res = await ApiClient.post(
      Uri.parse('${ApiClient.apiHost}/api/payroll/processing/runs/$_selectedRunId/recalculate'),
    );
    final body = jsonDecode(res.body);
    if (!mounted) return;
    showPayrollSnack(context, body['message'] ?? 'Recalculated ${_runEmployees.length} employees', isError: res.statusCode != 200);
    await _loadAll();
  }

  Future<void> _deleteRun() async {
    if (!_canDelete || _selectedRunId == null) return;
    final runCode = '${_activeRun?['run_code'] ?? ''}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Text('Delete this draft?', style: TextStyle(fontWeight: FontWeight.w800, color: _ink)),
        content: Text(
          'Payroll draft $runCode for ${_runEmployees.length} employees will be removed. This cannot be undone.',
          style: const TextStyle(color: _muted),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _red,
              foregroundColor: Colors.white,
              shape: const StadiumBorder(),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete draft'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final res = await ApiClient.delete(
      Uri.parse('${ApiClient.apiHost}/api/payroll/processing/runs/$_selectedRunId'),
    );
    final body = jsonDecode(res.body);
    if (!mounted) return;
    if (res.statusCode == 200 && body['success'] == true) {
      _selectedRunId = null;
      showPayrollSnack(context, body['message'] ?? 'Draft deleted');
      await _loadAll();
    } else {
      showPayrollSnack(context, body['message'] ?? 'Delete failed', isError: true);
    }
  }

  Future<void> _showAdjustDialog(dynamic emp) async {
    if (!_canEdit) return;
    final bonusCtrl = TextEditingController(text: '${emp['bonus_amount'] ?? 0}');
    final arrearsCtrl = TextEditingController(text: '${emp['arrears_amount'] ?? 0}');
    final dedCtrl = TextEditingController(text: '${emp['manual_deduction'] ?? 0}');
    final noteCtrl = TextEditingController(text: '${emp['remarks'] ?? ''}');

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text('Adjust salary — ${emp['full_name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: bonusCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Bonus (₹)',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: arrearsCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Arrears (₹)',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: dedCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Other Deduction (₹)',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: noteCtrl,
                decoration: InputDecoration(
                  labelText: 'Remarks',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _em,
              foregroundColor: Colors.white,
              shape: const StadiumBorder(),
            ),
            onPressed: () async {
              final res = await ApiClient.put(
                Uri.parse('${ApiClient.apiHost}/api/payroll/processing/runs/$_selectedRunId/employees/${emp['run_emp_id']}'),
                body: jsonEncode({
                  'bonus_amount': payrollNum(bonusCtrl.text),
                  'arrears_amount': payrollNum(arrearsCtrl.text),
                  'manual_deduction': payrollNum(dedCtrl.text),
                  'remarks': noteCtrl.text.trim(),
                }),
              );
              final body = jsonDecode(res.body);
              if (res.statusCode == 200 && body['success'] == true) {
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) showPayrollSnack(context, 'Salary adjusted!');
                await _loadAll();
              } else {
                if (mounted) showPayrollSnack(context, body['message'] ?? 'Update failed', isError: true);
              }
            },
            child: const Text('Save changes'),
          ),
        ],
      ),
    );
  }

  BoxDecoration _cardDecoration() => BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: _line),
        boxShadow: const [
          BoxShadow(color: Color(0x0A101714), blurRadius: 2, offset: Offset(0, 1)),
          BoxShadow(color: Color(0x0F101714), blurRadius: 24, offset: Offset(0, 8)),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final run = _activeRun;
    final runStatus = '${run?['status'] ?? 'NO RUN'}';
    final depts = _runEmployees
        .map((e) => (e['department_name']?.toString().trim().isNotEmpty == true)
            ? e['department_name'].toString()
            : 'No department')
        .toSet()
        .toList();
    final tpls = _runEmployees
        .map((e) => (e['template_name']?.toString().trim().isNotEmpty == true)
            ? e['template_name'].toString()
            : 'Not assigned')
        .toSet()
        .toList();
    final filtered = _runEmployees.where((e) {
      final empDept = (e['department_name']?.toString().trim().isNotEmpty == true)
          ? e['department_name'].toString()
          : 'No department';
      final empTpl = (e['template_name']?.toString().trim().isNotEmpty == true)
          ? e['template_name'].toString()
          : 'Not assigned';
      if (_deptFilter != null && empDept != _deptFilter) return false;
      if (_tplFilter != null && empTpl != _tplFilter) return false;
      if (_statusFilter == 'Calculated' && payrollNum(e['net_payable']) <= 0) return false;
      if (_statusFilter == 'Pending' && payrollNum(e['net_payable']) > 0) return false;
      if (_search.trim().isNotEmpty) {
        final q = _search.toLowerCase();
        return '${e['full_name']} ${e['emp_code']}'.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator(color: _em))
            : _error != null
                ? Center(child: Text(_error!, style: const TextStyle(color: _red)))
                : Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: double.infinity),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(24, 18, 24, 14),
                            child: LayoutBuilder(
                              builder: (context, headerConstraints) {
                                final isMobileHeader = headerConstraints.maxWidth < 600;
                                return Row(
                                  crossAxisAlignment: isMobileHeader ? CrossAxisAlignment.center : CrossAxisAlignment.end,
                                  children: [
                                    if (isMobileHeader && Navigator.canPop(context)) ...[
                                      IconButton(
                                        icon: const Icon(Icons.arrow_back_rounded, size: 21, color: _ink),
                                        onPressed: () {
                                          if (Navigator.canPop(context)) Navigator.pop(context);
                                        },
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                      ),
                                      const SizedBox(width: 4),
                                    ],
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Salary calculation',
                                            style: TextStyle(
                                              fontSize: isMobileHeader ? 20 : 28,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: isMobileHeader ? -0.4 : -0.7,
                                              color: _ink,
                                              height: 1.15,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            _periodSubtitle(run),
                                            style: TextStyle(
                                              color: _muted,
                                              fontSize: isMobileHeader ? 12.5 : 14,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (_canCreate) ...[
                                      const SizedBox(width: 10),
                                      ElevatedButton.icon(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: _em,
                                          foregroundColor: Colors.white,
                                          elevation: 0,
                                          shape: const StadiumBorder(),
                                          padding: EdgeInsets.symmetric(
                                            horizontal: isMobileHeader ? 12 : 18,
                                            vertical: isMobileHeader ? 9 : 13,
                                          ),
                                          tapTargetSize: isMobileHeader ? MaterialTapTargetSize.shrinkWrap : null,
                                        ),
                                        onPressed: _showCreateRunDialog,
                                        icon: Icon(Icons.add_rounded, size: isMobileHeader ? 16 : 18),
                                        label: Text(
                                          isMobileHeader ? 'New run' : 'New payroll run',
                                          style: TextStyle(
                                            fontSize: isMobileHeader ? 12.5 : 14,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                );
                              },
                            ),
                          ),
                          Container(
                            decoration: const BoxDecoration(
                              border: Border(bottom: BorderSide(color: _line)),
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: TabBar(
                              controller: _tabs,
                              isScrollable: true,
                              tabAlignment: TabAlignment.start,
                              labelColor: _ink,
                              unselectedLabelColor: _muted,
                              labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                              indicatorColor: _em,
                              indicatorWeight: 3,
                              dividerColor: Colors.transparent,
                              tabs: const [
                                Tab(text: 'Salary calculation'),
                                Tab(text: 'History and reports'),
                                Tab(text: 'Calculation rules'),
                              ],
                            ),
                          ),
                          Expanded(
                            child: TabBarView(
                              controller: _tabs,
                              children: [
                                _buildCalculationTab(run, runStatus, depts, tpls, filtered),
                                _buildReportsTab(),
                                _buildSettingsTab(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
      ),
    );
  }

  // Widget _buildStatusStepper(String runStatus) {
  //   final normalized = runStatus.toUpperCase();
  //   int currentIdx = 0;
  //   if (normalized == 'UNDER_REVIEW') currentIdx = 1;
  //   if (normalized == 'APPROVED') currentIdx = 2;
  //   if (normalized == 'PAID') currentIdx = 3;
  //
  //   const labels = ['Draft', 'Under review', 'Approved', 'Paid'];

    // return Container(
    //   padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    //   decoration: _cardDecoration(),
    //   child: Wrap(
    //     spacing: 8,
    //     runSpacing: 8,
    //     crossAxisAlignment: WrapCrossAlignment.center,
    //     children: [
    //       const Padding(
    //         padding: EdgeInsets.only(right: 8),
    //         child: Text('Payroll status', style: TextStyle(fontWeight: FontWeight.w800, color: _ink)),
    //       ),
    //       for (int i = 0; i < labels.length; i++) ...[
    //         if (i > 0)
    //           Container(
    //             width: 24,
    //             height: 2,
    //             color: i <= currentIdx ? _em : _line,
    //           ),
    //         Row(
    //           mainAxisSize: MainAxisSize.min,
    //           children: [
    //             Container(
    //               width: 22,
    //               height: 22,
    //               alignment: Alignment.center,
    //               decoration: BoxDecoration(
    //                 shape: BoxShape.circle,
    //                 color: i < currentIdx
    //                     ? _em
    //                     : (i == currentIdx ? _lime : Colors.white),
    //                 border: Border.all(
    //                   color: i < currentIdx
    //                       ? _em
    //                       : (i == currentIdx ? _ink : _line),
    //                   width: 2,
    //                 ),
    //               ),
    //               child: Text(
    //                 i < currentIdx ? '✓' : '${i + 1}',
    //                 style: TextStyle(
    //                   fontSize: 11,
    //                   fontWeight: FontWeight.w800,
    //                   color: i < currentIdx ? Colors.white : _ink,
    //                 ),
    //               ),
    //             ),
    //             const SizedBox(width: 7),
    //             Text(
    //               labels[i],
    //               style: TextStyle(
    //                 fontWeight: i <= currentIdx ? FontWeight.w700 : FontWeight.w600,
    //                 color: i <= currentIdx ? _ink : _muted,
    //               ),
    //             ),
    //           ],
    //         ),
    //       ],
    //     ],
    //   ),
    // );
  // }

  Widget _buildKpiGrid(dynamic run, int processed, int pending) {
    final totalNet = payrollNum(run?['total_net_pay']);
    final totalGross = payrollNum(run?['total_gross']);
    final totalDed = payrollNum(run?['total_deductions']);
    final totalEmps = _runEmployees.length;

    final netCard = Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF15803D), _emDark],
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(color: Color(0x18101714), blurRadius: 20, offset: Offset(0, 8)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Total net payable', style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontWeight: FontWeight.w600, fontSize: 12.5)),
          const SizedBox(height: 4),
          Text(
            _formatInr(totalNet),
            style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: -0.8),
          ),
          const SizedBox(height: 2),
          Text('for $totalEmps employees', style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 12)),
        ],
      ),
    );

    Widget normalKpi(String title, String val, String sub, {Color valueColor = _ink}) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: _cardDecoration(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(color: _muted, fontWeight: FontWeight.w600, fontSize: 12.5)),
            const SizedBox(height: 4),
            Text(val, style: TextStyle(color: valueColor, fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.6)),
            const SizedBox(height: 2),
            Text(sub, style: const TextStyle(color: _muted, fontSize: 12)),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (ctx, c) {
        if (c.maxWidth >= 900) {
          return Row(
            children: [
              Expanded(flex: 13, child: netCard),
              const SizedBox(width: 12),
              Expanded(flex: 10, child: normalKpi('Total gross', _formatInr(totalGross), 'earnings this month')),
              const SizedBox(width: 12),
              Expanded(flex: 10, child: normalKpi('Total deductions', _formatInr(totalDed), 'tax, PF and other', valueColor: _red)),
              const SizedBox(width: 12),
              Expanded(
                flex: 10,
                child: normalKpi(
                  'Calculated / pending',
                  '$processed / $pending',
                  pending == 0 ? 'all salaries calculated' : '$pending pending calculation',
                ),
              ),
            ],
          );
        }
        return Column(
          children: [
            Row(
              children: [
                Expanded(child: netCard),
                const SizedBox(width: 10),
                Expanded(child: normalKpi('Total gross', _formatInr(totalGross), 'earnings this month')),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: normalKpi('Total deductions', _formatInr(totalDed), 'tax, PF and other', valueColor: _red)),
                const SizedBox(width: 10),
                Expanded(
                  child: normalKpi(
                    'Calculated / pending',
                    '$processed / $pending',
                    pending == 0 ? 'all salaries calculated' : '$pending pending',
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _labeledInput(String label, Widget child, {double? width}) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 4),
          child: Text(label, style: const TextStyle(fontSize: 12, color: _muted, fontWeight: FontWeight.w700)),
        ),
        child,
      ],
    );
    return width != null ? SizedBox(width: width, child: content) : content;
  }

  InputDecoration _pillFieldDeco({String? hint}) => InputDecoration(
        hintText: hint,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: _line)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: _line)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: _em, width: 1.6)),
      );

  Widget _buildCalculationTab(
    dynamic run,
    String runStatus,
    List<String> depts,
    List<String> tpls,
    List<dynamic> filtered,
  ) {
    final processed = _runEmployees.where((e) => payrollNum(e['net_payable']) > 0).length;
    final pending = _runEmployees.length - processed;
    final isEditable = run != null && !['APPROVED', 'PAID'].contains(runStatus);

    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 32),
      children: [

        if (run != null &&
            (runStatus == 'DRAFT' || runStatus == 'UNDER_REVIEW') &&
            (run['status_reason'] ?? '').toString().trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              '${runStatus == 'DRAFT' ? 'Sent back' : 'Reopened'}: ${run['status_reason']}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: runStatus == 'DRAFT' ? _red : const Color(0xFFD97706),
              ),
            ),
          ),

        // _buildStatusStepper(runStatus),
        // const SizedBox(height: 16),
        _buildKpiGrid(run, processed, pending),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            if (_runs.isNotEmpty)
              _labeledInput(
                'Payroll period',
                PayrollSearchDropdown<int>(
                  title: 'Select payroll period',
                  searchHint: 'Search period or run code...',
                  value: _selectedRunId ?? (_runs.first['run_id'] as int),
                  options: _runs
                      .map<PayrollDropdownOption<int>>(
                        (r) => PayrollDropdownOption<int>(
                          value: r['run_id'] as int,
                          label: '${r['pay_month']}/${r['pay_year']} · ${r['run_code']}',
                        ),
                      )
                      .toList(),
                  onChanged: (v) => _selectRun(v),
                ),
                width: 280,
              ),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (isEditable && _canEdit) ...[
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _ink,
                      side: const BorderSide(color: _line),
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    ),
                    onPressed: _recalculate,
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: const Text('Recalculate',  style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  if (runStatus == 'DRAFT')
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _em,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                      ),
                      onPressed: _submitForReview,
                      icon: const Icon(Icons.send_rounded, size: 16),
                      label: const Text('Submit for approval', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                ],
                if (isEditable && _canDelete)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _red,
                      side: const BorderSide(color: _line),
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    ),
                    onPressed: _deleteRun,
                    icon: const Icon(Icons.delete_outline_rounded, size: 17),
                    label: const Text('Delete draft', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (ctx, c) {
            final compact = c.maxWidth < 820;
            final searchField = _labeledInput(
              'Search',
              TextField(
                decoration: _pillFieldDeco(hint: 'Search name or code'),
                onChanged: (v) => setState(() => _search = v),
              ),
              width: compact ? null : 280,
            );
            final deptDd = _labeledInput(
              'Department',
              PayrollSearchDropdown<String?>(
                title: 'Filter by department',
                searchHint: 'Search department...',
                value: _deptFilter,
                options: [
                  const PayrollDropdownOption<String?>(value: null, label: 'All'),
                  ...depts.map((d) => PayrollDropdownOption<String?>(value: d, label: d)),
                ],
                onChanged: (v) => setState(() => _deptFilter = v),
              ),
              width: compact ? null : 180,
            );
            final tplDd = _labeledInput(
              'Template',
              PayrollSearchDropdown<String?>(
                title: 'Filter by template',
                searchHint: 'Search template...',
                value: _tplFilter,
                options: [
                  const PayrollDropdownOption<String?>(value: null, label: 'All'),
                  ...tpls.map((t) => PayrollDropdownOption<String?>(value: t, label: t)),
                ],
                onChanged: (v) => setState(() => _tplFilter = v),
              ),
              width: compact ? null : 195,
            );
            final stDd = _labeledInput(
              'Status',
              PayrollSearchDropdown<String?>(
                title: 'Filter by status',
                searchHint: 'Search status...',
                value: _statusFilter,
                options: const [
                  PayrollDropdownOption<String?>(value: null, label: 'All'),
                  PayrollDropdownOption<String?>(value: 'Calculated', label: 'Calculated'),
                  PayrollDropdownOption<String?>(value: 'Pending', label: 'Pending'),
                ],
                onChanged: (v) => setState(() => _statusFilter = v),
              ),
              width: compact ? null : 160,
            );
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                searchField,
                deptDd,
                tplDd,
                stDd,
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        if (_runs.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
            decoration: _cardDecoration(),
            child: const Center(
              child: Text(
                'No payroll runs yet. Click "New payroll run" to calculate monthly salaries.',
                style: TextStyle(color: _muted),
              ),
            ),
          )
        else if (filtered.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
            decoration: _cardDecoration(),
            child: const Center(
              child: Text('No employees match these filters.', style: TextStyle(color: _muted)),
            ),
          )
        else
          LayoutBuilder(
            builder: (ctx, c) => c.maxWidth < 820
                ? _buildMobileEmployeeCards(filtered, isEditable)
                : _buildDesktopTable(filtered, isEditable),
          ),
      ],
    );
  }

  Widget _buildDesktopTable(List<dynamic> filtered, bool isEditable) {
    final totalGross = filtered.fold<double>(0, (s, e) => s + payrollNum(e['gross_earnings']));
    final totalDed = filtered.fold<double>(0, (s, e) => s + payrollNum(e['total_deductions']));
    final totalNet = filtered.fold<double>(0, (s, e) => s + payrollNum(e['net_payable']));

    return Container(
      decoration: _cardDecoration(),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (ctx, box) {
          final tableWidth = box.maxWidth > 960 ? box.maxWidth : 960.0;
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: tableWidth,
              child: Table(
                columnWidths: const {
                  0: FlexColumnWidth(2.4),
                  1: FlexColumnWidth(1.4),
                  2: FlexColumnWidth(1.8),
                  3: FlexColumnWidth(1.1),
                  4: FlexColumnWidth(1.1),
                  5: FlexColumnWidth(1.1),
                  6: FlexColumnWidth(1.1),
                  7: FixedColumnWidth(96),
                },
            children: [
              TableRow(
                decoration: const BoxDecoration(color: _soft),
                children: [
                  _th('Employee'),
                  _th('Template'),
                  _th('Attendance'),
                  _th('Monthly gross', right: true),
                  _th('Earnings', right: true),
                  _th('Deductions', right: true),
                  _th('Net payable', right: true),
                  _th(''),
                ],
              ),
              for (final e in filtered)
                TableRow(
                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: _line))),
                  children: [
                    _td(_employeeCell(e)),
                    _td(Text('${e['template_name'] ?? 'Not assigned'}', style: const TextStyle(color: _ink))),
                    _td(_attendanceCell(e)),
                    _td(Text(_formatInr(payrollNum(e['monthly_gross'])), textAlign: TextAlign.right)),
                    _td(Text(_formatInr(payrollNum(e['gross_earnings'])), textAlign: TextAlign.right)),
                    _td(Text(_formatInr(payrollNum(e['total_deductions'])), textAlign: TextAlign.right, style: const TextStyle(color: _red))),
                    _td(
                      Text(
                        _formatInr(payrollNum(e['net_payable'])),
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF15803D)),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => showPayrollBreakupDialog(
                              context,
                              e,
                              periodLabel: _periodSubtitle(_activeRun).replaceFirst('Payroll for ', ''),
                            ),
                            child: const Padding(
                              padding: EdgeInsets.all(6),
                              child: Icon(Icons.visibility_outlined, size: 18, color: _muted),
                            ),
                          ),
                          if (isEditable && _canEdit) ...[
                            const SizedBox(width: 4),
                            InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () => _showAdjustDialog(e),
                              child: const Padding(
                                padding: EdgeInsets.all(6),
                                child: Icon(Icons.edit_outlined, size: 18, color: _muted),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              TableRow(
                decoration: const BoxDecoration(
                  color: _soft,
                  border: Border(top: BorderSide(color: _line)),
                ),
                children: [
                  _td(Text('Total for ${filtered.length} employees', style: const TextStyle(fontWeight: FontWeight.w800))),
                  _td(const SizedBox()),
                  _td(const SizedBox()),
                  _td(const SizedBox()),
                  _td(Text(_formatInr(totalGross), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w800))),
                  _td(Text(_formatInr(totalDed), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w800, color: _red))),
                  _td(Text(_formatInr(totalNet), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF15803D)))),
                  _td(const SizedBox()),
                ],
              ),
            ],
          ),
        ),
      );
    },
  ),
);
  }

  Widget _th(String label, {bool right = false}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Text(
          label,
          textAlign: right ? TextAlign.right : TextAlign.left,
          style: const TextStyle(fontSize: 12, color: _muted, fontWeight: FontWeight.w700),
        ),
      );

  Widget _td(Widget child) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: child,
      );

  Widget _employeeCell(dynamic e) {
    final name = '${e['full_name'] ?? 'Employee'}';
    final initial = name.isNotEmpty ? name[0].toUpperCase() : 'E';
    final dept = (e['department_name']?.toString().trim().isNotEmpty == true)
        ? e['department_name'].toString()
        : 'No department';
    return Row(
      children: [
        CircleAvatar(
          radius: 19,
          backgroundColor: _emTint,
          child: Text(initial, style: const TextStyle(color: Color(0xFF15803D), fontWeight: FontWeight.w800)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: const TextStyle(fontWeight: FontWeight.w700, color: _ink)),
              Text('Code ${e['emp_code']} · $dept', style: const TextStyle(color: _muted, fontSize: 12)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _attendanceCell(dynamic e) {
    final present = payrollNum(e['present_days']);
    final working = payrollNum(e['working_days']);
    final pct = working > 0 ? (present / working).clamp(0.0, 1.0) : 0.0;
    final paidL = payrollNum(e['paid_leave_days']);
    final unpaidL = payrollNum(e['unpaid_leave_days']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RichText(
          text: TextSpan(
            style: const TextStyle(fontSize: 13, color: _ink),
            children: [
              TextSpan(text: '${e['present_days']}', style: const TextStyle(fontWeight: FontWeight.w700)),
              TextSpan(text: ' of ${e['working_days']} days', style: const TextStyle(color: _muted)),
            ],
          ),
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: LinearProgressIndicator(
            value: pct,
            minHeight: 6,
            backgroundColor: _soft,
            valueColor: const AlwaysStoppedAnimation<Color>(_em),
          ),
        ),
        if (paidL > 0 || unpaidL > 0) ...[
          const SizedBox(height: 5),
          Wrap(
            spacing: 4,
            children: [
              if (paidL > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: _lime, borderRadius: BorderRadius.circular(999)),
                  child: Text('${e['paid_leave_days']} paid leave', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _ink)),
                ),
              if (unpaidL > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: _redTint, borderRadius: BorderRadius.circular(999)),
                  child: Text('${e['unpaid_leave_days']} unpaid', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _red)),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildMobileEmployeeCards(List<dynamic> filtered, bool isEditable) {
    return Column(
      children: filtered.map((e) {
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _employeeCell(e),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Template', style: TextStyle(fontSize: 11.5, color: _muted, fontWeight: FontWeight.w600)),
                        Text('${e['template_name'] ?? 'Not assigned'}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  Expanded(child: _attendanceCell(e)),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: _miniVal('Gross', _formatInr(payrollNum(e['monthly_gross'])))),
                  Expanded(child: _miniVal('Earnings', _formatInr(payrollNum(e['gross_earnings'])))),
                  Expanded(child: _miniVal('Deductions', _formatInr(payrollNum(e['total_deductions'])), color: _red)),
                  Expanded(child: _miniVal('Net payable', _formatInr(payrollNum(e['net_payable'])), color: const Color(0xFF15803D), bold: true)),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  IconButton(
                    icon: const Icon(Icons.visibility_outlined, size: 19, color: _muted),
                    onPressed: () => showPayrollBreakupDialog(
                      context,
                      e,
                      periodLabel: _periodSubtitle(_activeRun).replaceFirst('Payroll for ', ''),
                    ),
                  ),
                  if (isEditable && _canEdit)
                    IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 19, color: _muted),
                      onPressed: () => _showAdjustDialog(e),
                    ),
                ],
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _miniVal(String label, String value, {Color color = _ink, bool bold = false}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: _muted, fontWeight: FontWeight.w600)),
          Text(value, style: TextStyle(fontSize: 13, color: color, fontWeight: bold ? FontWeight.w800 : FontWeight.w700)),
        ],
      );

  Widget _buildReportsTab() {
    final sortedDepts = List<dynamic>.from(_deptSummary)
      ..sort((a, b) => payrollNum(b['net_payable']).compareTo(payrollNum(a['net_payable'])));
    final totalNet = sortedDepts.fold<double>(0, (s, d) => s + payrollNum(d['net_payable']));
    final totalStaff = sortedDepts.fold<int>(0, (s, d) => s + (int.tryParse('${d['employees'] ?? 0}') ?? 0));
    final periodText = _periodSubtitle(_activeRun).replaceFirst('Payroll for ', '');

    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 32),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Department-wise summary',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.4, color: _ink),
                ),
                const SizedBox(height: 2),
                Text(
                  '$periodText · ${sortedDepts.length} departments, $totalStaff staff',
                  style: const TextStyle(color: _muted, fontSize: 13.5, fontWeight: FontWeight.w500),
                ),
              ],
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: _ink,
                side: const BorderSide(color: _line),
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              ),
              icon: const Icon(Icons.download_rounded, size: 17),
              label: const Text('Export CSV', style: TextStyle(fontWeight: FontWeight.w700)),
              onPressed: () {
                final csv = StringBuffer('Run,Month,Year,EmpCode,Name,Dept,Template,Gross,Deductions,Net,Status\n');
                for (final r in _reportRows) {
                  csv.writeln(
                    '${r['run_code']},${r['pay_month']},${r['pay_year']},${r['emp_code']},"${r['full_name']}","${r['department_name']}","${r['template_name'] ?? '-'}",${r['gross_earnings']},${r['total_deductions']},${r['net_payable']},${r['payment_status']}',
                  );
                }
                downloadBytesOnWeb(Uint8List.fromList(utf8.encode(csv.toString())), 'text/csv', 'payroll_report.csv');
              },
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (sortedDepts.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
            decoration: _cardDecoration(),
            child: const Center(
              child: Text('No payroll data yet.', style: TextStyle(color: _muted)),
            ),
          )
        else
          Container(
            decoration: _cardDecoration(),
            child: Column(
              children: [
                for (int i = 0; i < sortedDepts.length; i++) ...[
                  if (i > 0) const Divider(height: 1, color: _line),
                  _buildDeptSummaryRow(sortedDepts[i], totalNet),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildDeptSummaryRow(dynamic d, double totalNet) {
    final deptName = (d['department_name']?.toString().trim().isNotEmpty == true)
        ? d['department_name'].toString()
        : 'No department';
    final staffCount = int.tryParse('${d['employees'] ?? 0}') ?? 0;
    final net = payrollNum(d['net_payable']);
    final pct = totalNet > 0 ? ((net / totalNet) * 100).round() : 0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                deptName,
                style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: _ink),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: _soft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$staffCount staff',
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _muted),
                ),
              ),
              const Spacer(),
              Text(
                '$pct% of net',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _muted),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Gross', style: TextStyle(fontSize: 12, color: _muted, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                      _formatInr(payrollNum(d['gross'])),
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: _ink),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Deductions', style: TextStyle(fontSize: 12, color: _muted, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                      _formatInr(payrollNum(d['deductions'])),
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: _red),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Net payable', style: TextStyle(fontSize: 12, color: _muted, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                      _formatInr(net),
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: Color(0xFF15803D)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsTab() {
    const modes = [
      (
        key: 'CALENDAR_DAYS',
        title: 'Calendar days (28/30/31)',
        desc: 'Uses the real number of days in the month.',
        divisor: 31,
      ),
      (
        key: 'FIXED_30',
        title: 'Fixed 30 days',
        desc: 'Every month counts as 30 days.',
        divisor: 30,
      ),
      (
        key: 'WORKING_DAYS',
        title: 'Working days only',
        desc: 'Weekly offs are not counted. Example uses 26 days.',
        divisor: 26,
      ),
    ];

    final activeMode = modes.firstWhere(
      (m) => m.key == _selectedDaysMode,
      orElse: () => modes.first,
    );
    final samplePerDay = (35000 / activeMode.divisor).round();
    final canSave = _canEdit && _selectedDaysMode != _savedDaysMode;

    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 32),
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(
            color: _emTint,
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Text.rich(
            TextSpan(
              style: TextStyle(fontSize: 13.5, color: Color(0xFF0B5A32), fontWeight: FontWeight.w500),
              children: [
                TextSpan(text: 'Earnings and deductions (PF, ESI, PT, TDS) are managed in '),
                TextSpan(text: 'Salary components', style: TextStyle(fontWeight: FontWeight.w800)),
                TextSpan(text: '. Overtime and late mark rules are synced from '),
                TextSpan(text: 'HR, Attendance setting and rules', style: TextStyle(fontWeight: FontWeight.w800)),
                TextSpan(text: '.'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(24),
          decoration: _cardDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Days in month calculation mode',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: _ink),
              ),
              const SizedBox(height: 2),
              const Text(
                'Decides how the per-day salary is worked out.',
                style: TextStyle(color: _muted, fontSize: 13.5),
              ),
              const SizedBox(height: 18),
              LayoutBuilder(
                builder: (ctx, c) {
                  final wide = c.maxWidth >= 760;
                  final cards = modes.map((m) {
                    final selected = m.key == _selectedDaysMode;
                    return InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: _canEdit ? () => setState(() => _selectedDaysMode = m.key) : null,
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: selected ? _emTint : Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: selected ? _em : _line,
                            width: 2,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(m.title, style: const TextStyle(fontWeight: FontWeight.w800, color: _ink, fontSize: 14.5)),
                            const SizedBox(height: 4),
                            Text(m.desc, style: const TextStyle(color: _muted, fontSize: 13)),
                          ],
                        ),
                      ),
                    );
                  }).toList();

                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (int i = 0; i < cards.length; i++) ...[
                          if (i > 0) const SizedBox(width: 12),
                          Expanded(child: cards[i]),
                        ],
                      ],
                    );
                  }
                  return Column(
                    children: [
                      for (int i = 0; i < cards.length; i++) ...[
                        if (i > 0) const SizedBox(height: 10),
                        SizedBox(width: double.infinity, child: cards[i]),
                      ],
                    ],
                  );
                },
              ),
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                decoration: BoxDecoration(
                  color: _soft,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Text(
                        'Per-day rate for a ₹35,000 salary',
                        style: TextStyle(color: _ink, fontWeight: FontWeight.w500),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(_formatInr(samplePerDay), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: _ink)),
                  ],
                ),
              ),
              if (_canEdit) ...[
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _em,
                      disabledBackgroundColor: _em.withValues(alpha: 0.45),
                      foregroundColor: Colors.white,
                      disabledForegroundColor: Colors.white,
                      elevation: 0,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    onPressed: canSave
                        ? () async {
                            final res = await ApiClient.put(
                              Uri.parse('${ApiClient.apiHost}/api/payroll/processing/settings'),
                              body: jsonEncode({
                                'payroll': {
                                  ..._payrollSettings,
                                  'days_in_month_mode': _selectedDaysMode,
                                },
                                'statutory': _statutorySettings,
                              }),
                            );
                            final body = jsonDecode(res.body);
                            if (mounted) {
                              showPayrollSnack(
                                context,
                                body['message'] ?? 'Calculation mode saved',
                                isError: res.statusCode != 200,
                              );
                            }
                            await _loadAll();
                          }
                        : null,
                    child: const Text(
                      'Save payroll calculation mode',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
