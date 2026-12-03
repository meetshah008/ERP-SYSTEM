import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/network/api_client.dart';

class SalaryIncrementScreen extends StatefulWidget {
  const SalaryIncrementScreen({super.key});

  @override
  State<SalaryIncrementScreen> createState() => _SalaryIncrementScreenState();
}

class _SalaryIncrementScreenState extends State<SalaryIncrementScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  bool _isLoading = true;
  String? _error;

  List<dynamic> _employees = [];
  List<dynamic> _history = [];
  String _search = '';
  String? _deptFilter;
  String? _historyYearFilter = '${DateTime.now().year}';
  String _historySearch = '';

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _loadData();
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

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/hr/increments/overview')),
        ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/hr/increments')),
      ]);

      List<dynamic> emps = [];
      if (results[0].statusCode == 200) {
        emps = (jsonDecode(results[0].body)['data'] as List?) ?? [];
      } else {
        final fallback = await ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/hr/employees'));
        if (fallback.statusCode == 200) {
          emps = (jsonDecode(fallback.body)['data'] as List?) ?? [];
        }
      }
      final hist = results[1].statusCode == 200
          ? (jsonDecode(results[1].body)['data'] as List?) ?? []
          : [];

      if (!mounted) return;
      setState(() {
        _employees = emps;
        _history = hist;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  String _formatDateDb(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _formatDateDisplay(DateTime d) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day.toString().padLeft(2, '0')} ${months[d.month - 1]} ${d.year}';
  }

  Future<void> _openIncrementDialog(dynamic emp) async {
    final currentSalary = _num(emp['salary_base']);
    String incrementType = 'PERCENTAGE';
    final pctCtrl = TextEditingController(text: '15');
    final amtCtrl = TextEditingController(
      text: (currentSalary * 0.15).toStringAsFixed(0),
    );
    final desigCtrl = TextEditingController(text: '${emp['designation'] ?? ''}');
    final gradeCtrl = TextEditingController(text: '${emp['salary_grade'] ?? 'Grade B'}');
    final reasonCtrl = TextEditingController(text: 'Annual Performance Review');
    DateTime effectiveDate = DateTime.now();
    bool saving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final incAmt = incrementType == 'PERCENTAGE'
              ? (currentSalary * (_num(pctCtrl.text) / 100.0))
              : _num(amtCtrl.text);
          final incPct = incrementType == 'PERCENTAGE'
              ? _num(pctCtrl.text)
              : (currentSalary > 0 ? (incAmt / currentSalary) * 100.0 : 0.0);
          final revisedSalary = currentSalary + incAmt;
          final revisedCtc = revisedSalary * 12;
          final dailyCut = revisedSalary / 30.0;

          return AlertDialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.trending_up_rounded, color: Color(0xFF0F766E)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Salary Increment — ${emp['full_name']}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Current Gross: ₹${currentSalary.toStringAsFixed(0)} • Tasks: ${emp['tasks_done'] ?? 0} • Projects: ${emp['projects_total'] ?? emp['projects_done'] ?? 0}',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F766E)),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            label: const Center(child: Text('Percentage (%)')),
                            selected: incrementType == 'PERCENTAGE',
                            selectedColor: const Color(0xFFECFDF5),
                            onSelected: (_) => setS(() {
                              incrementType = 'PERCENTAGE';
                              amtCtrl.text = (currentSalary * (_num(pctCtrl.text) / 100.0)).toStringAsFixed(0);
                            }),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ChoiceChip(
                            label: const Center(child: Text('Fixed Amount (₹)')),
                            selected: incrementType == 'FIXED',
                            selectedColor: const Color(0xFFECFDF5),
                            onSelected: (_) => setS(() {
                              incrementType = 'FIXED';
                              pctCtrl.text = currentSalary > 0
                                  ? ((_num(amtCtrl.text) / currentSalary) * 100.0).toStringAsFixed(1)
                                  : '0';
                            }),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: pctCtrl,
                            readOnly: incrementType != 'PERCENTAGE',
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Increment %',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (v) {
                              if (incrementType == 'PERCENTAGE') {
                                setS(() {
                                  amtCtrl.text = (currentSalary * (_num(v) / 100.0)).toStringAsFixed(0);
                                });
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: amtCtrl,
                            readOnly: incrementType != 'FIXED',
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Amount (₹)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (v) {
                              if (incrementType == 'FIXED') {
                                setS(() {
                                  pctCtrl.text = currentSalary > 0
                                      ? ((_num(v) / currentSalary) * 100.0).toStringAsFixed(1)
                                      : '0';
                                });
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final picked = await showDatePicker(
                                context: ctx,
                                initialDate: effectiveDate,
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2035),
                              );
                              if (picked != null) setS(() => effectiveDate = picked);
                            },
                            child: InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'Effective From',
                                isDense: true,
                                suffixIcon: Icon(Icons.calendar_today, size: 16),
                                border: OutlineInputBorder(),
                              ),
                              child: Text(_formatDateDisplay(effectiveDate), style: const TextStyle(fontSize: 13)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: gradeCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Salary Grade',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: desigCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Designation (Optional)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: reasonCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Reason',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0FDFA),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF99F6E4)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Revised Monthly Gross', style: TextStyle(fontSize: 11.5, color: Color(0xFF0F766E))),
                              Text(
                                '₹${revisedSalary.toStringAsFixed(0)}',
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F766E)),
                              ),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text('+₹${incAmt.toStringAsFixed(0)} (${incPct.toStringAsFixed(1)}%)', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF059669))),
                              Text('CTC: ₹${revisedCtc.toStringAsFixed(0)} • Cut: ₹${dailyCut.toStringAsFixed(0)}/d', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: saving ? null : () => Navigator.pop(ctx), child: const Text('Cancel')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0F766E),
                  foregroundColor: Colors.white,
                ),
                onPressed: saving
                    ? null
                    : () async {
                        if (incAmt <= 0) {
                          _msg('Increment amount must be greater than ₹0!', isError: true);
                          return;
                        }
                        setS(() => saving = true);
                        try {
                          final res = await ApiClient.post(
                            Uri.parse('${ApiClient.apiHost}/api/hr/increments'),
                            headers: {'Content-Type': 'application/json'},
                            body: jsonEncode({
                              'company_id': 1,
                              'employee_id': emp['employee_id'],
                              'increment_type': incrementType,
                              'increment_value': incrementType == 'PERCENTAGE' ? incPct : incAmt,
                              'increment_amount': incAmt,
                              'previous_salary': currentSalary,
                              'revised_salary': revisedSalary,
                              'new_designation': desigCtrl.text.trim(),
                              'new_salary_grade': gradeCtrl.text.trim(),
                              'effective_date': _formatDateDb(effectiveDate),
                              'reason': reasonCtrl.text.trim(),
                              'approved_by': 1,
                            }),
                          );
                          final body = jsonDecode(res.body);
                          if (res.statusCode == 201 || body['success'] == true) {
                            if (ctx.mounted) Navigator.pop(ctx);
                            _msg('Salary increment of ₹${incAmt.toStringAsFixed(0)} saved!');
                            await _loadData();
                          } else {
                            throw Exception(body['message'] ?? 'Failed to save increment');
                          }
                        } catch (e) {
                          setS(() => saving = false);
                          _msg(e.toString().replaceFirst('Exception: ', ''), isError: true);
                        }
                      },
                child: Text(saving ? 'Saving...' : 'Save Increment'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final depts = _employees
        .map((e) => '${e['department_name'] ?? '-'}')
        .toSet()
        .toList()
      ..sort();

    final filtered = _employees.where((e) {
      if (_deptFilter != null && '${e['department_name'] ?? '-'}' != _deptFilter) {
        return false;
      }
      if (_search.trim().isNotEmpty) {
        final q = _search.toLowerCase();
        return '${e['full_name']} ${e['emp_code']} ${e['department_name'] ?? ''} ${e['designation'] ?? ''}'
            .toLowerCase()
            .contains(q);
      }
      return true;
    }).toList();

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0.5,
        title: const Text('Salary Increment & Appraisals', style: TextStyle(fontWeight: FontWeight.w700)),
        bottom: TabBar(
          controller: _tabs,
          labelColor: const Color(0xFF0F766E),
          unselectedLabelColor: const Color(0xFF64748B),
          indicatorColor: const Color(0xFF0F766E),
          tabs: [
            Tab(text: 'Employee Performance (${filtered.length})'),
            Tab(text: 'Increment History (${_history.length})'),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_error!, style: const TextStyle(color: Colors.red)),
                  const SizedBox(height: 8),
                  ElevatedButton(onPressed: _loadData, child: const Text('Retry')),
                ],
              ),
            )
          : TabBarView(
              controller: _tabs,
              children: [
                _buildEmployeeTableTab(depts, filtered),
                _buildHistoryTab(),
              ],
            ),
    );
  }

  Widget _buildEmployeeTableTab(List<String> depts, List<dynamic> filtered) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 300,
              height: 38,
              child: TextField(
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Search employee name, code...',
                  prefixIcon: const Icon(Icons.search, size: 17, color: Color(0xFF94A3B8)),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                ),
                onChanged: (v) => setState(() => _search = v),
              ),
            ),
            SizedBox(
              width: 210,
              height: 38,
              child: DropdownButtonFormField<String?>(
                initialValue: _deptFilter,
                isDense: true,
                isExpanded: true,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                ),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('All Departments', style: TextStyle(fontSize: 12.5))),
                  ...depts.map((d) => DropdownMenuItem<String?>(value: d, child: Text(d, style: const TextStyle(fontSize: 12.5)))),
                ],
                onChanged: (v) => setState(() => _deptFilter = v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
                ),
                child: const Row(
                  children: [
                    Expanded(flex: 3, child: Text('EMPLOYEE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                    Expanded(flex: 2, child: Text('DEPARTMENT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                    Expanded(flex: 2, child: Text('TASKS DONE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                    Expanded(flex: 2, child: Text('PROJECTS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                    Expanded(flex: 2, child: Text('GROSS SALARY', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                    SizedBox(width: 110, child: Text('ACTION', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                  ],
                ),
              ),
              if (filtered.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: Text('No employees found.', style: TextStyle(color: Color(0xFF64748B)))),
                )
              else
                ...filtered.map((emp) {
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: Color(0xFFF1F5F9))),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${emp['full_name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: Color(0xFF0F172A))),
                              Text('${emp['emp_code'] ?? ''} • ${emp['designation'] ?? '-'}', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                            ],
                          ),
                        ),
                        Expanded(flex: 2, child: Text('${emp['department_name'] ?? '-'}', style: const TextStyle(fontSize: 12.5))),
                        Expanded(
                          flex: 2,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                              decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(12)),
                              child: Text(
                                '${emp['tasks_done'] ?? 0} Tasks',
                                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF1D4ED8)),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                              decoration: BoxDecoration(color: const Color(0xFFF5F3FF), borderRadius: BorderRadius.circular(12)),
                              child: Text(
                                '${emp['projects_total'] ?? emp['projects_done'] ?? 0} Projects',
                                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF6D28D9)),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text('₹${_num(emp['salary_base']).toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Color(0xFF0F766E))),
                        ),
                        SizedBox(
                          width: 110,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF0F766E),
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              onPressed: () => _openIncrementDialog(emp),
                              child: const Text('Increment', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHistoryTab() {
    final years = <String>{
      '${DateTime.now().year}',
      for (final item in _history)
        if ('${item['effective_date'] ?? ''}'.length >= 4)
          '${item['effective_date']}'.substring(0, 4),
    }.toList()
      ..sort((a, b) => b.compareTo(a));

    final filteredHist = _history.where((item) {
      final dateStr = '${item['effective_date'] ?? ''}'.split('T').first;
      if (_historyYearFilter != null && !dateStr.startsWith(_historyYearFilter!)) {
        return false;
      }
      if (_historySearch.trim().isNotEmpty) {
        final q = _historySearch.toLowerCase();
        return '${item['full_name'] ?? ''} ${item['reason'] ?? ''}'.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 280,
              height: 38,
              child: TextField(
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Search employee or reason...',
                  prefixIcon: const Icon(Icons.search, size: 17, color: Color(0xFF94A3B8)),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                ),
                onChanged: (v) => setState(() => _historySearch = v),
              ),
            ),
            SizedBox(
              width: 170,
              height: 38,
              child: DropdownButtonFormField<String?>(
                key: ValueKey('hist_yr_$_historyYearFilter'),
                initialValue: _historyYearFilter,
                isDense: true,
                isExpanded: true,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                ),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('All Years', style: TextStyle(fontSize: 12.5))),
                  ...years.map((y) => DropdownMenuItem<String?>(value: y, child: Text('Year $y', style: const TextStyle(fontSize: 12.5)))),
                ],
                onChanged: (v) => setState(() => _historyYearFilter = v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
                ),
                child: const Row(
                  children: [
                    Expanded(flex: 3, child: Text('EMPLOYEE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                    Expanded(flex: 2, child: Text('PREVIOUS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                    Expanded(flex: 2, child: Text('REVISED', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                    Expanded(flex: 2, child: Text('HIKE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                    Expanded(flex: 2, child: Text('EFFECTIVE DATE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                    Expanded(flex: 3, child: Text('REASON', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                  ],
                ),
              ),
              if (filteredHist.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: Text('No salary increments found for selected filter.', style: TextStyle(color: Color(0xFF64748B)))),
                )
              else
                ...filteredHist.map((item) {
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFF1F5F9)))),
                    child: Row(
                      children: [
                        Expanded(flex: 3, child: Text('${item['full_name'] ?? 'Employee #${item['employee_id']}'}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
                        Expanded(flex: 2, child: Text('₹${_num(item['previous_salary']).toStringAsFixed(0)}', style: const TextStyle(fontSize: 12.5))),
                        Expanded(flex: 2, child: Text('₹${_num(item['revised_salary']).toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: Color(0xFF0F766E)))),
                        Expanded(flex: 2, child: Text('+₹${_num(item['increment_amount']).toStringAsFixed(0)}', style: const TextStyle(fontSize: 12.5, color: Color(0xFF059669)))),
                        Expanded(flex: 2, child: Text('${item['effective_date'] ?? '-'}'.split('T').first, style: const TextStyle(fontSize: 12))),
                        Expanded(flex: 3, child: Text('${item['reason'] ?? '-'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)))),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }
}
