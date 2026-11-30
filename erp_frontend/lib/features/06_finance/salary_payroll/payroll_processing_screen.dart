import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../../core/network/api_client.dart';
import '../../../core/utils/web_open_helper.dart';

class PayrollProcessingScreen extends StatefulWidget {
  const PayrollProcessingScreen({super.key});

  @override
  State<PayrollProcessingScreen> createState() => _PayrollProcessingScreenState();
}

class _PayrollProcessingScreenState extends State<PayrollProcessingScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabs;
  bool _loading = true;
  String? _error;

  List<dynamic> _runs = [];
  int? _selectedRunId;
  Map<String, dynamic>? _activeRun;
  List<dynamic> _runEmployees = [];
  List<dynamic> _banks = [];
  Map<String, dynamic> _payrollSettings = {};
  Map<String, dynamic> _statutorySettings = {};
  List<dynamic> _reportRows = [];
  List<dynamic> _deptSummary = [];

  String _search = '';
  String? _deptFilter;
  String? _catFilter;
  String? _statusFilter;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _loadAll();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  double _num(dynamic v) => double.tryParse('${v ?? 0}') ?? 0.0;

  void _msg(String text, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        backgroundColor: isError ? Colors.red.shade700 : const Color(0xFF0F766E),
      ),
    );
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

      if (!mounted) return;
      setState(() {
        _runs = runs;
        _selectedRunId = targetRunId;
        _activeRun = activeRun;
        _runEmployees = runEmps;
        _payrollSettings = Map<String, dynamic>.from(setBody['data']?['payroll'] ?? {});
        _statutorySettings = Map<String, dynamic>.from(setBody['data']?['statutory'] ?? {});
        _banks = (setBody['data']?['banks'] as List?) ?? [];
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

  Future<void> _showCreateRunDialog() async {
    final now = DateTime.now();
    int month = now.month;
    int year = now.year;
    String startDate = '$year-${month.toString().padLeft(2, '0')}-01';
    String endDate = DateTime(year, month + 1, 0).toIso8601String().substring(0, 10);
    final startCtrl = TextEditingController(text: startDate);
    final endCtrl = TextEditingController(text: endDate);
    final payCtrl = TextEditingController(text: endDate);
    final descCtrl = TextEditingController();
    bool saving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Create Monthly Payroll Run'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: month,
                          decoration: const InputDecoration(labelText: 'Payroll Month', border: OutlineInputBorder()),
                          items: List.generate(12, (i) => i + 1)
                              .map((m) => DropdownMenuItem(value: m, child: Text('Month $m')))
                              .toList(),
                          onChanged: (v) {
                            if (v == null) return;
                            setS(() {
                              month = v;
                              startCtrl.text = '$year-${month.toString().padLeft(2, '0')}-01';
                              endCtrl.text = DateTime(year, month + 1, 0).toIso8601String().substring(0, 10);
                              payCtrl.text = endCtrl.text;
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: year,
                          decoration: const InputDecoration(labelText: 'Payroll Year', border: OutlineInputBorder()),
                          items: [now.year - 1, now.year, now.year + 1]
                              .map((y) => DropdownMenuItem(value: y, child: Text('$y')))
                              .toList(),
                          onChanged: (v) {
                            if (v == null) return;
                            setS(() {
                              year = v;
                              startCtrl.text = '$year-${month.toString().padLeft(2, '0')}-01';
                              endCtrl.text = DateTime(year, month + 1, 0).toIso8601String().substring(0, 10);
                              payCtrl.text = endCtrl.text;
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: startCtrl, decoration: const InputDecoration(labelText: 'Period Start (YYYY-MM-DD)', border: OutlineInputBorder()))),
                      const SizedBox(width: 10),
                      Expanded(child: TextField(controller: endCtrl, decoration: const InputDecoration(labelText: 'Period End (YYYY-MM-DD)', border: OutlineInputBorder()))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: payCtrl, decoration: const InputDecoration(labelText: 'Payment Date (YYYY-MM-DD)', border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  TextField(controller: descCtrl, decoration: const InputDecoration(labelText: 'Payroll Description', border: OutlineInputBorder())),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: saving ? null : () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white),
              onPressed: saving
                  ? null
                  : () async {
                setS(() => saving = true);
                final res = await ApiClient.post(
                  Uri.parse('${ApiClient.apiHost}/api/payroll/processing/runs'),
                  body: jsonEncode({
                    'pay_year': year,
                    'pay_month': month,
                    'period_start': startCtrl.text.trim(),
                    'period_end': endCtrl.text.trim(),
                    'payment_date': payCtrl.text.trim(),
                    'description': descCtrl.text.trim(),
                  }),
                );
                final body = jsonDecode(res.body);
                if ((res.statusCode == 200 || res.statusCode == 201) && body['success'] == true) {
                  if (ctx.mounted) Navigator.pop(ctx);
                  _selectedRunId = body['run_id'] as int?;
                  _msg(body['message'] ?? 'Payroll run created!');
                  await _loadAll();
                } else {
                  setS(() => saving = false);
                  _msg(body['message'] ?? 'Failed to create payroll run', isError: true);
                }
              },
              child: Text(saving ? 'Calculating...' : 'Generate & Calculate'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _changeStatus(String action) async {
    if (_selectedRunId == null) return;
    final res = await ApiClient.post(
      Uri.parse('${ApiClient.apiHost}/api/payroll/processing/runs/$_selectedRunId/status'),
      body: jsonEncode({'action': action}),
    );
    final body = jsonDecode(res.body);
    _msg(body['message'] ?? 'Updated', isError: res.statusCode >= 400);
    if (res.statusCode == 200) await _loadAll();
  }

  Future<void> _recalculate() async {
    if (_selectedRunId == null) return;
    final res = await ApiClient.post(
      Uri.parse('${ApiClient.apiHost}/api/payroll/processing/runs/$_selectedRunId/recalculate'),
      body: jsonEncode({}),
    );
    final body = jsonDecode(res.body);
    _msg(body['message'] ?? 'Recalculated', isError: res.statusCode >= 400);
    if (res.statusCode == 200) await _loadAll();
  }

  Future<void> _showBreakupDialog(dynamic emp) async {
    Map<String, dynamic> snap = {};
    try {
      snap = Map<String, dynamic>.from(jsonDecode('${emp['breakup_snapshot_json'] ?? '{}'}'));
    } catch (_) {}
    final earn = Map<String, dynamic>.from(snap['earnings'] ?? {});
    final ded = Map<String, dynamic>.from(snap['deductions'] ?? {});
    final sum = Map<String, dynamic>.from(snap['summary'] ?? {});

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Salary Breakup — ${emp['full_name']} (${emp['emp_code']})'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('EARNINGS', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF0F766E))),
                _kv('Basic Salary', earn['basic']),
                _kv('HRA', earn['hra']),
                _kv('Conveyance', earn['conveyance']),
                _kv('Special Allowance', earn['special_allowance']),
                _kv('Overtime', earn['overtime_amount']),
                _kv('Bonus', earn['bonus_amount']),
                _kv('Arrears', earn['arrears_amount']),
                _kv('Manual Adjustment', earn['manual_adjustment']),
                const Divider(),
                const Text('DEDUCTIONS', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.redAccent)),
                _kv('Unpaid Leave / Attendance', ded['unpaid_leave_and_attendance']),
                _kv('PF (Employee)', ded['pf_employee']),
                _kv('ESI (Employee)', ded['esi_employee']),
                _kv('Professional Tax (PT)', ded['pt_amount']),
                _kv('TDS', ded['tds_amount']),
                _kv('Loan / Advance Recovery', ded['loan_advance_recovery']),
                const Divider(),
                _kv('Gross Earnings', sum['gross_earnings'] ?? emp['gross_earnings'], bold: true),
                _kv('Total Deductions', sum['total_deductions'] ?? emp['total_deductions'], bold: true),
                _kv('Net Payable Salary', sum['net_payable'] ?? emp['net_payable'], bold: true),
              ],
            ),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    );
  }

  Widget _kv(String label, dynamic val, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
          Text('₹${_num(val).toStringAsFixed(2)}', style: TextStyle(fontWeight: bold ? FontWeight.bold : FontWeight.w600)),
        ],
      ),
    );
  }

  Future<void> _showAdjustDialog(dynamic emp) async {
    final bonusCtrl = TextEditingController(text: '${emp['bonus_amount'] ?? 0}');
    final arrCtrl = TextEditingController(text: '${emp['arrears_amount'] ?? 0}');
    final advCtrl = TextEditingController(text: '${emp['advance_recovery'] ?? 0}');
    final manCtrl = TextEditingController(text: '${emp['manual_adjustment'] ?? 0}');
    final noteCtrl = TextEditingController(text: '${emp['adjustment_note'] ?? ''}');
    bool onHold = emp['payment_status'] == 'ON_HOLD';

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text('Adjust Payroll — ${emp['full_name']}'),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: bonusCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Approved Bonus (₹)', border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  TextField(controller: arrCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Approved Arrears (₹)', border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  TextField(controller: advCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Loan / Advance Recovery (₹)', border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  TextField(controller: manCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Manual Adjustment (+/- ₹)', border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Adjustment Note', border: OutlineInputBorder())),
                  CheckboxListTile(
                    value: onHold,
                    title: const Text('Put Employee Salary On Hold'),
                    onChanged: (v) => setS(() => onHold = v ?? false),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final res = await ApiClient.put(
                  Uri.parse('${ApiClient.apiHost}/api/payroll/processing/runs/$_selectedRunId/employees/${emp['run_emp_id']}'),
                  body: jsonEncode({
                    'bonus_amount': _num(bonusCtrl.text),
                    'arrears_amount': _num(arrCtrl.text),
                    'advance_recovery': _num(advCtrl.text),
                    'manual_adjustment': _num(manCtrl.text),
                    'adjustment_note': noteCtrl.text.trim(),
                    'on_hold': onHold,
                  }),
                );
                final body = jsonDecode(res.body);
                if (res.statusCode == 200 && body['success'] == true) {
                  if (ctx.mounted) Navigator.pop(ctx);
                  _msg(body['message'] ?? 'Updated!');
                  await _loadAll();
                } else {
                  _msg(body['message'] ?? 'Update failed', isError: true);
                }
              },
              child: const Text('Save & Recalculate'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openPayslip(dynamic emp) async {
    final res = await ApiClient.get(
      Uri.parse('${ApiClient.apiHost}/api/payroll/processing/payslip/${emp['run_emp_id']}'),
    );
    final body = jsonDecode(res.body);
    if (res.statusCode != 200 || body['success'] != true) {
      _msg(body['message'] ?? 'Payslip not ready', isError: true);
      return;
    }
    final d = body['data'];
    Map<String, dynamic> snap = {};
    try { snap = Map<String, dynamic>.from(jsonDecode('${d['breakup_snapshot_json'] ?? '{}'}')); } catch (_) {}
    final e = snap['earnings'] ?? {};
    final ded = snap['deductions'] ?? {};
    final html = '''
<!DOCTYPE html><html><head><meta charset="utf-8"><title>Payslip - ${d['full_name']}</title>
<style>body{font-family:Arial,sans-serif;padding:24px;max-width:760px;margin:auto}table{width:100%;border-collapse:collapse;margin-top:12px}th,td{border:1px solid #cbd5e1;padding:8px;text-align:left}th{background:#f1f5f9}.btn{margin-top:16px;padding:8px 16px}</style>
</head><body>
<h2>${d['company_name'] ?? 'Company'} — Salary Payslip</h2>
<p><b>Employee:</b> ${d['full_name']} (${d['emp_code']}) | <b>Period:</b> ${d['pay_month']}/${d['pay_year']} | <b>Status:</b> ${d['payment_status']}</p>
<table>
<tr><th>Earnings</th><th>Amount (₹)</th><th>Deductions</th><th>Amount (₹)</th></tr>
<tr><td>Basic</td><td>${_num(e['basic']).toStringAsFixed(2)}</td><td>Unpaid Leave / Att.</td><td>${_num(ded['unpaid_leave_and_attendance']).toStringAsFixed(2)}</td></tr>
<tr><td>HRA</td><td>${_num(e['hra']).toStringAsFixed(2)}</td><td>PF (Employee)</td><td>${_num(ded['pf_employee']).toStringAsFixed(2)}</td></tr>
<tr><td>Conveyance</td><td>${_num(e['conveyance']).toStringAsFixed(2)}</td><td>ESI (Employee)</td><td>${_num(ded['esi_employee']).toStringAsFixed(2)}</td></tr>
<tr><td>Special & Bonus</td><td>${(_num(e['special_allowance']) + _num(e['bonus_amount']) + _num(e['arrears_amount'])).toStringAsFixed(2)}</td><td>PT + TDS + Recovery</td><td>${(_num(ded['pt_amount']) + _num(ded['tds_amount']) + _num(ded['loan_advance_recovery'])).toStringAsFixed(2)}</td></tr>
<tr><th>Gross Earnings</th><th>₹${_num(d['gross_earnings']).toStringAsFixed(2)}</th><th>Total Deductions</th><th>₹${_num(d['total_deductions']).toStringAsFixed(2)}</th></tr>
</table>
<h3>Net Payable Salary: ₹${_num(d['net_payable']).toStringAsFixed(2)}</h3>
<button class="btn" onclick="window.print()">Print / Save PDF</button>
</body></html>''';
    openHtmlInNewTab(html);
  }

  Future<void> _showPayDialog(dynamic emp) async {
    int? bankId = _banks.isNotEmpty ? _banks.first['bank_account_id'] as int : null;
    String mode = 'Bank Transfer';
    String pStatus = 'PAID';
    final dateCtrl = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final refCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text('Record Salary Payment — ${emp['full_name']}'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Net Payable: ₹${_num(emp['net_payable']).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                DropdownButtonFormField<int?>(
                  initialValue: bankId,
                  decoration: const InputDecoration(labelText: 'Bank / Cash Account', border: OutlineInputBorder()),
                  items: _banks.map<DropdownMenuItem<int?>>((b) => DropdownMenuItem(value: b['bank_account_id'] as int, child: Text('${b['account_name']}'))).toList(),
                  onChanged: (v) => setS(() => bankId = v),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: mode,
                  decoration: const InputDecoration(labelText: 'Payment Mode', border: OutlineInputBorder()),
                  items: const ['Bank Transfer', 'Cash', 'Cheque', 'UPI'].map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
                  onChanged: (v) => setS(() => mode = v ?? 'Bank Transfer'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: pStatus,
                  decoration: const InputDecoration(labelText: 'Payment Status', border: OutlineInputBorder()),
                  items: const ['PAID', 'PENDING', 'FAILED', 'ON_HOLD'].map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
                  onChanged: (v) => setS(() => pStatus = v ?? 'PAID'),
                ),
                const SizedBox(height: 10),
                TextField(controller: dateCtrl, decoration: const InputDecoration(labelText: 'Payment Date (YYYY-MM-DD)', border: OutlineInputBorder())),
                const SizedBox(height: 10),
                TextField(controller: refCtrl, decoration: const InputDecoration(labelText: 'Transaction Reference', border: OutlineInputBorder())),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final res = await ApiClient.post(
                  Uri.parse('${ApiClient.apiHost}/api/payroll/processing/payments'),
                  body: jsonEncode({
                    'run_id': _selectedRunId,
                    'run_emp_id': emp['run_emp_id'],
                    'bank_account_id': bankId,
                    'payment_date': dateCtrl.text.trim(),
                    'payment_mode': mode,
                    'reference_no': refCtrl.text.trim(),
                    'payment_status': pStatus,
                  }),
                );
                final body = jsonDecode(res.body);
                if (res.statusCode == 200 && body['success'] == true) {
                  if (ctx.mounted) Navigator.pop(ctx);
                  _msg(body['message'] ?? 'Payment recorded!');
                  await _loadAll();
                } else {
                  _msg(body['message'] ?? 'Payment failed', isError: true);
                }
              },
              child: const Text('Confirm Payment'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final run = _activeRun;
    final runStatus = '${run?['status'] ?? 'NO RUN'}';
    final depts = _runEmployees.map((e) => '${e['department_name'] ?? '-'}').toSet().toList();
    final cats = _runEmployees.map((e) => '${e['category_name'] ?? '-'}').toSet().toList();
    final filtered = _runEmployees.where((e) {
      if (_deptFilter != null && '${e['department_name']}' != _deptFilter) return false;
      if (_catFilter != null && '${e['category_name']}' != _catFilter) return false;
      if (_statusFilter != null && '${e['payment_status']}' != _statusFilter) return false;
      if (_search.trim().isNotEmpty) {
        final q = _search.toLowerCase();
        return '${e['full_name']} ${e['emp_code']}'.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0.5,
        title: const Text('Accounts — Monthly Payroll Processing', style: TextStyle(fontWeight: FontWeight.w700)),
        bottom: TabBar(
          controller: _tabs,
          labelColor: const Color(0xFF0F766E),
          tabs: const [
            Tab(text: 'Payroll Run & Dashboard'),
            Tab(text: 'Salary Payments'),
            Tab(text: 'History & Reports'),
            Tab(text: 'Rules & Settings'),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white),
              onPressed: _showCreateRunDialog,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('New Payroll Run'),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(child: Text(_error!, style: const TextStyle(color: Colors.red)))
          : TabBarView(
        controller: _tabs,
        children: [
          _buildDashboardAndTableTab(run, runStatus, depts, cats, filtered),
          _buildPaymentsTab(filtered, runStatus),
          _buildReportsTab(),
          _buildSettingsTab(),
        ],
      ),
    );
  }

  Widget _kpi(String title, String val, Color c) {
    return Container(
      width: 170,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFE2E8F0))),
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

  Widget _buildDashboardAndTableTab(dynamic run, String runStatus, List<String> depts, List<String> cats, List<dynamic> filtered) {
    final processed = _runEmployees.where((e) => _num(e['net_payable']) > 0).length;
    final pending = _runEmployees.length - processed;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_runs.isNotEmpty)
              SizedBox(
                width: 260,
                child: DropdownButtonFormField<int>(
                  key: ValueKey('run_$_selectedRunId'),
                  initialValue: _selectedRunId,
                  decoration: const InputDecoration(labelText: 'Select Payroll Period', isDense: true, border: OutlineInputBorder()),
                  items: _runs.map<DropdownMenuItem<int>>((r) => DropdownMenuItem(value: r['run_id'] as int, child: Text('${r['pay_month']}/${r['pay_year']} — ${r['run_code']}'))).toList(),
                  onChanged: (v) { if (v != null) _selectRun(v); },
                ),
              ),
            if (run != null && !['APPROVED', 'PAID'].contains(runStatus)) ...[
              OutlinedButton.icon(onPressed: _recalculate, icon: const Icon(Icons.refresh, size: 17), label: const Text('Recalculate')),
              OutlinedButton(onPressed: () => _changeStatus('SUBMIT_REVIEW'), child: const Text('Under Review')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white),
                onPressed: () => _changeStatus('APPROVE'),
                child: const Text('Approve Payroll'),
              ),
            ],
            if (run != null && runStatus == 'APPROVED')
              OutlinedButton(onPressed: () => _changeStatus('REOPEN'), child: const Text('Reopen Payroll')),
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _kpi('Payroll Period', run == null ? '-' : '${run['pay_month']}/${run['pay_year']}', const Color(0xFF0F172A)),
            _kpi('Total Employees', '${run?['total_employees'] ?? 0}', const Color(0xFF0F172A)),
            _kpi('Processed / Pending', '$processed / $pending', Colors.teal),
            _kpi('Total Gross', '₹${_num(run?['total_gross']).toStringAsFixed(0)}', Colors.indigo),
            _kpi('Total Deductions', '₹${_num(run?['total_deductions']).toStringAsFixed(0)}', Colors.redAccent),
            _kpi('Total Net Payable', '₹${_num(run?['total_net_pay']).toStringAsFixed(0)}', const Color(0xFF0F766E)),
            _kpi('Payroll Status', runStatus, Colors.deepPurple),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            SizedBox(width: 220, child: TextField(decoration: const InputDecoration(hintText: 'Search name or code...', isDense: true, border: OutlineInputBorder()), onChanged: (v) => setState(() => _search = v))),
            SizedBox(
              width: 170,
              child: DropdownButtonFormField<String?>(
                initialValue: _deptFilter,
                decoration: const InputDecoration(labelText: 'Department', isDense: true, border: OutlineInputBorder()),
                items: [const DropdownMenuItem(value: null, child: Text('All')), ...depts.map((d) => DropdownMenuItem(value: d, child: Text(d)))],
                onChanged: (v) => setState(() => _deptFilter = v),
              ),
            ),
            SizedBox(
              width: 170,
              child: DropdownButtonFormField<String?>(
                initialValue: _catFilter,
                decoration: const InputDecoration(labelText: 'Category', isDense: true, border: OutlineInputBorder()),
                items: [const DropdownMenuItem(value: null, child: Text('All')), ...cats.map((c) => DropdownMenuItem(value: c, child: Text(c)))],
                onChanged: (v) => setState(() => _catFilter = v),
              ),
            ),
            SizedBox(
              width: 160,
              child: DropdownButtonFormField<String?>(
                initialValue: _statusFilter,
                decoration: const InputDecoration(labelText: 'Status', isDense: true, border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: null, child: Text('All')),
                  DropdownMenuItem(value: 'PENDING', child: Text('PENDING')),
                  DropdownMenuItem(value: 'PAID', child: Text('PAID')),
                  DropdownMenuItem(value: 'ON_HOLD', child: Text('ON_HOLD')),
                ],
                onChanged: (v) => setState(() => _statusFilter = v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columns: const [
              DataColumn(label: Text('Code')),
              DataColumn(label: Text('Name')),
              DataColumn(label: Text('Dept')),
              DataColumn(label: Text('Category')),
              DataColumn(label: Text('Template')),
              DataColumn(label: Text('Monthly Gross')),
              DataColumn(label: Text('Work Days')),
              DataColumn(label: Text('Present')),
              DataColumn(label: Text('Paid L')),
              DataColumn(label: Text('Unpaid L')),
              DataColumn(label: Text('Earnings')),
              DataColumn(label: Text('Deductions')),
              DataColumn(label: Text('Net Payable')),
              DataColumn(label: Text('Status')),
              DataColumn(label: Text('Actions')),
            ],
            rows: filtered.map((e) {
              return DataRow(cells: [
                DataCell(Text('${e['emp_code']}')),
                DataCell(Text('${e['full_name']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                DataCell(Text('${e['department_name'] ?? '-'}')),
                DataCell(Text('${e['category_name'] ?? '-'}')),
                DataCell(Text('${e['template_name'] ?? '-'}')),
                DataCell(Text('₹${_num(e['monthly_gross']).toStringAsFixed(0)}')),
                DataCell(Text('${e['working_days']}')),
                DataCell(Text('${e['present_days']}')),
                DataCell(Text('${e['paid_leave_days']}')),
                DataCell(Text('${e['unpaid_leave_days']}')),
                DataCell(Text('₹${_num(e['gross_earnings']).toStringAsFixed(0)}')),
                DataCell(Text('₹${_num(e['total_deductions']).toStringAsFixed(0)}')),
                DataCell(Text('₹${_num(e['net_payable']).toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF0F766E)))),
                DataCell(Text('${e['payment_status']}')),
                DataCell(Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(tooltip: 'Breakup', icon: const Icon(Icons.visibility_outlined, size: 18), onPressed: () => _showBreakupDialog(e)),
                    if (!['APPROVED', 'PAID'].contains(runStatus))
                      IconButton(tooltip: 'Adjust', icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _showAdjustDialog(e)),
                    if (['APPROVED', 'PAID'].contains(runStatus))
                      IconButton(tooltip: 'Payslip', icon: const Icon(Icons.receipt_long_outlined, size: 18, color: Color(0xFF0F766E)), onPressed: () => _openPayslip(e)),
                  ],
                )),
              ]);
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildPaymentsTab(List<dynamic> rows, String runStatus) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (!['APPROVED', 'PAID'].contains(runStatus))
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text('Note: Approve payroll first before recording salary payments.', style: TextStyle(color: Colors.orange, fontWeight: FontWeight.w600)),
          ),
        ...rows.map((e) => Card(
          child: ListTile(
            title: Text('${e['full_name']} (${e['emp_code']}) — ₹${_num(e['net_payable']).toStringAsFixed(2)}'),
            subtitle: Text('Period: ${_activeRun?['pay_month']}/${_activeRun?['pay_year']} • Status: ${e['payment_status']}'),
            trailing: ElevatedButton(
              onPressed: ['APPROVED', 'PAID'].contains(runStatus) && e['payment_status'] != 'PAID' ? () => _showPayDialog(e) : null,
              child: Text(e['payment_status'] == 'PAID' ? 'Paid' : 'Record Payment'),
            ),
          ),
        )),
      ],
    );
  }

  Widget _buildReportsTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Department-wise Payroll Summary & History', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            OutlinedButton.icon(
              icon: const Icon(Icons.download, size: 18),
              label: const Text('Export CSV'),
              onPressed: () {
                final csv = StringBuffer('Run,Month,Year,EmpCode,Name,Dept,Category,Gross,Deductions,Net,Status\n');
                for (final r in _reportRows) {
                  csv.writeln('${r['run_code']},${r['pay_month']},${r['pay_year']},${r['emp_code']},"${r['full_name']}","${r['department_name']}","${r['category_name']}",${r['gross_earnings']},${r['total_deductions']},${r['net_payable']},${r['payment_status']}');
                }
                downloadBytesOnWeb(Uint8List.fromList(utf8.encode(csv.toString())), 'text/csv', 'payroll_report.csv');
              },
            ),
          ],
        ),
        const SizedBox(height: 10),
        ..._deptSummary.map((d) => Card(
          child: ListTile(
            title: Text('${d['department_name'] ?? 'Unassigned'} (${d['employees']} staff)'),
            subtitle: Text('Gross: ₹${_num(d['gross']).toStringAsFixed(0)} | Deductions: ₹${_num(d['deductions']).toStringAsFixed(0)}'),
            trailing: Text('Net: ₹${_num(d['net_payable']).toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF0F766E))),
          ),
        )),
      ],
    );
  }

  Widget _buildSettingsTab() {
    String daysMode = '${_payrollSettings['days_in_month_mode'] ?? 'CALENDAR_DAYS'}';

    return StatefulBuilder(
      builder: (ctx, setS) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDFA),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF99F6E4)),
            ),
            child: const Text(
              'Earnings & Deductions (PF, ESI, PT, TDS) are managed in "Salary Components". Overtime & Late Mark rules are synced from "HR → Attendance Setting & Rules".',
              style: TextStyle(fontSize: 13, color: Color(0xFF0F766E), fontWeight: FontWeight.w500),
            ),
          ),
          DropdownButtonFormField<String>(
            initialValue: daysMode,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Days in Month Calculation Mode', border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(value: 'CALENDAR_DAYS', child: Text('Calendar Days (28/30/31)')),
              DropdownMenuItem(value: 'FIXED_30', child: Text('Fixed 30 Days')),
              DropdownMenuItem(value: 'WORKING_DAYS', child: Text('Working Days (Excl. Holidays & Week-offs)')),
            ],
            onChanged: (v) => setS(() => daysMode = v ?? 'CALENDAR_DAYS'),
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white),
            onPressed: () async {
              final res = await ApiClient.put(
                Uri.parse('${ApiClient.apiHost}/api/payroll/processing/settings'),
                body: jsonEncode({
                  'payroll': {
                    ..._payrollSettings,
                    'days_in_month_mode': daysMode,
                  },
                  'statutory': _statutorySettings,
                }),
              );
              final body = jsonDecode(res.body);
              _msg(body['message'] ?? 'Payroll calculation mode saved!');
              await _loadAll();
            },
            child: const Text('Save Payroll Calculation Mode'),
          ),
        ],
      ),
    );
  }
}