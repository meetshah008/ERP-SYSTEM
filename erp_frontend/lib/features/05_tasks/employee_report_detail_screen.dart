import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/network/api_client.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

class EmployeeReportDetailScreen extends StatefulWidget {
  final int employeeId;
  final Map<String, dynamic> initialEmployee;
  final int initialYear;
  final String initialMonth; // 'all' or '1'..'12'

  const EmployeeReportDetailScreen({
    super.key,
    required this.employeeId,
    required this.initialEmployee,
    required this.initialYear,
    required this.initialMonth,
  });

  @override
  State<EmployeeReportDetailScreen> createState() =>
      _EmployeeReportDetailScreenState();
}

class _EmployeeReportDetailScreenState
    extends State<EmployeeReportDetailScreen> {
  static const Color _accent = Color(0xFF0F6F68);

  late int _selectedYear;
  late String _selectedMonth;
  bool _loading = true;
  String? _error;

  late Map<String, dynamic> _employee;
  Map<String, dynamic> _tasks = {};
  Map<String, dynamic> _projects = {};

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
    _selectedYear = widget.initialYear;
    _selectedMonth = widget.initialMonth;
    _employee = Map<String, dynamic>.from(widget.initialEmployee);
    _fetchDetails();
  }

  Future<void> _fetchDetails() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiClient.get(
        Uri.parse(
          '${ApiClient.baseUrl}/projects/reports/employees/${widget.employeeId}?year=$_selectedYear&month=$_selectedMonth',
        ),
      );
      final body = jsonDecode(res.body);
      if (res.statusCode == 200 && body['success'] == true) {
        final data = body['data'] as Map<String, dynamic>? ?? {};
        if (mounted) {
          setState(() {
            if (data['employee'] is Map) {
              _employee = Map<String, dynamic>.from(data['employee']);
            }
            _tasks = data['tasks'] is Map
                ? Map<String, dynamic>.from(data['tasks'])
                : {};
            _projects = data['projects'] is Map
                ? Map<String, dynamic>.from(data['projects'])
                : {};
            _loading = false;
          });
        }
      } else {
        if (mounted) {
          setState(() {
            _error = body['message']?.toString() ?? 'Failed to load details';
            _loading = false;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Error loading details: $e';
          _loading = false;
        });
      }
    }
  }

  int _toInt(dynamic v) => int.tryParse('${v ?? 0}') ?? 0;

  Future<void> _downloadPdf() async {
    final name = (_employee['full_name'] ?? 'Employee').toString();
    final code = (_employee['emp_code'] ?? '').toString();
    final role = (_employee['role_name'] ?? _employee['designation'] ?? '').toString();
    final dept = (_employee['department_name'] ?? 'General').toString();
    final monthLabel = _selectedMonth == 'all'
        ? 'All Months'
        : _monthNames[(int.tryParse(_selectedMonth) ?? 1) - 1];

    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text('Employee Report', style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 6),
            pw.Text(name, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
            pw.Text('$code  |  $role  |  $dept', style: const pw.TextStyle(fontSize: 11, color: PdfColors.grey700)),
            pw.Text('Period: $monthLabel $_selectedYear', style: const pw.TextStyle(fontSize: 11, color: PdfColors.grey700)),
            pw.Divider(height: 24),
            pw.Text('Tasks', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 8),
            pw.Table(
              border: pw.TableBorder.all(color: PdfColors.grey600),
              children: [
                _pdfHeaderRow(),
                _pdfRow('In Progress', _toInt(_tasks['in_progress'])),
                _pdfRow('For Review', _toInt(_tasks['for_review'])),
                _pdfRow('Done', _toInt(_tasks['done'])),
                _pdfRow('Overdue', _toInt(_tasks['overdue']), isOverdue: true),
              ],
            ),
            pw.SizedBox(height: 20),
            pw.Text('Projects', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 8),
            pw.Table(
              border: pw.TableBorder.all(color: PdfColors.grey600),
              children: [
                _pdfHeaderRow(),
                _pdfRow('Planning', _toInt(_projects['planning'])),
                _pdfRow('On Hold', _toInt(_projects['on_hold'])),
                _pdfRow('Completed', _toInt(_projects['completed'])),
                _pdfRow('Overdue', _toInt(_projects['overdue']), isOverdue: true),
              ],
            ),
          ],
        ),
      ),
    );

    final safeName = name.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final fileName = 'employee_report_${safeName}_${_selectedYear}_${monthLabel.replaceAll(' ', '_')}.pdf';
    await Printing.sharePdf(bytes: await doc.save(), filename: fileName);
  }

  pw.TableRow _pdfHeaderRow() {
    return pw.TableRow(
      children: [
        pw.Padding(
          padding: const pw.EdgeInsets.all(6),
          child: pw.Text('Status', style: pw.TextStyle(fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.center),
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.all(6),
          child: pw.Text('Count', style: pw.TextStyle(fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.center),
        ),
      ],
    );
  }

  pw.TableRow _pdfRow(String status, int count, {bool isOverdue = false}) {
    final textColor = (isOverdue && count > 0) ? PdfColors.red : PdfColors.black;
    final style = pw.TextStyle(
      color: textColor,
      fontWeight: (isOverdue && count > 0) ? pw.FontWeight.bold : pw.FontWeight.normal,
    );
    return pw.TableRow(
      children: [
        pw.Padding(padding: const pw.EdgeInsets.all(6), child: pw.Text(status, style: style)),
        pw.Padding(padding: const pw.EdgeInsets.all(6), child: pw.Text('$count', style: style)),
      ],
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

    final name = (_employee['full_name'] ?? 'Employee').toString();
    final code = (_employee['emp_code'] ?? '').toString();
    final role = (_employee['role_name'] ?? _employee['designation'] ?? '').toString();
    final dept = (_employee['department_name'] ?? 'General').toString();
    final metaLine = [
      if (code.isNotEmpty) code,
      if (role.isNotEmpty) role,
      if (dept.isNotEmpty) dept,
    ].join(' • ');

    final yearDropdown = DropdownButtonFormField<int>(
      value: _yearOptions.contains(_selectedYear) ? _selectedYear : _yearOptions.first,
      isDense: true,
      dropdownColor: cardBg,
      style: TextStyle(color: titleColor, fontSize: 13.5),
      decoration: InputDecoration(
        filled: true,
        fillColor: cardBg,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: border),
        ),
      ),
      items: _yearOptions
          .map((y) => DropdownMenuItem(value: y, child: Text('$y')))
          .toList(),
      onChanged: (v) {
        if (v != null && v != _selectedYear) {
          setState(() => _selectedYear = v);
          _fetchDetails();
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
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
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
          _fetchDetails();
        }
      },
    );

    final taskInProgress = _toInt(_tasks['in_progress']);
    final taskForReview = _toInt(_tasks['for_review']);
    final taskDone = _toInt(_tasks['done']);
    final taskOverdue = _toInt(_tasks['overdue']);

    final projPlanning = _toInt(_projects['planning']);
    final projOnHold = _toInt(_projects['on_hold']);
    final projCompleted = _toInt(_projects['completed']);
    final projOverdue = _toInt(_projects['overdue']);

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    tooltip: 'Back',
                    icon: Icon(Icons.arrow_back_rounded, color: titleColor),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: titleColor,
                          ),
                        ),
                        if (metaLine.isNotEmpty)
                          Text(
                            metaLine,
                            style: TextStyle(fontSize: 13, color: subColor),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _loading ? null : _downloadPdf,
                    tooltip: 'Download PDF',
                    icon: Icon(Icons.picture_as_pdf_rounded, color: subColor),
                  ),
                  IconButton(
                    onPressed: _fetchDetails,
                    tooltip: 'Refresh',
                    icon: Icon(Icons.refresh_rounded, color: subColor),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  SizedBox(width: isMobile ? 110 : 130, child: yearDropdown),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: isMobile ? 1 : 0,
                    child: SizedBox(width: 170, child: monthDropdown),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 60),
                  child: Center(child: CircularProgressIndicator(color: _accent)),
                )
              else if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  child: Center(
                    child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                  ),
                )
              else ...[
                Text(
                  'Tasks',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 10),
                _buildCardGrid(
                  isMobile: isMobile,
                  cards: [
                    _countCard('In Progress', taskInProgress, false, cardBg, border, titleColor, subColor),
                    _countCard('For Review', taskForReview, false, cardBg, border, titleColor, subColor),
                    _countCard('Done', taskDone, false, cardBg, border, titleColor, subColor),
                    _countCard('Overdue', taskOverdue, true, cardBg, border, titleColor, subColor),
                  ],
                ),
                const SizedBox(height: 22),
                Text(
                  'Projects',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 10),
                _buildCardGrid(
                  isMobile: isMobile,
                  cards: [
                    _countCard('Planning', projPlanning, false, cardBg, border, titleColor, subColor),
                    _countCard('On Hold', projOnHold, false, cardBg, border, titleColor, subColor),
                    _countCard('Completed', projCompleted, false, cardBg, border, titleColor, subColor),
                    _countCard('Overdue', projOverdue, true, cardBg, border, titleColor, subColor),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCardGrid({required bool isMobile, required List<Widget> cards}) {
    if (!isMobile) {
      return Row(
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
        Row(
          children: [
            Expanded(child: cards[0]),
            const SizedBox(width: 10),
            Expanded(child: cards[1]),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: cards[2]),
            const SizedBox(width: 10),
            Expanded(child: cards[3]),
          ],
        ),
      ],
    );
  }

  Widget _countCard(
    String label,
    int count,
    bool isOverdue,
    Color cardBg,
    Color border,
    Color titleColor,
    Color subColor,
  ) {
    final numColor = (isOverdue && count > 0)
        ? const Color(0xFFDC2626)
        : titleColor;
    return Container(
      height: 86,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '$count',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: numColor,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, color: subColor),
          ),
        ],
      ),
    );
  }
}
