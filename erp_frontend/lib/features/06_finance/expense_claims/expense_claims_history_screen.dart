import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/network/api_client.dart';
import 'expense_claims_shared.dart';

class ExpenseClaimsHistoryScreen extends StatefulWidget {
  const ExpenseClaimsHistoryScreen({super.key});

  @override
  State<ExpenseClaimsHistoryScreen> createState() =>
      _ExpenseClaimsHistoryScreenState();
}

class _ExpenseClaimsHistoryScreenState
    extends State<ExpenseClaimsHistoryScreen> {
  bool _loading = true;
  List<dynamic> _claims = [];
  int _month = DateTime.now().month;
  int _year = DateTime.now().year;
  bool _allMonths = false;
  String _statusFilter = 'ALL';
  String _search = '';

  @override
  void initState() {
    super.initState();
    _loadClaims();
  }

  Future<void> _loadClaims() async {
    setState(() => _loading = true);
    try {
      final parts = <String>[];
      final dateQ = buildExpenseMonthRangeQuery(
        month: _month,
        year: _year,
        allMonths: _allMonths,
      );
      if (dateQ.isNotEmpty) parts.add(dateQ);
      if (_statusFilter != 'ALL') parts.add('status=$_statusFilter');
      final url = parts.isEmpty
          ? '${ApiClient.apiHost}/api/expense-claims'
          : '${ApiClient.apiHost}/api/expense-claims?${parts.join('&')}';

      final res = await ApiClient.get(Uri.parse(url));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        if (body['success'] == true && mounted) {
          setState(() => _claims = (body['data'] as List?) ?? []);
        }
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.trim().toLowerCase();
    final filtered = _claims.where((c) {
      if (q.isEmpty) return true;
      final emp = '${c['full_name'] ?? ''}'.toLowerCase();
      final code = '${c['emp_code'] ?? ''}'.toLowerCase();
      final cat = '${c['category_name'] ?? ''}'.toLowerCase();
      final desc = '${c['description'] ?? ''}'.toLowerCase();
      return emp.contains(q) || code.contains(q) || cat.contains(q) || desc.contains(q);
    }).toList();

    double totalAmount = 0;
    for (final c in filtered) {
      totalAmount += double.tryParse('${c['amount'] ?? 0}') ?? 0;
    }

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
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Expense Claims History',
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Month-wise reimbursement audit & payroll settlement status',
                        style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDFF3EA),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${filtered.length} Claims · ₹${totalAmount.toStringAsFixed(0)}',
                      style: const TextStyle(
                        color: Color(0xFF059669),
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ExpenseMonthFilterBar(
                    month: _month,
                    year: _year,
                    allMonths: _allMonths,
                    onMonthChanged: (m) {
                      setState(() => _month = m);
                      _loadClaims();
                    },
                    onYearChanged: (y) {
                      setState(() => _year = y);
                      _loadClaims();
                    },
                    onAllMonthsChanged: (v) {
                      setState(() => _allMonths = v);
                      _loadClaims();
                    },
                  ),
                  SizedBox(
                    width: 240,
                    height: 38,
                    child: TextField(
                      onChanged: (v) => setState(() => _search = v),
                      decoration: InputDecoration(
                        hintText: 'Search employee, category...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                      ),
                    ),
                  ),
                  for (final s in const ['ALL', 'PENDING', 'APPROVED', 'REJECTED', 'PAID'])
                    ChoiceChip(
                      label: Text(s),
                      selected: _statusFilter == s,
                      onSelected: (_) {
                        setState(() => _statusFilter = s);
                        _loadClaims();
                      },
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : filtered.isEmpty
                        ? const Center(child: Text('No expense claims found.'))
                        : Container(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: LayoutBuilder(
                              builder: (context, constraints) => SingleChildScrollView(
                                scrollDirection: Axis.vertical,
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(minWidth: constraints.maxWidth),
                                    child: DataTable(
                                      headingRowHeight: 42,
                                      columns: const [
                                        DataColumn(label: Text('DATE')),
                                        DataColumn(label: Text('EMPLOYEE')),
                                        DataColumn(label: Text('CATEGORY')),
                                        DataColumn(label: Text('DESCRIPTION')),
                                        DataColumn(label: Text('STATUS')),
                                        DataColumn(label: Text('PAYROLL RUN')),
                                        DataColumn(label: Text('BILL')),
                                        DataColumn(label: Text('AMOUNT'), numeric: true),
                                      ],
                                      rows: filtered.map((c) {
                                        final claimId = int.tryParse('${c['claim_id'] ?? ''}');
                                        final attName = (c['attachment_name'] ?? '').toString();
                                        return DataRow(
                                          cells: [
                                            DataCell(Text('${c['expense_date'] ?? '-'}')),
                                            DataCell(Text('${c['full_name'] ?? '-'} (${c['emp_code'] ?? '-'})')),
                                            DataCell(Text('${c['category_name'] ?? '-'}')),
                                            DataCell(
                                              ConstrainedBox(
                                                constraints: const BoxConstraints(maxWidth: 220),
                                                child: Text(
                                                  '${c['description'] ?? '-'}',
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                            ),
                                            DataCell(expenseStatusBadge('${c['status'] ?? 'PENDING'}')),
                                            DataCell(Text('${c['run_code'] ?? '-'}')),
                                            DataCell(
                                              claimId != null && attName.isNotEmpty
                                                  ? IconButton(
                                                      tooltip: 'View Bill ($attName)',
                                                      icon: const Icon(Icons.receipt_long_outlined, size: 18, color: Color(0xFF0284C7)),
                                                      onPressed: () => viewExpenseClaimBill(context, claimId, attName),
                                                    )
                                                  : const Text('-'),
                                            ),
                                            DataCell(
                                              Text(
                                                '₹${c['amount'] ?? 0}',
                                                style: const TextStyle(fontWeight: FontWeight.w700),
                                              ),
                                            ),
                                          ],
                                        );
                                      }).toList(),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
