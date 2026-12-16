import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../../core/network/api_client.dart';
import 'expense_claims_shared.dart';

class MyExpenseClaimsScreen extends StatefulWidget {
  const MyExpenseClaimsScreen({super.key});

  @override
  State<MyExpenseClaimsScreen> createState() => _MyExpenseClaimsScreenState();
}

class _MyExpenseClaimsScreenState extends State<MyExpenseClaimsScreen> {
  bool _loading = true;
  List<dynamic> _claims = [];
  List<dynamic> _categories = [];

  int _month = DateTime.now().month;
  int _year = DateTime.now().year;
  bool _allMonths = false;
  String _statusFilter = 'ALL';

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    try {
      final q = buildExpenseMonthRangeQuery(
        month: _month,
        year: _year,
        allMonths: _allMonths,
      );
      final mineUrl = q.isEmpty
          ? '${ApiClient.apiHost}/api/expense-claims/mine'
          : '${ApiClient.apiHost}/api/expense-claims/mine?$q';
      final res = await Future.wait([
        ApiClient.get(Uri.parse(mineUrl)),
        ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/expense-claims/categories')),
      ]);
      if (res[0].statusCode == 200) {
        final b0 = jsonDecode(res[0].body);
        if (b0['success'] == true) _claims = (b0['data'] as List?) ?? [];
      }
      if (res[1].statusCode == 200) {
        final b1 = jsonDecode(res[1].body);
        if (b1['success'] == true) _categories = (b1['data'] as List?) ?? [];
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _uploadBill(int claimId, PlatformFile file) async {
    if (file.bytes == null && file.path == null) return;
    final req = http.MultipartRequest(
      'POST',
      Uri.parse('${ApiClient.apiHost}/api/expense-claims/$claimId/attachment'),
    );
    final headers = await ApiClient.getHeaders();
    headers.remove('Content-Type');
    req.headers.addAll(headers);
    if (file.bytes != null) {
      req.files.add(http.MultipartFile.fromBytes('file', file.bytes!, filename: file.name));
    } else if (file.path != null) {
      req.files.add(await http.MultipartFile.fromPath('file', file.path!, filename: file.name));
    }
    await req.send();
  }

  Future<void> _openCreateDialog() async {
    if (_categories.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No expense categories available.')),
      );
      return;
    }
    int? selectedCatId = int.tryParse('${_categories.first['account_id']}');
    DateTime pickedDate = DateTime.now();
    final amountCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    PlatformFile? pickedBill;
    bool saving = false;
    bool showErrors = false;

    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: c, width: w),
    );

    await showDialog(
      context: context,
      barrierColor: const Color(0x730F172A),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Dialog(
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
                  // Header with title and close button
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 8, 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'New Claim',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 20, color: Color(0xFF64748B)),
                          onPressed: saving ? null : () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: const Color(0xFFE2E8F0).withValues(alpha: 1)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Category
                        Text(
                          'Category *',
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                        ),
                        const SizedBox(height: 6),
                        DropdownButtonFormField<int>(
                          initialValue: selectedCatId,
                          isExpanded: true,
                          decoration: InputDecoration(
                            hintText: 'Select category',
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                            border: border(showErrors && selectedCatId == null
                                ? const Color(0xFFDC2626)
                                : const Color(0xFFCBD5E1)),
                            enabledBorder: border(showErrors && selectedCatId == null
                                ? const Color(0xFFDC2626)
                                : const Color(0xFFCBD5E1)),
                            focusedBorder: border(const Color(0xFF2563EB), 1.6),
                          ),
                          items: _categories
                              .map((c) => DropdownMenuItem<int>(
                            value: int.tryParse('${c['account_id']}'),
                            child: Text('${c['account_name'] ?? ''}'),
                          ))
                              .toList(),
                          onChanged: (v) => setD(() => selectedCatId = v),
                        ),
                        if (showErrors && selectedCatId == null)
                          const Padding(
                            padding: EdgeInsets.only(top: 4),
                            child: Text('Please select a category.',
                                style: TextStyle(color: Color(0xFFDC2626), fontSize: 12)),
                          ),
                        const SizedBox(height: 14),
                        // Amount + Bill Date in one row
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Amount (Rs.) *',
                                      style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF334155))),
                                  const SizedBox(height: 6),
                                  TextField(
                                    controller: amountCtrl,
                                    keyboardType:
                                    const TextInputType.numberWithOptions(decimal: true),
                                    decoration: InputDecoration(
                                      hintText: '0.00',
                                      contentPadding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 12),
                                      border: border(const Color(0xFFCBD5E1)),
                                      enabledBorder: border(const Color(0xFFCBD5E1)),
                                      focusedBorder: border(const Color(0xFF2563EB), 1.6),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Bill Date *',
                                      style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF334155))),
                                  const SizedBox(height: 6),
                                  InkWell(
                                    onTap: () async {
                                      final d = await showDatePicker(
                                        context: ctx,
                                        initialDate: pickedDate,
                                        firstDate: DateTime(2023),
                                        lastDate: DateTime.now(),
                                      );
                                      if (d != null) setD(() => pickedDate = d);
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 14),
                                      decoration: BoxDecoration(
                                        border: Border.all(color: const Color(0xFFCBD5E1)),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Expanded(
                                            child: Text(
                                              pickedDate.toIso8601String().split('T')[0],
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(fontSize: 14),
                                            ),
                                          ),
                                          const Icon(Icons.calendar_today_outlined,
                                              size: 16, color: Color(0xFF64748B)),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        // Description
                        const Text('Description *',
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF334155))),
                        const SizedBox(height: 6),
                        TextField(
                          controller: descCtrl,
                          maxLines: 2,
                          decoration: InputDecoration(
                            hintText: 'What was this expense for?',
                            contentPadding:
                            const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                            border: border(const Color(0xFFCBD5E1)),
                            enabledBorder: border(const Color(0xFFCBD5E1)),
                            focusedBorder: border(const Color(0xFF2563EB), 1.6),
                          ),
                        ),
                        const SizedBox(height: 14),
                        // Dashed-style upload box
                        const Text('Bill / Receipt',
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF334155))),
                        const SizedBox(height: 6),
                        InkWell(
                          onTap: () async {
                            final picked = await FilePicker.platform.pickFiles(
                              withData: true,
                              type: FileType.custom,
                              allowedExtensions: ['jpg', 'jpeg', 'png', 'pdf'],
                            );
                            if (picked != null && picked.files.isNotEmpty) {
                              setD(() => pickedBill = picked.files.first);
                            }
                          },
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(0xFF94A3B8),
                                style: BorderStyle.solid,
                              ),
                            ),
                            child: Column(
                              children: [
                                Icon(
                                  pickedBill == null
                                      ? Icons.upload_file_outlined
                                      : Icons.check_circle_outline,
                                  size: 20,
                                  color: pickedBill == null
                                      ? const Color(0xFF475569)
                                      : const Color(0xFF059669),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  pickedBill == null
                                      ? 'Tap to attach bill (photo or PDF)'
                                      : 'Attached: ${pickedBill!.name}',
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 13, color: Color(0xFF475569)),
                                ),
                                const SizedBox(height: 2),
                                const Text('Optional, max 5 MB',
                                    style: TextStyle(
                                        fontSize: 11, color: Color(0xFF94A3B8))),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 24, color: const Color(0xFFE2E8F0)),
                  // Footer buttons
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        OutlinedButton(
                          onPressed: saving ? null : () => Navigator.pop(ctx),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF334155),
                            side: const BorderSide(color: Color(0xFFCBD5E1)),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10)),
                            padding:
                            const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                          ),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 10),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF2563EB),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10)),
                            padding:
                            const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                          ),
                          onPressed: saving
                              ? null
                              : () async {
                            final amt =
                                double.tryParse(amountCtrl.text.trim()) ?? 0;
                            if (selectedCatId == null ||
                                amt <= 0 ||
                                descCtrl.text.trim().isEmpty) {
                              setD(() => showErrors = true);
                              return;
                            }
                            setD(() => saving = true);
                            final res = await ApiClient.post(
                              Uri.parse('${ApiClient.apiHost}/api/expense-claims'),
                              body: jsonEncode({
                                'expense_date':
                                pickedDate.toIso8601String().split('T')[0],
                                'expense_account_id': selectedCatId,
                                'amount': amt,
                                'description': descCtrl.text.trim(),
                              }),
                            );
                            if (res.statusCode == 201) {
                              final body = jsonDecode(res.body);
                              final newId = int.tryParse(
                                  '${body['claim_id'] ?? body['data']?['claim_id'] ?? ''}');
                              if (newId != null && pickedBill != null) {
                                try {
                                  await _uploadBill(newId, pickedBill!);
                                } catch (_) {}
                              }
                              if (ctx.mounted) Navigator.pop(ctx);
                              _loadData();
                            } else {
                              setD(() => saving = false);
                            }
                          },
                          child: Text(saving ? 'Submitting...' : 'Submit Claim'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
  @override
  Widget build(BuildContext context) {
    final visible = _claims.where((c) {
      if (_statusFilter == 'ALL') return true;
      return '${c['status'] ?? ''}'.toUpperCase() == _statusFilter;
    }).toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'My Expense Claims',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _openCreateDialog,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('New Claim'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ExpenseMonthFilterBar(
                    month: _month,
                    year: _year,
                    allMonths: _allMonths,
                    onMonthChanged: (m) {
                      setState(() => _month = m);
                      _loadData();
                    },
                    onYearChanged: (y) {
                      setState(() => _year = y);
                      _loadData();
                    },
                    onAllMonthsChanged: (v) {
                      setState(() => _allMonths = v);
                      _loadData();
                    },
                  ),
                  for (final s in const ['ALL', 'PENDING', 'APPROVED', 'REJECTED', 'PAID'])
                    ChoiceChip(
                      label: Text(s),
                      selected: _statusFilter == s,
                      onSelected: (_) => setState(() => _statusFilter = s),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : visible.isEmpty
                        ? const Center(child: Text('No expense claims found for selected filter.'))
                        : ListView.separated(
                            itemCount: visible.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 10),
                            itemBuilder: (_, i) {
                              final c = visible[i];
                              final claimId = int.tryParse('${c['claim_id'] ?? ''}');
                              final attName = (c['attachment_name'] ?? '').toString();
                              final rejectReason = (c['reject_reason'] ?? '').toString().trim();
                              final runCode = (c['run_code'] ?? '').toString().trim();
                              return Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: const Color(0xFFE2E8F0)),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${c['description'] ?? ''}',
                                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            '${c['category_name'] ?? ''} · ${c['expense_date'] ?? ''}${runCode.isNotEmpty ? ' · Paid in $runCode' : ''}',
                                            style: const TextStyle(color: Color(0xFF64748B), fontSize: 12.5),
                                          ),
                                          if (rejectReason.isNotEmpty) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                              'Rejected reason: $rejectReason',
                                              style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    if (claimId != null && attName.isNotEmpty)
                                      IconButton(
                                        tooltip: 'View Bill ($attName)',
                                        onPressed: () => viewExpenseClaimBill(context, claimId, attName),
                                        icon: const Icon(Icons.receipt_long_outlined, color: Color(0xFF0284C7)),
                                      ),
                                    const SizedBox(width: 6),
                                    expenseStatusBadge('${c['status'] ?? 'PENDING'}'),
                                    const SizedBox(width: 12),
                                    Text(
                                      '₹${c['amount'] ?? 0}',
                                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
