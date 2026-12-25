import 'package:flutter/material.dart';
import 'app_dropdown.dart';

InputDecoration erpFieldDeco(String hint, {bool hasError = false}) {
  OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(color: c, width: w),
  );
  final base = hasError ? const Color(0xFFDC2626) : const Color(0xFFCBD5E1);
  return InputDecoration(
    hintText: hint,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    border: border(base),
    enabledBorder: border(base),
    focusedBorder: border(const Color(0xFF0F9D6E), 1.6),
  );
}

Widget erpFieldLabel(String text) => Padding(
  padding: const EdgeInsets.only(bottom: 6),
  child: Text(
    text,
    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
  ),
);

class ErpFormDialog extends StatelessWidget {
  final String title;
  final bool saving;
  final String saveLabel;
  final VoidCallback onSave;
  final Widget child;
  final bool showSave;

  const ErpFormDialog({
    super.key,
    required this.title,
    required this.saving,
    required this.onSave,
    required this.child,
    this.saveLabel = 'Save',
    this.showSave = true,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                    IconButton(
                      icon: const Icon(Icons.close, size: 20, color: Color(0xFF64748B)),
                      onPressed: saving ? null : () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Color(0xFFE2E8F0)),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    child,
                    const SizedBox(height: 20),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: saving ? null : () => Navigator.pop(context),
                          child: Text(showSave ? 'Cancel' : 'Close'),
                        ),
                        if (showSave) ...[
                          const SizedBox(width: 8),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF0F9D6E),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                            ),
                            onPressed: saving ? null : onSave,
                            child: Text(saving ? 'Saving...' : saveLabel),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<DateTime?> showErpDatePicker({
  required BuildContext context,
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
}) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  DateTime selected = initialDate.isBefore(firstDate)
      ? firstDate
      : (initialDate.isAfter(lastDate) ? lastDate : initialDate);
  int viewYear = selected.year;
  int viewMonth = selected.month;
  final years = [for (int y = lastDate.year; y >= firstDate.year; y--) y];

  return showDialog<DateTime>(
    context: context,
    barrierColor: const Color(0x730F172A),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) {
        final daysInMonth = DateUtils.getDaysInMonth(viewYear, viewMonth);
        final firstWeekday = DateTime(viewYear, viewMonth, 1).weekday % 7; // Sun = 0
        return ErpFormDialog(
          title: 'Select Date',
          saving: false,
          saveLabel: 'OK',
          onSave: () => Navigator.pop(ctx, selected),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: AppDropdown<int>(
                      hint: 'Month',
                      icon: Icons.calendar_month_rounded,
                      value: viewMonth,
                      showSearch: false,
                      minPanelWidth: 160,
                      items: List.generate(
                        12,
                        (i) => AppDropdownItem<int>(value: i + 1, label: months[i]),
                      ),
                      onChanged: (m) => setD(() => viewMonth = m ?? viewMonth),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AppDropdown<int>(
                      hint: 'Year',
                      icon: Icons.date_range_rounded,
                      value: years.contains(viewYear) ? viewYear : years.first,
                      showSearch: false,
                      minPanelWidth: 120,
                      items: years
                          .map((y) => AppDropdownItem<int>(value: y, label: '$y'))
                          .toList(),
                      onChanged: (y) => setD(() => viewYear = y ?? viewYear),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: const ['S', 'M', 'T', 'W', 'T', 'F', 'S']
                    .map((d) => SizedBox(
                  width: 36,
                  child: Center(
                    child: Text(d,
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                  ),
                ))
                    .toList(),
              ),
              const SizedBox(height: 6),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: firstWeekday + daysInMonth,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  mainAxisSpacing: 4,
                  crossAxisSpacing: 4,
                ),
                itemBuilder: (_, idx) {
                  if (idx < firstWeekday) return const SizedBox.shrink();
                  final day = idx - firstWeekday + 1;
                  final date = DateTime(viewYear, viewMonth, day);
                  final disabled = date.isBefore(DateUtils.dateOnly(firstDate)) ||
                      date.isAfter(DateUtils.dateOnly(lastDate));
                  final isSel = DateUtils.isSameDay(date, selected);
                  return InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: disabled ? null : () => setD(() => selected = date),
                    child: Container(
                      decoration: BoxDecoration(
                        color: isSel ? const Color(0xFF0F9D6E) : null,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '$day',
                        style: TextStyle(
                          fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
                          color: disabled
                              ? const Color(0xFFCBD5E1)
                              : (isSel ? Colors.white : const Color(0xFF0F172A)),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
    ),
  );
}
