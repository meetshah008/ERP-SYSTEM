import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/network/api_client.dart';
import 'payroll_shared.dart';

class SalaryPaymentsScreen extends StatefulWidget {
  const SalaryPaymentsScreen({super.key});

  @override
  State<SalaryPaymentsScreen> createState() => _SalaryPaymentsScreenState();
}

class _SalaryPaymentsScreenState extends State<SalaryPaymentsScreen>
    with SingleTickerProviderStateMixin {
  static const _ink = Color(0xFF101714);
  static const _muted = Color(0xFF6F7A73);
  static const _line = Color(0xFFCBD5E1);
  static const _soft = Color(0xFFF1F5F9);
  static const _em = Color(0xFF16A34A);
  static const _emTint = Color(0xFFDFF3EA);
  static const _greenText = Color(0xFF15803D);
  static const _amber = Color(0xFFB87100);
  static const _amberTint = Color(0xFFFDF0D6);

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
  List<dynamic> _banks = [];
  List<dynamic> _paymentHistory = [];
  String _search = '';
  String? _statusFilter;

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
    _tabs = TabController(length: 2, vsync: this);
    _initAndLoad();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _initAndLoad() async {
    final perms = await loadPayrollPermissions([
      'salary_payment_view',
      'salary_payment_create',
      'salary_payment_edit',
      'salary_payment_delete',
    ]);
    if (!mounted) return;
    _canView = perms['salary_payment_view'] ?? false;
    _canCreate = perms['salary_payment_create'] ?? false;
    _canEdit = perms['salary_payment_edit'] ?? false;
    _canDelete = perms['salary_payment_delete'] ?? false;

    if (!_canView) {
      setState(() {
        _loading = false;
        _error = 'Access denied: You do not have permission to view Salary Payments.';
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
      ]);
      final runsBody = jsonDecode(res[0].body);
      final setBody = jsonDecode(res[1].body);
      final runs = (runsBody['data'] as List?) ?? [];

      int? targetRunId = _selectedRunId;
      if (targetRunId == null || !runs.any((r) => r['run_id'] == targetRunId)) {
        final approved = runs.firstWhere(
          (r) => r['status'] == 'APPROVED' || r['status'] == 'PAID',
          orElse: () => runs.isNotEmpty ? runs.first : null,
        );
        targetRunId = approved != null ? approved['run_id'] as int : null;
      }

      Map<String, dynamic>? activeRun;
      List<dynamic> runEmps = [];
      List<dynamic> history = [];
      if (targetRunId != null) {
        final detailAndPay = await Future.wait([
          ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/payroll/processing/runs/$targetRunId')),
          ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/payroll/processing/payments?run_id=$targetRunId')),
        ]);
        final detBody = jsonDecode(detailAndPay[0].body);
        if (detailAndPay[0].statusCode == 200 && detBody['success'] == true) {
          activeRun = Map<String, dynamic>.from(detBody['data']['run']);
          runEmps = (detBody['data']['employees'] as List?) ?? [];
        }
        final payBody = jsonDecode(detailAndPay[1].body);
        if (detailAndPay[1].statusCode == 200 && payBody['success'] == true) {
          history = (payBody['data'] as List?) ?? [];
        }
      }

      if (!mounted) return;
      setState(() {
        _runs = runs;
        _selectedRunId = targetRunId;
        _activeRun = activeRun;
        _runEmployees = runEmps;
        _banks = (setBody['data']?['banks'] as List?) ?? [];
        _paymentHistory = history;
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

  Future<void> _showPayDialog(dynamic emp) async {
    if (!_canCreate) return;
    final parsedBanks = _banks
        .map((b) => Map<String, dynamic>.from(b as Map))
        .where((b) => int.tryParse('${b['bank_account_id'] ?? b['account_id']}') != null)
        .toList();
    int? bankId = parsedBanks.isNotEmpty
        ? int.tryParse('${parsedBanks.first['bank_account_id'] ?? parsedBanks.first['account_id']}')
        : null;
    String mode = 'Bank Transfer';
    final refCtrl = TextEditingController();
    final dateCtrl = TextEditingController(text: DateTime.now().toIso8601String().split('T')[0]);
    bool saving = false;
    String? dialogError;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(
            'Record payment — ${emp['full_name']}',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: _ink),
          ),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: _soft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Net payable', style: TextStyle(color: _muted, fontWeight: FontWeight.w600)),
                        Text(
                          formatPayrollInr(payrollNum(emp['net_payable'])),
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: _greenText),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (parsedBanks.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFDEBE8),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        'No Bank / Cash account found. Add a Cash & Bank account in Finance first.',
                        style: TextStyle(color: Color(0xFFE5483B), fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  DropdownButtonFormField<int>(
                    initialValue: bankId,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'Bank / Cash Account',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    items: parsedBanks
                        .map<DropdownMenuItem<int>>(
                          (b) => DropdownMenuItem(
                            value: int.parse('${b['bank_account_id'] ?? b['account_id']}'),
                            child: Text('${b['account_name'] ?? 'Account'}', overflow: TextOverflow.ellipsis),
                          ),
                        )
                        .toList(),
                    onChanged: saving ? null : (v) => setS(() => bankId = v),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: mode,
                    decoration: InputDecoration(
                      labelText: 'Payment Mode',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    items: ['Bank Transfer', 'NEFT/RTGS', 'IMPS', 'UPI', 'Cash', 'Cheque']
                        .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                        .toList(),
                    onChanged: saving ? null : (v) => setS(() => mode = v ?? mode),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: dateCtrl,
                    enabled: !saving,
                    decoration: InputDecoration(
                      labelText: 'Payment Date (YYYY-MM-DD)',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: refCtrl,
                    enabled: !saving,
                    decoration: InputDecoration(
                      labelText: 'UTR / Reference No.',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  if (dialogError != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFDEBE8),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        dialogError!,
                        style: const TextStyle(color: Color(0xFFE5483B), fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: _muted, fontWeight: FontWeight.w700)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _em,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              ),
              onPressed: (saving || bankId == null)
                  ? null
                  : () async {
                      setS(() {
                        saving = true;
                        dialogError = null;
                      });
                      try {
                        final res = await ApiClient.post(
                          Uri.parse('${ApiClient.apiHost}/api/payroll/processing/payments'),
                          body: jsonEncode({
                            'run_id': _selectedRunId,
                            'run_emp_id': emp['run_emp_id'],
                            'bank_account_id': bankId,
                            'payment_date': dateCtrl.text.trim(),
                            'payment_mode': mode,
                            'reference_no': refCtrl.text.trim(),
                            'payment_status': 'PAID',
                          }),
                        );
                        final body = jsonDecode(res.body);
                        if (res.statusCode == 200 && body['success'] == true) {
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) showPayrollSnack(context, body['message'] ?? 'Payment recorded!');
                          await _loadAll();
                        } else {
                          setS(() {
                            saving = false;
                            dialogError = body['message']?.toString() ?? 'Payment failed (${res.statusCode})';
                          });
                        }
                      } catch (e) {
                        setS(() {
                          saving = false;
                          dialogError = e.toString().replaceFirst('Exception: ', '');
                        });
                      }
                    },
              child: Text(saving ? 'Saving...' : 'Confirm payment', style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showPayAllDialog(List<dynamic> pendingEmployees) async {
    if (!_canCreate || pendingEmployees.isEmpty) return;
    final parsedBanks = _banks
        .map((b) => Map<String, dynamic>.from(b as Map))
        .where((b) => int.tryParse('${b['bank_account_id'] ?? b['account_id']}') != null)
        .toList();
    int? bankId = parsedBanks.isNotEmpty
        ? int.tryParse('${parsedBanks.first['bank_account_id'] ?? parsedBanks.first['account_id']}')
        : null;
    String mode = 'Bank Transfer';
    final refCtrl = TextEditingController();
    final dateCtrl = TextEditingController(text: DateTime.now().toIso8601String().split('T')[0]);
    bool saving = false;
    int doneCount = 0;
    String? dialogError;
    final totalAmt = pendingEmployees.fold<double>(0.0, (sum, e) => sum + payrollNum(e['net_payable']));

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(
            'Pay all pending (${pendingEmployees.length} staff)',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: _ink),
          ),
          content: SizedBox(
            width: 410,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: _soft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('${pendingEmployees.length} pending employees', style: const TextStyle(color: _muted, fontWeight: FontWeight.w600)),
                        Text(
                          formatPayrollInr(totalAmt),
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: _greenText),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (parsedBanks.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFDEBE8),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        'No Bank / Cash account found. Add a Cash & Bank account in Finance first.',
                        style: TextStyle(color: Color(0xFFE5483B), fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  DropdownButtonFormField<int>(
                    initialValue: bankId,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'Bank / Cash Account',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    items: parsedBanks
                        .map<DropdownMenuItem<int>>(
                          (b) => DropdownMenuItem(
                            value: int.parse('${b['bank_account_id'] ?? b['account_id']}'),
                            child: Text('${b['account_name'] ?? 'Account'}', overflow: TextOverflow.ellipsis),
                          ),
                        )
                        .toList(),
                    onChanged: saving ? null : (v) => setS(() => bankId = v),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: mode,
                    decoration: InputDecoration(
                      labelText: 'Payment Mode',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    items: ['Bank Transfer', 'NEFT/RTGS', 'IMPS', 'UPI', 'Cash', 'Cheque']
                        .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                        .toList(),
                    onChanged: saving ? null : (v) => setS(() => mode = v ?? mode),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: dateCtrl,
                    enabled: !saving,
                    decoration: InputDecoration(
                      labelText: 'Payment Date (YYYY-MM-DD)',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: refCtrl,
                    enabled: !saving,
                    decoration: InputDecoration(
                      labelText: 'Batch UTR / Reference No. (Optional)',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  if (saving) ...[
                    const SizedBox(height: 14),
                    LinearProgressIndicator(
                      value: pendingEmployees.isEmpty ? 0 : doneCount / pendingEmployees.length,
                      color: _em,
                      backgroundColor: _soft,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Processing $doneCount / ${pendingEmployees.length}...',
                      style: const TextStyle(fontSize: 12, color: _muted, fontWeight: FontWeight.w600),
                    ),
                  ],
                  if (dialogError != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFDEBE8),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        dialogError!,
                        style: const TextStyle(color: Color(0xFFE5483B), fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: _muted, fontWeight: FontWeight.w700)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _em,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              ),
              onPressed: (saving || bankId == null)
                  ? null
                  : () async {
                      setS(() {
                        saving = true;
                        doneCount = 0;
                        dialogError = null;
                      });
                      try {
                        for (final emp in pendingEmployees) {
                          final res = await ApiClient.post(
                            Uri.parse('${ApiClient.apiHost}/api/payroll/processing/payments'),
                            body: jsonEncode({
                              'run_id': _selectedRunId,
                              'run_emp_id': emp['run_emp_id'],
                              'bank_account_id': bankId,
                              'payment_date': dateCtrl.text.trim(),
                              'payment_mode': mode,
                              'reference_no': refCtrl.text.trim(),
                              'payment_status': 'PAID',
                            }),
                          );
                          final body = jsonDecode(res.body);
                          if (res.statusCode != 200 || body['success'] != true) {
                            throw Exception('${emp['full_name']}: ${body['message'] ?? 'Payment failed (${res.statusCode})'}');
                          }
                          setS(() => doneCount++);
                        }
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          showPayrollSnack(context, 'Paid all ${pendingEmployees.length} employees!');
                        }
                        await _loadAll();
                      } catch (e) {
                        setS(() {
                          saving = false;
                          dialogError = e.toString().replaceFirst('Exception: ', '');
                        });
                        await _loadAll();
                      }
                    },
              child: Text(saving ? 'Paying...' : 'Pay all', style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _updateStatus(dynamic emp, String nextStatus) async {
    if (!_canEdit) return;
    final res = await ApiClient.put(
      Uri.parse('${ApiClient.apiHost}/api/payroll/processing/payments/${emp['run_emp_id']}'),
      body: jsonEncode({'payment_status': nextStatus}),
    );
    final body = jsonDecode(res.body);
    if (!mounted) return;
    showPayrollSnack(context, body['message'] ?? 'Status updated!', isError: res.statusCode != 200);
    await _loadAll();
  }

  Future<void> _deletePaymentLog(dynamic payment) async {
    if (!_canDelete) return;
    final res = await ApiClient.delete(
      Uri.parse('${ApiClient.apiHost}/api/payroll/processing/payments/${payment['payment_id']}'),
    );
    final body = jsonDecode(res.body);
    if (!mounted) return;
    showPayrollSnack(context, body['message'] ?? 'Payment record deleted.', isError: res.statusCode != 200);
    await _loadAll();
  }

  @override
  Widget build(BuildContext context) {
    final run = _activeRun;
    final runStatus = '${run?['status'] ?? 'NO RUN'}';
    final isApproved = ['APPROVED', 'PAID'].contains(runStatus);
    final isWide = MediaQuery.sizeOf(context).width >= 820;

    final filtered = _runEmployees.where((e) {
      if (_statusFilter != null && '${e['payment_status']}' != _statusFilter) return false;
      if (_search.trim().isEmpty) return true;
      final q = _search.toLowerCase();
      return '${e['full_name']} ${e['emp_code']}'.toLowerCase().contains(q);
    }).toList();

    final paidCount = _runEmployees.where((e) => e['payment_status'] == 'PAID').length;
    final unpaidCount = _runEmployees.length - paidCount;
    final pendingPayable = _runEmployees.where((e) => '${e['payment_status'] ?? 'PENDING'}' == 'PENDING').toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator(color: _em))
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!, style: const TextStyle(color: Color(0xFFE5483B), fontWeight: FontWeight.w600)),
                    ),
                  )
                : Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 1. HEADER
                          Padding(
                            padding: EdgeInsets.fromLTRB(isWide ? 28 : 16, isWide ? 24 : 14, isWide ? 28 : 16, 10),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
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
                                              'Salary payments',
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
                                IconButton(
                                  tooltip: 'Refresh',
                                  onPressed: _loadAll,
                                  style: IconButton.styleFrom(backgroundColor: _soft, foregroundColor: _ink),
                                  icon: const Icon(Icons.refresh_rounded, size: 19),
                                ),
                                if (_canCreate && isApproved && pendingPayable.isNotEmpty) ...[
                                  const SizedBox(width: 8),
                                  ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _em,
                                      foregroundColor: Colors.white,
                                      elevation: 0,
                                      shape: const StadiumBorder(),
                                      padding: EdgeInsets.symmetric(
                                        horizontal: isWide ? 18 : 12,
                                        vertical: isWide ? 12 : 9,
                                      ),
                                    ),
                                    onPressed: () => _showPayAllDialog(pendingPayable),
                                    icon: const Icon(Icons.done_all_rounded, size: 17),
                                    label: Text(
                                      isWide ? 'Pay all (${pendingPayable.length})' : 'Pay all',
                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),

                          // 2. TAB BAR
                          Container(
                            decoration: const BoxDecoration(
                              border: Border(bottom: BorderSide(color: _line)),
                            ),
                            padding: EdgeInsets.symmetric(horizontal: isWide ? 28 : 16),
                            child: TabBar(
                              controller: _tabs,
                              isScrollable: true,
                              tabAlignment: TabAlignment.start,
                              labelColor: _ink,
                              unselectedLabelColor: _muted,
                              indicatorColor: _em,
                              indicatorWeight: 3,
                              dividerColor: Colors.transparent,
                              labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                              tabs: [
                                Tab(text: 'Disbursement queue (${_runEmployees.length})'),
                                Tab(text: 'Payment history (${_paymentHistory.length})'),
                              ],
                            ),
                          ),

                          // 3. TAB BODY
                          Expanded(
                            child: TabBarView(
                              controller: _tabs,
                              children: [
                                // TAB 1: DISBURSEMENT QUEUE
                                ListView(
                                  padding: EdgeInsets.fromLTRB(isWide ? 28 : 16, 20, isWide ? 28 : 16, 40),
                                  children: [
                                    if (run != null && !isApproved)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                        margin: const EdgeInsets.only(bottom: 16),
                                        decoration: BoxDecoration(
                                          color: _amberTint.withValues(alpha: 0.7),
                                          borderRadius: BorderRadius.circular(14),
                                          border: Border.all(color: const Color(0xFFFDE68A)),
                                        ),
                                        child: const Row(
                                          children: [
                                            Icon(Icons.info_outline_rounded, size: 18, color: _amber),
                                            SizedBox(width: 10),
                                            Expanded(
                                              child: Text(
                                                'This payroll run is not approved yet. Approve it in Payroll Approval before disbursing salaries.',
                                                style: TextStyle(color: _amber, fontWeight: FontWeight.w600, fontSize: 13),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),

                                    // Summary Strip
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
                                                  Expanded(child: _payStat('Total net payable', formatPayrollInr(payrollNum(run?['total_net_pay'])), _ink)),
                                                  const VerticalDivider(width: 28, color: _line),
                                                  Expanded(child: _payStat('Paid employees', '$paidCount', _greenText)),
                                                  const VerticalDivider(width: 28, color: _line),
                                                  Expanded(child: _payStat('Pending / on hold', '$unpaidCount', _amber)),
                                                ],
                                              ),
                                            )
                                          : Wrap(
                                              spacing: 20,
                                              runSpacing: 12,
                                              children: [
                                                _payStat('Total net', formatPayrollInr(payrollNum(run?['total_net_pay'])), _ink),
                                                _payStat('Paid', '$paidCount', _greenText),
                                                _payStat('Pending / hold', '$unpaidCount', _amber),
                                              ],
                                            ),
                                    ),

                                    const SizedBox(height: 18),

                                    // Filter Toolbar
                                    Wrap(
                                      spacing: 12,
                                      runSpacing: 10,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        if (_runs.isNotEmpty)
                                          SizedBox(
                                            width: isWide ? 310 : double.infinity,
                                            height: 44,
                                            child: DropdownButtonFormField<int>(
                                              key: ValueKey('pay_run_$_selectedRunId'),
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
                                          width: isWide ? 260 : double.infinity,
                                          height: 44,
                                          child: TextField(
                                            style: const TextStyle(fontSize: 13.5, color: _ink),
                                            decoration: InputDecoration(
                                              hintText: 'Search employee...',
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
                                        SizedBox(
                                          width: isWide ? 180 : double.infinity,
                                          height: 44,
                                          child: DropdownButtonFormField<String?>(
                                            initialValue: _statusFilter,
                                            isExpanded: true,
                                            decoration: InputDecoration(
                                              filled: true,
                                              fillColor: Colors.white,
                                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: _line)),
                                              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: _line)),
                                            ),
                                            items: const [
                                              DropdownMenuItem(value: null, child: Text('All statuses', style: TextStyle(fontSize: 13.5))),
                                              DropdownMenuItem(value: 'PENDING', child: Text('Pending', style: TextStyle(fontSize: 13.5))),
                                              DropdownMenuItem(value: 'ON_HOLD', child: Text('On hold', style: TextStyle(fontSize: 13.5))),
                                              DropdownMenuItem(value: 'PAID', child: Text('Paid', style: TextStyle(fontSize: 13.5))),
                                            ],
                                            onChanged: (v) => setState(() => _statusFilter = v),
                                          ),
                                        ),
                                      ],
                                    ),

                                    const SizedBox(height: 16),

                                    if (filtered.isEmpty)
                                      const Padding(
                                        padding: EdgeInsets.symmetric(vertical: 48),
                                        child: Center(
                                          child: Text('No employees in this queue.', style: TextStyle(color: _muted, fontSize: 14)),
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
                                                  Expanded(flex: 2, child: Text('Bank account', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                                  Expanded(flex: 2, child: Text('Net payable', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                                  Expanded(flex: 2, child: Text('Status', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                                  SizedBox(width: 240, child: Text('Actions', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                                ],
                                              ),
                                            ),
                                            ...filtered.map((e) {
                                              final pStatus = '${e['payment_status'] ?? 'PENDING'}';
                                              final isPaid = pStatus == 'PAID';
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
                                                      child: Text('${e['bank_name'] ?? '-'}', style: const TextStyle(fontSize: 13.5, color: _muted)),
                                                    ),
                                                    Expanded(
                                                      flex: 2,
                                                      child: Text(
                                                        formatPayrollInr(payrollNum(e['net_payable'])),
                                                        textAlign: TextAlign.right,
                                                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: _ink),
                                                      ),
                                                    ),
                                                    Expanded(
                                                      flex: 2,
                                                      child: Center(child: payrollStatusBadge(pStatus)),
                                                    ),
                                                    SizedBox(
                                                      width: 240,
                                                      child: Row(
                                                        mainAxisAlignment: MainAxisAlignment.end,
                                                        children: [
                                                          if (isApproved)
                                                            IconButton(
                                                              tooltip: 'Payslip',
                                                              style: IconButton.styleFrom(backgroundColor: _emTint),
                                                              icon: const Icon(Icons.receipt_long_outlined, size: 17, color: _greenText),
                                                              onPressed: () => openPayrollPayslipDialog(context, e),
                                                            ),
                                                          if (!isPaid && _canEdit) ...[
                                                            const SizedBox(width: 6),
                                                            OutlinedButton(
                                                              style: OutlinedButton.styleFrom(
                                                                foregroundColor: _ink,
                                                                side: const BorderSide(color: _line),
                                                                shape: const StadiumBorder(),
                                                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                                              ),
                                                              onPressed: () => _updateStatus(e, pStatus == 'ON_HOLD' ? 'PENDING' : 'ON_HOLD'),
                                                              child: Text(
                                                                pStatus == 'ON_HOLD' ? 'Unhold' : 'Hold',
                                                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                                                              ),
                                                            ),
                                                          ],
                                                          if (_canCreate) ...[
                                                            const SizedBox(width: 6),
                                                            ElevatedButton(
                                                              style: ElevatedButton.styleFrom(
                                                                backgroundColor: isPaid ? _soft : _em,
                                                                foregroundColor: isPaid ? _muted : Colors.white,
                                                                elevation: 0,
                                                                shape: const StadiumBorder(),
                                                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                                              ),
                                                              onPressed: isApproved && !isPaid ? () => _showPayDialog(e) : null,
                                                              child: Text(
                                                                isPaid ? 'Paid' : 'Pay',
                                                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                                                              ),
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
                                        final pStatus = '${e['payment_status'] ?? 'PENDING'}';
                                        final isPaid = pStatus == 'PAID';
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
                                                        Text('${e['emp_code'] ?? ''} • Bank: ${e['bank_name'] ?? '-'}', style: const TextStyle(fontSize: 12, color: _muted)),
                                                      ],
                                                    ),
                                                  ),
                                                  payrollStatusBadge(pStatus),
                                                ],
                                              ),
                                              const SizedBox(height: 10),
                                              Row(
                                                children: [
                                                  Text(
                                                    formatPayrollInr(payrollNum(e['net_payable'])),
                                                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _ink),
                                                  ),
                                                  const Spacer(),
                                                  if (isApproved)
                                                    IconButton(
                                                      tooltip: 'Payslip',
                                                      icon: const Icon(Icons.receipt_long_outlined, size: 18, color: _greenText),
                                                      onPressed: () => openPayrollPayslipDialog(context, e),
                                                    ),
                                                  if (!isPaid && _canEdit)
                                                    OutlinedButton(
                                                      style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
                                                      onPressed: () => _updateStatus(e, pStatus == 'ON_HOLD' ? 'PENDING' : 'ON_HOLD'),
                                                      child: Text(pStatus == 'ON_HOLD' ? 'Unhold' : 'Hold'),
                                                    ),
                                                  if (_canCreate) ...[
                                                    const SizedBox(width: 6),
                                                    ElevatedButton(
                                                      style: ElevatedButton.styleFrom(
                                                        backgroundColor: isPaid ? _soft : _em,
                                                        foregroundColor: isPaid ? _muted : Colors.white,
                                                        elevation: 0,
                                                        shape: const StadiumBorder(),
                                                      ),
                                                      onPressed: isApproved && !isPaid ? () => _showPayDialog(e) : null,
                                                      child: Text(isPaid ? 'Paid' : 'Pay'),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ],
                                          ),
                                        );
                                      }),
                                  ],
                                ),

                                // TAB 2: PAYMENT HISTORY
                                _paymentHistory.isEmpty
                                    ? const Center(
                                        child: Text('No payment transactions logged for this run.', style: TextStyle(color: _muted, fontSize: 14)),
                                      )
                                    : ListView(
                                        padding: EdgeInsets.fromLTRB(isWide ? 28 : 16, 20, isWide ? 28 : 16, 40),
                                        children: [
                                          if (isWide)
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
                                                        Expanded(flex: 2, child: Text('Date', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                                        Expanded(flex: 3, child: Text('Mode & bank', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                                        Expanded(flex: 2, child: Text('Reference', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                                        Expanded(flex: 2, child: Text('Amount', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                                        Expanded(flex: 2, child: Text('Status', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted))),
                                                        SizedBox(width: 48),
                                                      ],
                                                    ),
                                                  ),
                                                  ..._paymentHistory.map((p) {
                                                    final pStatus = '${p['payment_status'] ?? ''}';
                                                    final canDelRow = _canDelete && p['voucher_id'] == null && pStatus != 'PAID';
                                                    final dateStr = p['payment_date']?.toString().split('T')[0] ?? '-';
                                                    return Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                                                      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _line))),
                                                      child: Row(
                                                        children: [
                                                          Expanded(
                                                            flex: 3,
                                                            child: Column(
                                                              crossAxisAlignment: CrossAxisAlignment.start,
                                                              children: [
                                                                Text('${p['full_name'] ?? '-'}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: _ink)),
                                                                Text('${p['emp_code'] ?? ''}', style: const TextStyle(fontSize: 12, color: _muted)),
                                                              ],
                                                            ),
                                                          ),
                                                          Expanded(flex: 2, child: Text(dateStr, style: const TextStyle(fontSize: 13, color: _ink))),
                                                          Expanded(
                                                            flex: 3,
                                                            child: Text('${p['payment_mode'] ?? '-'} • ${p['bank_account_name'] ?? '-'}', style: const TextStyle(fontSize: 13, color: _muted), overflow: TextOverflow.ellipsis),
                                                          ),
                                                          Expanded(flex: 2, child: Text('${p['reference_no'] ?? '-'}', style: const TextStyle(fontSize: 13, color: _muted), overflow: TextOverflow.ellipsis)),
                                                          Expanded(
                                                            flex: 2,
                                                            child: Text(
                                                              formatPayrollInr(payrollNum(p['amount'])),
                                                              textAlign: TextAlign.right,
                                                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: _greenText),
                                                            ),
                                                          ),
                                                          Expanded(flex: 2, child: Center(child: payrollStatusBadge(pStatus))),
                                                          SizedBox(
                                                            width: 48,
                                                            child: canDelRow
                                                                ? IconButton(
                                                                    tooltip: 'Delete record',
                                                                    icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFE5483B), size: 18),
                                                                    onPressed: () => _deletePaymentLog(p),
                                                                  )
                                                                : const SizedBox(),
                                                          ),
                                                        ],
                                                      ),
                                                    );
                                                  }),
                                                ],
                                              ),
                                            )
                                          else
                                            ..._paymentHistory.map((p) {
                                              final pStatus = '${p['payment_status'] ?? ''}';
                                              final canDelRow = _canDelete && p['voucher_id'] == null && pStatus != 'PAID';
                                              return Container(
                                                margin: const EdgeInsets.only(bottom: 10),
                                                padding: const EdgeInsets.all(14),
                                                decoration: BoxDecoration(
                                                  color: Colors.white,
                                                  borderRadius: BorderRadius.circular(16),
                                                  border: Border.all(color: _line),
                                                ),
                                                child: Row(
                                                  children: [
                                                    Expanded(
                                                      child: Column(
                                                        crossAxisAlignment: CrossAxisAlignment.start,
                                                        children: [
                                                          Text('${p['full_name'] ?? '-'} (${p['emp_code'] ?? ''})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, color: _ink)),
                                                          const SizedBox(height: 3),
                                                          Text(
                                                            '${p['payment_date']?.toString().split('T')[0] ?? '-'} • ${p['payment_mode'] ?? '-'} • Ref: ${p['reference_no'] ?? '-'}',
                                                            style: const TextStyle(fontSize: 12, color: _muted),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    Column(
                                                      crossAxisAlignment: CrossAxisAlignment.end,
                                                      children: [
                                                        Text(formatPayrollInr(payrollNum(p['amount'])), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: _greenText)),
                                                        const SizedBox(height: 4),
                                                        payrollStatusBadge(pStatus),
                                                      ],
                                                    ),
                                                    if (canDelRow)
                                                      IconButton(
                                                        tooltip: 'Delete record',
                                                        icon: const Icon(Icons.delete_outline, color: Color(0xFFE5483B), size: 18),
                                                        onPressed: () => _deletePaymentLog(p),
                                                      ),
                                                  ],
                                                ),
                                              );
                                            }),
                                        ],
                                      ),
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

  Widget _payStat(String label, String value, Color color) {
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
