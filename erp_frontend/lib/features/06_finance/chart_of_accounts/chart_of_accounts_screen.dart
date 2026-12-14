import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/session_manager.dart';

class ChartOfAccountsScreen extends StatefulWidget {
  const ChartOfAccountsScreen({super.key});

  @override
  State<ChartOfAccountsScreen> createState() => _ChartOfAccountsScreenState();
}

class _ChartOfAccountsScreenState extends State<ChartOfAccountsScreen> {
  static const _groups = [
    (type: 'Asset', hint: 'Increases on Debit'),
    (type: 'Liability', hint: 'Increases on Credit'),
    (type: 'Equity', hint: 'Increases on Credit'),
    (type: 'Income', hint: 'Increases on Credit'),
    (type: 'Expense', hint: 'Increases on Debit'),
  ];

  bool _loading = true;
  bool _canManage = false;
  List<dynamic> _accounts = [];

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final session = await SessionManager.getUserSession();
    final role = (session['role'] ?? '').toString().toLowerCase();
    final canManage = role == 'super admin' ||
        role == 'admin' ||
        await SessionManager.hasPermission('finance_manage_accounts');
    if (mounted) setState(() => _canManage = canManage);
    await _loadAccounts();
  }

  Future<void> _loadAccounts() async {
    setState(() => _loading = true);
    try {
      final res = await ApiClient.get(
        Uri.parse('${ApiClient.apiHost}/api/finance/accounts'),
      );
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        if (body['success'] == true && mounted) {
          setState(() => _accounts = (body['data'] as List?) ?? []);
        }
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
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
                    'Chart of Accounts',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                  ),
                  if (_canManage)
                    ElevatedButton.icon(
                      onPressed: () {
                        // Step 2 me yahan New Account dialog banayenge
                      },
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('New Account'),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : ListView(
                  children: _groups.map((g) {
                    final items = _accounts
                        .where((a) => a['account_type'] == g.type)
                        .toList();

                    return Card(
                      margin: const EdgeInsets.only(bottom: 16),
                      color: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '${g.type} (${items.length})',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 15,
                                  ),
                                ),
                                Text(
                                  g.hint,
                                  style: const TextStyle(
                                    color: Color(0xFF64748B),
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          if (items.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(16),
                              child: Text(
                                'No accounts in this group.',
                                style: TextStyle(color: Color(0xFF64748B)),
                              ),
                            )
                          else
                            LayoutBuilder(
                              builder: (context, constraints) {
                                return SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      minWidth: constraints.maxWidth,
                                    ),
                                    child: DataTable(
                                      showCheckboxColumn: false,
                                      headingRowHeight: 40,
                                      columns: const [
                                        DataColumn(label: Text('CODE')),
                                        DataColumn(label: Text('ACCOUNT NAME')),
                                        DataColumn(label: Text('SUB GROUP')),
                                        DataColumn(label: Text('STATUS')),
                                        DataColumn(label: Text('BALANCE'), numeric: true),
                                      ],
                                      rows: items.map((acc) {
                                        final isActive = acc['is_active'] == null ||
                                            acc['is_active'] == 1 ||
                                            acc['is_active'] == true;
                                        return DataRow(
                                          onSelectChanged: _canManage
                                              ? (_) {
                                            // Step 3 me yahan Edit dialog open karenge
                                          }
                                              : null,
                                          cells: [
                                            DataCell(Text('${acc['account_code'] ?? ''}')),
                                            DataCell(Text('${acc['account_name'] ?? ''}')),
                                            DataCell(Text('${acc['sub_group'] ?? '-'}')),
                                            DataCell(
                                              Text(
                                                isActive ? 'Active' : 'Inactive',
                                                style: TextStyle(
                                                  color: isActive
                                                      ? const Color(0xFF059669)
                                                      : const Color(0xFFDC2626),
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                            DataCell(Text('₹${acc['current_balance'] ?? 0}')),
                                          ],
                                        );
                                      }).toList(),
                                    ),
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                    );
                  }).toList(),
                )
              ),
            ],
          ),
        ),
      ),
    );
  }
}