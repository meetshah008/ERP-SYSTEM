import 'package:flutter/material.dart';
import '../../../core/network/api_client.dart';
import 'package:printing/printing.dart';

const List<String> kExpenseMonths = [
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

String buildExpenseMonthRangeQuery({
  required int month,
  required int year,
  required bool allMonths,
}) {
  if (allMonths) return '';
  final m = month.toString().padLeft(2, '0');
  final from = '$year-$m-01';
  final lastDay = DateTime(year, month + 1, 0).day.toString().padLeft(2, '0');
  final to = '$year-$m-$lastDay';
  return 'from=$from&to=$to';
}

Widget expenseStatusBadge(String rawStatus) {
  final status = rawStatus.toUpperCase();
  Color bg = const Color(0xFFFDF0D6);
  Color fg = const Color(0xFFB87100);
  if (status == 'APPROVED') {
    bg = const Color(0xFFDFF3EA);
    fg = const Color(0xFF059669);
  } else if (status == 'PAID') {
    bg = const Color(0xFFE0F2FE);
    fg = const Color(0xFF0284C7);
  } else if (status == 'REJECTED') {
    bg = const Color(0xFFFDEBE8);
    fg = const Color(0xFFDC2626);
  }
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      status,
      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fg),
    ),
  );
}

class ExpenseMonthFilterBar extends StatelessWidget {
  final int month;
  final int year;
  final bool allMonths;
  final ValueChanged<int> onMonthChanged;
  final ValueChanged<int> onYearChanged;
  final ValueChanged<bool> onAllMonthsChanged;

  const ExpenseMonthFilterBar({
    super.key,
    required this.month,
    required this.year,
    required this.allMonths,
    required this.onMonthChanged,
    required this.onYearChanged,
    required this.onAllMonthsChanged,
  });

  @override
  Widget build(BuildContext context) {
    final nowYear = DateTime.now().year;
    final years = List<int>.generate(5, (i) => nowYear - 2 + i);
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilterChip(
          label: const Text('All Months'),
          selected: allMonths,
          onSelected: onAllMonthsChanged,
        ),
        if (!allMonths) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                value: month,
                items: List.generate(
                  12,
                  (i) => DropdownMenuItem(
                    value: i + 1,
                    child: Text(kExpenseMonths[i], style: const TextStyle(fontSize: 13)),
                  ),
                ),
                onChanged: (v) {
                  if (v != null) onMonthChanged(v);
                },
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                value: years.contains(year) ? year : nowYear,
                items: years
                    .map((y) => DropdownMenuItem(
                          value: y,
                          child: Text('$y', style: const TextStyle(fontSize: 13)),
                        ))
                    .toList(),
                onChanged: (v) {
                  if (v != null) onYearChanged(v);
                },
              ),
            ),
          ),
        ],
      ],
    );
  }
}

Future<void> viewExpenseClaimBill(
  BuildContext context,
  int claimId,
  String fileName,
) async {
  try {
    final res = await ApiClient.get(
      Uri.parse('${ApiClient.apiHost}/api/expense-claims/$claimId/attachment'),
    );
    if (!context.mounted) return;
    if (res.statusCode != 200) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not load bill (${res.statusCode})'),
          backgroundColor: Colors.red.shade600,
        ),
      );
      return;
    }

    final lower = fileName.toLowerCase();
    final isImage = lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp');
    final isPdf = lower.endsWith('.pdf');

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Bill: $fileName'),
        content: SizedBox(
          width: 720,
          height: (isImage || isPdf) ? 520 : null,
          child: isImage
              ? InteractiveViewer(
            child: Image.memory(res.bodyBytes, fit: BoxFit.contain),
          )
              : isPdf
              ? PdfPreview(
            build: (_) async => res.bodyBytes,
            allowPrinting: true,
            allowSharing: true,
            canChangePageFormat: false,
            canChangeOrientation: false,
            canDebug: false,
            pdfFileName: fileName,
          )
              : Text(
            'File "$fileName" (${(res.bodyBytes.length / 1024).toStringAsFixed(1)} KB) loaded successfully.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error loading bill: $e')),
      );
    }
  }
}
