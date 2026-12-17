import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/session_manager.dart';
import '../../../core/widgets/erp_form_dialog.dart';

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

  static const _systemCodes = {
    '1001', '1002', '1100', '1150', '1200', '2001',
    '2100', '2110', '2120', '2130', '2140', '2200',
    '3001', '4001', '5001', '5004',
  };

  Future<void> _showAccountDialog({Map<String, dynamic>? existing}) async {
    final isEdit = existing != null;
    final codeCtrl = TextEditingController(text: '${existing?['account_code'] ?? ''}');
    final nameCtrl = TextEditingController(text: '${existing?['account_name'] ?? ''}');
    final subCtrl = TextEditingController(text: '${existing?['sub_group'] ?? ''}');
    String selectedType = '${existing?['account_type'] ?? 'Expense'}';
    bool isActive = existing == null ||
        existing['is_active'] == null ||
        existing['is_active'] == 1 ||
        existing['is_active'] == true;
    final isSystem = isEdit && _systemCodes.contains('${existing['account_code']}');
    bool saving = false;

    await showDialog(
      context: context,
      barrierColor: const Color(0x730F172A),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => ErpFormDialog(
          title: isEdit ? 'Edit Account (${existing['account_code']})' : 'New Account',
          saving: saving,
          onSave: () async {
            final code = codeCtrl.text.trim();
            final name = nameCtrl.text.trim();
            final sub = subCtrl.text.trim();
            if ((!isEdit && code.isEmpty) || name.isEmpty) return;
            setD(() => saving = true);
            try {
              final res = isEdit
                  ? await ApiClient.put(
                Uri.parse('${ApiClient.apiHost}/api/finance/accounts/${existing['account_id']}'),
                body: jsonEncode({
                  'account_name': name,
                  'sub_group': sub.isEmpty ? 'General' : sub,
                  'is_active': isActive ? 1 : 0,
                }),
              )
                  : await ApiClient.post(
                Uri.parse('${ApiClient.apiHost}/api/finance/accounts'),
                body: jsonEncode({
                  'account_code': code,
                  'account_name': name,
                  'account_type': selectedType,
                  'sub_group': sub.isEmpty ? 'General' : sub,
                }),
              );
              final body = jsonDecode(res.body);
              if (!ctx.mounted) return;
              if (res.statusCode == 200 || res.statusCode == 201) {
                Navigator.pop(ctx);
                _loadAccounts();
              } else {
                setD(() => saving = false);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(body['message'] ?? 'Failed'), backgroundColor: Colors.red),
                );
              }
            } catch (e) {
              if (ctx.mounted) setD(() => saving = false);
            }
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              erpFieldLabel('Account Code *'),
              TextField(controller: codeCtrl, enabled: !isEdit, decoration: erpFieldDeco('e.g. 5015')),
              const SizedBox(height: 14),
              erpFieldLabel('Account Type *'),
              DropdownButtonFormField<String>(
                value: selectedType,
                isExpanded: true,
                decoration: erpFieldDeco('Select type'),
                items: _groups.map((g) => DropdownMenuItem(value: g.type, child: Text(g.type))).toList(),
                onChanged: isEdit ? null : (v) => setD(() => selectedType = v ?? 'Expense'),
              ),
              const SizedBox(height: 14),
              erpFieldLabel('Account Name *'),
              TextField(controller: nameCtrl, decoration: erpFieldDeco('e.g. Travel & Conveyance')),
              const SizedBox(height: 14),
              erpFieldLabel('Sub Group'),
              TextField(controller: subCtrl, decoration: erpFieldDeco('e.g. Operating Expense')),
              if (isEdit) ...[
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Active', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  subtitle: isSystem
                      ? const Text('System account cannot be deactivated', style: TextStyle(fontSize: 12))
                      : null,
                  value: isActive,
                  onChanged: isSystem ? null : (v) => setD(() => isActive = v),
                ),
              ],
            ],
          ),
        ),
      ),
    );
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
                      onPressed: () => _showAccountDialog(),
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
                                              ? (_) => _showAccountDialog(existing: Map<String, dynamic>.from(acc as Map))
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