import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../../../core/network/api_client.dart';
import 'payroll_shared.dart';

const _months = [
  '', 'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

class PayslipScreen extends StatefulWidget {
  final int runEmpId;
  const PayslipScreen({super.key, required this.runEmpId});

  @override
  State<PayslipScreen> createState() => _PayslipScreenState();
}

class _PayslipScreenState extends State<PayslipScreen> {
  static const _bg = Color(0xFFF7F8FA);
  static const _ink = Color(0xFF101714);
  static const _muted = Color(0xFF6F7A73);
  static const _line = Color(0xFFE3E6EB);
  static const _em = Color(0xFF16A34A);
  static const _soft = Color(0xFFF1F5F9);

  bool _loading = true;
  bool _pdfBusy = false;
  String? _error;
  Map<String, dynamic>? _d;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await ApiClient.get(Uri.parse(
          '${ApiClient.apiHost}/api/payroll/processing/payslip/${widget.runEmpId}'));
      final body = jsonDecode(res.body);
      if (!mounted) return;
      if (res.statusCode == 200 && body['success'] == true) {
        setState(() {
          _d = Map<String, dynamic>.from(body['data']);
          _loading = false;
        });
      } else {
        setState(() {
          _error = body['message']?.toString() ?? 'Payslip unavailable';
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  // ---------- chhote helpers ----------
  List<({String name, double amount})> _lines(String key) {
    final raw = _d?[key];
    if (raw is! List) return [];
    return raw
        .whereType<Map>()
        .map((m) => (name: '${m['name'] ?? ''}', amount: payrollNum(m['amount'])))
        .toList();
  }

  String _days(dynamic v) {
    final n = payrollNum(v);
    return n == n.roundToDouble() ? '${n.toInt()}' : n.toStringAsFixed(1);
  }

  String get _period {
    final m = int.tryParse('${_d?['pay_month']}') ?? 0;
    final name = (m >= 1 && m <= 12) ? _months[m] : '${_d?['pay_month']}';
    return '$name ${_d?['pay_year']}';
  }

  String get _bankText =>
      '${_d?['bank_name'] ?? '-'} ${_d?['bank_account_masked'] ?? ''}'.trim();

  // ---------- PDF ----------
  Future<void> _downloadPdf() async {
    setState(() => _pdfBusy = true);
    try {
      final d = _d!;
      // Rupee symbol (₹) ke liye Noto font chahiye (pehli baar internet lagta hai)
      final font = await PdfGoogleFonts.notoSansRegular();
      final bold = await PdfGoogleFonts.notoSansBold();
      final doc = pw.Document(theme: pw.ThemeData.withFont(base: font, bold: bold));

      final earnings = _lines('earnings_lines');
      final deductions = _lines('deduction_lines');

      pw.Widget kv(String l, String v, {bool b = false}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 4),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(l, style: pw.TextStyle(fontWeight: b ? pw.FontWeight.bold : pw.FontWeight.normal)),
            pw.Text(v, style: pw.TextStyle(fontWeight: b ? pw.FontWeight.bold : pw.FontWeight.normal)),
          ],
        ),
      );

      pw.Widget info(String l, String v) => pw.SizedBox(
        width: 240,
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(l, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
            pw.Text(v, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          ],
        ),
      );

      pw.Widget section(String title, List<({String name, double amount})> rows,
          String totalLabel, double total, {bool minus = false}) {
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(title, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.grey700)),
            pw.SizedBox(height: 4),
            if (rows.isEmpty) kv('None', ''),
            for (final r in rows) kv(r.name, '${minus ? '- ' : ''}${formatPayrollInr(r.amount)}'),
            pw.Divider(),
            kv(totalLabel, formatPayrollInr(total), b: true),
          ],
        );
      }

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(32),
          build: (ctx) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('${d['company_name'] ?? 'Company'}',
                      style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text('Payslip', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
                      pw.Text(_period, style: const pw.TextStyle(color: PdfColors.grey700)),
                    ],
                  ),
                ],
              ),
              pw.Divider(),
              pw.Wrap(spacing: 16, runSpacing: 10, children: [
                info('Employee', '${d['full_name'] ?? '-'}'),
                info('Employee code', '${d['emp_code'] ?? '-'}'),
                info('Department', '${d['department_name'] ?? '-'}'),
                info('Designation', '${d['designation'] ?? '-'}'),
                info('Days paid', '${_days(d['payable_days'])} of ${_days(d['working_days'])}'),
                info('Bank account', _bankText),
              ]),
              pw.Divider(),
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Expanded(child: section('Earnings', earnings, 'Gross', payrollNum(d['gross_earnings']))),
                  pw.SizedBox(width: 28),
                  pw.Expanded(child: section('Deductions', deductions, 'Total deductions', payrollNum(d['total_deductions']), minus: true)),
                ],
              ),
              pw.SizedBox(height: 18),
              if (payrollNum(d['reimbursement_amount']) > 0) ...[
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  margin: const pw.EdgeInsets.only(bottom: 10),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColors.grey300),
                    borderRadius: pw.BorderRadius.circular(6),
                  ),
                  child: pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('Expense Reimbursement', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
                      pw.Text('+ ${formatPayrollInr(payrollNum(d['reimbursement_amount']))}',
                          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
                    ],
                  ),
                ),
              ],
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: pw.BoxDecoration(color: PdfColors.grey200, borderRadius: pw.BorderRadius.circular(6)),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('Net Pay', style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
                    pw.Text(formatPayrollInr(payrollNum(d['net_payable'])),
                        style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
                  ],
                ),
              ),
              pw.SizedBox(height: 16),
              // pw.Text('This is a computer generated payslip.',
              //     style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600)),
            ],
          ),
        ),
      );

      await Printing.sharePdf(
        bytes: await doc.save(),
        filename: 'payslip_${d['emp_code']}_${d['pay_month']}-${d['pay_year']}.pdf',
      );
    } catch (e) {
      if (mounted) showPayrollSnack(context, 'PDF is not created due to: $e', isError: true);
    } finally {
      if (mounted) setState(() => _pdfBusy = false);
    }
  }

  // ---------- screen widgets ----------
  Widget _kv(String label, String value, {bool bold = false}) => Container(
    padding: const EdgeInsets.symmetric(vertical: 9),
    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _line))),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(label,
              style: TextStyle(
                  color: bold ? _ink : _muted,
                  fontWeight: bold ? FontWeight.w800 : FontWeight.w500)),
        ),
        Text(value,
            style: TextStyle(color: _ink, fontWeight: bold ? FontWeight.w800 : FontWeight.w700)),
      ],
    ),
  );

  // Widget _info(String label, String value) => SizedBox(
  //   width: 200,
  //   child: Column(
  //     crossAxisAlignment: CrossAxisAlignment.start,
  //     children: [
  //       Text(label, style: const TextStyle(fontSize: 12, color: _muted)),
  //       const SizedBox(height: 2),
  //       Text(value, style: const TextStyle(fontWeight: FontWeight.w700, color: _ink)),
  //     ],
  //   ),
  // );
  Widget _info(String label, String value, double width) => SizedBox(
    width: width,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: _muted)),
        const SizedBox(height: 2),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w700, color: _ink)),
      ],
    ),
  );

  Widget _section(String title, List<({String name, double amount})> rows,
      String totalLabel, double total, {bool minus = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: _muted)),
        const SizedBox(height: 4),
        if (rows.isEmpty) _kv('None', ''),
        for (final r in rows) _kv(r.name, '${minus ? '− ' : ''}${formatPayrollInr(r.amount)}'),
        _kv(totalLabel, formatPayrollInr(total), bold: true),
      ],
    );
  }

  // Widget _slip() {
  //   final d = _d!;
  //   final earnings = _lines('earnings_lines');
  //   final deductions = _lines('deduction_lines');
  //   return Container(
  //     padding: const EdgeInsets.all(20),
  //     decoration: BoxDecoration(
  //       color: Colors.white,
  //       borderRadius: BorderRadius.circular(16),
  //       border: Border.all(color: _line),
  //     ),
  //     child: Column(
  //       crossAxisAlignment: CrossAxisAlignment.start,
  //       children: [
  //         Row(
  //           crossAxisAlignment: CrossAxisAlignment.start,
  //           children: [
  //             Expanded(
  //               child: Text('${d['company_name'] ?? 'Company'}',
  //                   style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: _ink)),
  //             ),
  //             Column(
  //               crossAxisAlignment: CrossAxisAlignment.end,
  //               children: [
  //                 const Text('Payslip', style: TextStyle(fontWeight: FontWeight.w800, color: _ink)),
  //                 Text(_period, style: const TextStyle(color: _muted, fontSize: 13)),
  //               ],
  //             ),
  //           ],
  //         ),
  //         const Divider(height: 28, color: _line),
  //         Wrap(
  //           spacing: 24,
  //           runSpacing: 14,
  //           children: [
  //             _info('Employee', '${d['full_name'] ?? '-'}'),
  //             _info('Employee code', '${d['emp_code'] ?? '-'}'),
  //             _info('Department', '${d['department_name'] ?? '-'}'),
  //             _info('Designation', '${d['designation'] ?? '-'}'),
  //             _info('Days paid', '${_days(d['payable_days'])} of ${_days(d['working_days'])}'),
  //             _info('Bank account', _bankText),
  //           ],
  //         ),
  //         const Divider(height: 28, color: _line),
  //         LayoutBuilder(builder: (context, c) {
  //           final earn = _section('Earnings', earnings, 'Gross', payrollNum(d['gross_earnings']));
  //           final ded = _section('Deductions', deductions, 'Total deductions',
  //               payrollNum(d['total_deductions']), minus: true);
  //           if (c.maxWidth >= 520) {
  //             return Row(
  //               crossAxisAlignment: CrossAxisAlignment.start,
  //               children: [Expanded(child: earn), const SizedBox(width: 28), Expanded(child: ded)],
  //             );
  //           }
  //           return Column(children: [earn, const SizedBox(height: 16), ded]);
  //         }),
  //         const SizedBox(height: 18),
  //         Container(
  //           padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
  //           decoration: BoxDecoration(color: _soft, borderRadius: BorderRadius.circular(12)),
  //           child: Row(
  //             mainAxisAlignment: MainAxisAlignment.spaceBetween,
  //             children: [
  //               const Text('Net Pay',
  //                   style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _ink)),
  //               Row(
  //                 children: [
  //                   payrollStatusBadge('${d['payment_status'] ?? 'PENDING'}'),
  //                   const SizedBox(width: 12),
  //                   Text(formatPayrollInr(payrollNum(d['net_payable'])),
  //                       style: const TextStyle(
  //                           fontSize: 19, fontWeight: FontWeight.w800, color: Color(0xFF15803D))),
  //                 ],
  //               ),
  //             ],
  //           ),
  //         ),
  //       ],
  //     ),
  //   );
  // }

  Widget _slip() {
    final d = _d!;
    final earnings = _lines('earnings_lines');
    final deductions = _lines('deduction_lines');
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Container(
      padding: EdgeInsets.all(narrow ? 16 : 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text('${d['company_name'] ?? 'Company'}',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: _ink)),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Text('Payslip', style: TextStyle(fontWeight: FontWeight.w800, color: _ink)),
                  Text(_period, style: const TextStyle(color: _muted, fontSize: 13)),
                ],
              ),
            ],
          ),
          const Divider(height: 28, color: _line),

          // Employee details: mobile par 2 column, badi screen par 3
          LayoutBuilder(builder: (context, c) {
            const gap = 16.0;
            final cols = c.maxWidth >= 560 ? 3 : 2;
            final w = (c.maxWidth - gap * (cols - 1)) / cols;
            return Wrap(
              spacing: gap,
              runSpacing: 14,
              children: [
                _info('Employee', '${d['full_name'] ?? '-'}', w),
                _info('Employee code', '${d['emp_code'] ?? '-'}', w),
                _info('Department', '${d['department_name'] ?? '-'}', w),
                _info('Designation', '${d['designation'] ?? '-'}', w),
                _info('Days paid', '${_days(d['payable_days'])} of ${_days(d['working_days'])}', w),
                _info('Bank account', _bankText, w),
              ],
            );
          }),

          const Divider(height: 28, color: _line),
          LayoutBuilder(builder: (context, c) {
            final earn = _section('Earnings', earnings, 'Gross', payrollNum(d['gross_earnings']));
            final ded = _section('Deductions', deductions, 'Total deductions',
                payrollNum(d['total_deductions']), minus: true);
            if (c.maxWidth >= 520) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Expanded(child: earn), const SizedBox(width: 28), Expanded(child: ded)],
              );
            }
            return Column(children: [earn, const SizedBox(height: 16), ded]);
          }),
          const SizedBox(height: 18),
          if (payrollNum(d['reimbursement_amount']) > 0) ...[
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
              padding: EdgeInsets.symmetric(horizontal: narrow ? 14 : 16, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFA7F3D0)),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Expense Reimbursement',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _ink)),
                  ),
                  Text('+ ${formatPayrollInr(payrollNum(d['reimbursement_amount']))}',
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w700, color: Color(0xFF15803D))),
                ],
              ),
            ),
          ],

          // Net Pay: amount upar, status badge uske neeche (overflow nahi hoga)
          Container(
            width: double.infinity,
            padding: EdgeInsets.symmetric(horizontal: narrow ? 14 : 16, vertical: 14),
            decoration: BoxDecoration(color: _soft, borderRadius: BorderRadius.circular(12)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text('Net Pay',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _ink)),
                    ),
                    Text(formatPayrollInr(payrollNum(d['net_payable'])),
                        style: const TextStyle(
                            fontSize: 19, fontWeight: FontWeight.w800, color: Color(0xFF15803D))),
                  ],
                ),
                const SizedBox(height: 8),
                payrollStatusBadge('${d['payment_status'] ?? 'PENDING'}'),
              ],
            ),
          ),
        ],
      ),
    );
  }
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: _ink,
        title: const Text('Payslip', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _em))
          : _error != null
          ? Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!,
              style: const TextStyle(color: Color(0xFFE5483B), fontWeight: FontWeight.w600)),
        ),
      )
          : SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _slip(),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _em,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                    ),
                    onPressed: _pdfBusy ? null : _downloadPdf,
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: Text(_pdfBusy ? 'Ban rahi hai...' : 'Download PDF',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}