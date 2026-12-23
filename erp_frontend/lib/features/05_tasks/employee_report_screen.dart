import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/network/api_client.dart';
import 'employee_report_detail_screen.dart';

class EmployeeReportScreen extends StatefulWidget {
  const EmployeeReportScreen({super.key});

  @override
  State<EmployeeReportScreen> createState() => _EmployeeReportScreenState();
}

class _EmployeeReportScreenState extends State<EmployeeReportScreen> {
  static const Color _accent = Color(0xFF0F6F68);

  bool _loading = true;
  String? _error;
  String _search = '';
  int _selectedYear = DateTime.now().year;
  String _selectedMonth = '${DateTime.now().month}'; // 'all' or '1'..'12'
  List<Map<String, dynamic>> _rows = [];

  static const List<String> _monthNames = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  late final List<int> _yearOptions = List.generate(
    5,
    (i) => DateTime.now().year - i,
  );

  @override
  void initState() {
    super.initState();
    _fetchReport();
  }

  Future<void> _fetchReport() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiClient.get(
        Uri.parse(
          '${ApiClient.baseUrl}/projects/reports/employees?year=$_selectedYear&month=$_selectedMonth',
        ),
      );
      final body = jsonDecode(res.body);
      if (res.statusCode == 200 && body['success'] == true) {
        final list = (body['data'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        if (mounted) {
          setState(() {
            _rows = list;
            _loading = false;
          });
        }
      } else {
        if (mounted) {
          setState(() {
            _error = body['message']?.toString() ?? 'Failed to load report';
            _loading = false;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Error loading report: $e';
          _loading = false;
        });
      }
    }
  }

  int _toInt(dynamic v) => int.tryParse('${v ?? 0}') ?? 0;

  void _openDetail(Map<String, dynamic> emp) {
    final empId = _toInt(emp['employee_id']);
    if (empId <= 0) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => EmployeeReportDetailScreen(
          employeeId: empId,
          initialEmployee: emp,
          initialYear: _selectedYear,
          initialMonth: _selectedMonth,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.sizeOf(context).width < 760;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final border = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final subColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    final filtered = _rows.where((r) {
      if (_search.trim().isEmpty) return true;
      final q = _search.trim().toLowerCase();
      final name = (r['full_name'] ?? '').toString().toLowerCase();
      final dept = (r['department_name'] ?? '').toString().toLowerCase();
      final code = (r['emp_code'] ?? '').toString().toLowerCase();
      return name.contains(q) || dept.contains(q) || code.contains(q);
    }).toList();

    final sumProjects = filtered.fold<int>(0, (s, r) => s + _toInt(r['projects_count']));

    final searchField = TextField(
      onChanged: (v) => setState(() => _search = v),
      style: TextStyle(color: titleColor, fontSize: 14),
      decoration: InputDecoration(
        hintText: 'Search name, code, or department...',
        hintStyle: TextStyle(color: subColor),
        prefixIcon: Icon(Icons.search_rounded, size: 20, color: subColor),
        filled: true,
        fillColor: cardBg,
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: border),
        ),
      ),
    );

    final yearDropdown = DropdownButtonFormField<int>(
      value: _yearOptions.contains(_selectedYear) ? _selectedYear : _yearOptions.first,
      isDense: true,
      dropdownColor: cardBg,
      style: TextStyle(color: titleColor, fontSize: 13.5),
      decoration: InputDecoration(
        filled: true,
        fillColor: cardBg,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: border),
        ),
      ),
      items: _yearOptions
          .map((y) => DropdownMenuItem(value: y, child: Text('$y')))
          .toList(),
      onChanged: (v) {
        if (v != null && v != _selectedYear) {
          setState(() => _selectedYear = v);
          _fetchReport();
        }
      },
    );

    final monthDropdown = DropdownButtonFormField<String>(
      value: _selectedMonth,
      isDense: true,
      dropdownColor: cardBg,
      style: TextStyle(color: titleColor, fontSize: 13.5),
      decoration: InputDecoration(
        filled: true,
        fillColor: cardBg,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: border),
        ),
      ),
      items: [
        const DropdownMenuItem(value: 'all', child: Text('All months')),
        ...List.generate(
          12,
          (i) => DropdownMenuItem(
            value: '${i + 1}',
            child: Text(_monthNames[i]),
          ),
        ),
      ],
      onChanged: (v) {
        if (v != null && v != _selectedMonth) {
          setState(() => _selectedMonth = v);
          _fetchReport();
        }
      },
    );

    return Scaffold(
      backgroundColor: bg,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (isMobile && Navigator.canPop(context)) ...[
                  IconButton(
                    onPressed: () => Navigator.maybePop(context),
                    tooltip: 'Back',
                    icon: Icon(Icons.arrow_back_rounded, color: titleColor),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    'Employee Report',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: titleColor,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _fetchReport,
                  tooltip: 'Refresh',
                  icon: Icon(Icons.refresh_rounded, color: subColor),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (isMobile)
              Column(
                children: [
                  searchField,
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: yearDropdown),
                      const SizedBox(width: 10),
                      Expanded(child: monthDropdown),
                    ],
                  ),
                ],
              )
            else
              Row(
                children: [
                  Expanded(child: searchField),
                  const SizedBox(width: 12),
                  SizedBox(width: 120, child: yearDropdown),
                  const SizedBox(width: 10),
                  SizedBox(width: 165, child: monthDropdown),
                ],
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _statBox('${filtered.length}', 'Employees', cardBg, border, titleColor, subColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _statBox('$sumProjects', 'Projects', cardBg, border, titleColor, subColor),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 60),
                child: Center(child: CircularProgressIndicator(color: _accent)),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Center(child: Text(_error!, style: const TextStyle(color: Colors.redAccent))),
              )
            else if (filtered.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Center(child: Text('No employees found.', style: TextStyle(color: subColor))),
              )
            else if (isMobile)
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: filtered.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, i) {
                  final r = filtered[i];
                  final name = (r['full_name'] ?? 'Employee').toString();
                  final code = (r['emp_code'] ?? '').toString();
                  final role = (r['role_name'] ?? r['designation'] ?? '').toString();
                  final dept = (r['department_name'] ?? 'General').toString();
                  final projCount = _toInt(r['projects_count']);
                  final subLine = [
                    if (code.isNotEmpty) code,
                    if (role.isNotEmpty) role,
                  ].join(' • ');

                  return InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => _openDetail(r),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: border),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                    color: titleColor,
                                  ),
                                ),
                                if (subLine.isNotEmpty)
                                  Text(
                                    subLine,
                                    style: TextStyle(fontSize: 12, color: subColor),
                                  ),
                                const SizedBox(height: 4),
                                Text(
                                  dept,
                                  style: TextStyle(fontSize: 12.5, color: subColor),
                                ),
                              ],
                            ),
                          ),
                          _tablePill(
                            '$projCount Projects',
                            const Color(0xFF7C3AED),
                            const Color(0xFFF3E8FF),
                          ),
                          const SizedBox(width: 6),
                          Icon(Icons.chevron_right_rounded, color: subColor, size: 20),
                        ],
                      ),
                    ),
                  );
                },
              )
            else
              Container(
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF334155) : const Color(0xFFD5DCE4),
                        border: Border(bottom: BorderSide(color: border)),
                      ),
                      child: Row(
                        children: [
                          _headerCell('EMPLOYEE', 3, subColor),
                          _headerCell('DEPARTMENT', 2, subColor),
                          _headerCell('PROJECTS', 2, subColor),
                        ],
                      ),
                    ),
                    ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => Divider(height: 1, color: border),
                      itemBuilder: (context, i) {
                        final r = filtered[i];
                        final name = (r['full_name'] ?? 'Employee').toString();
                        final code = (r['emp_code'] ?? '').toString();
                        final role = (r['role_name'] ?? r['designation'] ?? '').toString();
                        final dept = (r['department_name'] ?? 'General').toString();
                        final projCount = _toInt(r['projects_count']);
                        final subLine = [
                          if (code.isNotEmpty) code,
                          if (role.isNotEmpty) role,
                        ].join(' • ');

                        return InkWell(
                          onTap: () => _openDetail(r),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        name,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                          color: titleColor,
                                        ),
                                      ),
                                      if (subLine.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          subLine,
                                          style: TextStyle(fontSize: 12, color: subColor),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Text(
                                    dept,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      color: titleColor.withValues(alpha: 0.85),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Row(
                                    children: [
                                      _tablePill(
                                        '$projCount Projects',
                                        const Color(0xFF7C3AED),
                                        const Color(0xFFF3E8FF),
                                      ),
                                      const Spacer(),
                                      Icon(Icons.chevron_right_rounded, color: subColor, size: 18),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _headerCell(String text, int flex, Color subColor) {
    return Expanded(
      flex: flex,
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: subColor,
        ),
      ),
    );
  }

  Widget _statBox(String value, String label, Color cardBg, Color border, Color titleColor, Color subColor) {
    return Container(
      height: 82,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(value, style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: titleColor)),
          Text(label, style: TextStyle(fontSize: 12.5, color: subColor)),
        ],
      ),
    );
  }

  Widget _tablePill(String text, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: fg),
      ),
    );
  }
}
