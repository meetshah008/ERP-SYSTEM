import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/network/api_client.dart';

class SalaryComponentsScreen extends StatefulWidget {
  const SalaryComponentsScreen({super.key});

  @override
  State<SalaryComponentsScreen> createState() => _SalaryComponentsScreenState();
}

class _SalaryComponentsScreenState extends State<SalaryComponentsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  bool _loading = true;
  String? _error;
  List<dynamic> _components = [];
  Map<String, dynamic> _rules = {};


  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _loadComponents();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  double _num(dynamic v) => double.tryParse('${v ?? 0}') ?? 0.0;

  void _msg(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _loadComponents() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final responses = await Future.wait([
        ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/payroll/components?scope=company&include_inactive=1')),
        ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/payroll/rules')),
      ]);
      final compRes = responses[0];
      final rulesRes = responses[1];
      final body = jsonDecode(compRes.body);
      Map<String, dynamic> rulesData = _rules;
      if (rulesRes.statusCode == 200) {
        final rulesBody = jsonDecode(rulesRes.body);
        if (rulesBody['success'] == true && rulesBody['data'] is Map) {
          rulesData = Map<String, dynamic>.from(rulesBody['data'] as Map);
        }
      }
      if (compRes.statusCode == 200 && body['success'] == true) {
        if (!mounted) return;
        setState(() {
          _components = body['data'] ?? [];
          _rules = rulesData;
          _loading = false;
        });
      } else {
        throw Exception(body['message'] ?? 'Failed to load components');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _showComponentDialog({dynamic existing, String? initialType}) async {
    final nameCtrl = TextEditingController(text: '${existing?['name'] ?? ''}');
    final codeCtrl = TextEditingController(text: '${existing?['code'] ?? ''}');
    final valCtrl = TextEditingController(text: '${existing?['default_value'] ?? 0}');
    String compType = existing?['component_type'] ?? initialType ?? 'EARNING';
    String calcMode = existing?['calc_mode'] ?? 'FIXED';
    bool isTaxable = (existing?['is_taxable'] ?? 1) == 1;
    bool isActive = (existing?['is_active'] ?? 1) == 1;
    bool saving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(existing == null ? 'Add Salary Component' : 'Edit Salary Component'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Component Name (e.g. Basic Salary)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: codeCtrl,
                    enabled: existing == null,
                    decoration: const InputDecoration(
                      labelText: 'Component Code (e.g. BASIC)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text('Component Type', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  RadioGroup<String>(
                    groupValue: compType,
                    onChanged: (v) {
                      if (v != null) setS(() => compType = v);
                    },
                    child: const Column(
                      children: [
                        RadioListTile<String>(
                          dense: true,
                          value: 'EARNING',
                          title: Text('Earning — Added to salary'),
                        ),
                        RadioListTile<String>(
                          dense: true,
                          value: 'DEDUCTION',
                          title: Text('Deduction — Deducted from salary'),
                        ),

                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: calcMode,
                    decoration: const InputDecoration(
                      labelText: 'Calculation Type',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'FIXED', child: Text('Fixed Amount (₹)')),
                      DropdownMenuItem(value: 'PERCENT_OF_BASIC', child: Text('Percentage of Basic (%)')),
                    ],
                    onChanged: (v) => setS(() => calcMode = v ?? 'FIXED'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: valCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: calcMode == 'FIXED' ? 'Default Amount (₹)' : 'Default Percentage (%)',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 6),
                  CheckboxListTile(
                    dense: true,
                    title: const Text('Taxable Component'),
                    value: isTaxable,
                    onChanged: (v) => setS(() => isTaxable = v ?? true),
                  ),
                  SwitchListTile(
                    dense: true,
                    title: const Text('Active'),
                    value: isActive,
                    onChanged: (v) => setS(() => isActive = v),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0F766E),
                foregroundColor: Colors.white,
              ),
              onPressed: saving
                  ? null
                  : () async {
                final cleanName = nameCtrl.text.trim();
                final cleanCode = codeCtrl.text.trim().toUpperCase();
                final parsedVal = double.tryParse(valCtrl.text.trim());
                if (cleanName.isEmpty) {
                  _msg('Component Name is required.');
                  return;
                }
                if (cleanCode.isEmpty) {
                  _msg('Component Code is required.');
                  return;
                }
                if (parsedVal == null || parsedVal < 0) {
                  _msg('Amount / Percentage cannot be negative.');
                  return;
                }
                setS(() => saving = true);
                try {
                  final res = await ApiClient.post(
                    Uri.parse('${ApiClient.apiHost}/api/payroll/components'),
                    body: jsonEncode({
                      if (existing != null) 'component_id': existing['component_id'],
                      'name': cleanName,
                      'code': cleanCode,
                      'component_type': compType,
                      'calc_mode': calcMode,
                      'default_value': parsedVal,
                      'is_taxable': isTaxable,
                      'is_active': isActive,
                    }),
                  );
                  final body = jsonDecode(res.body);
                  if ((res.statusCode == 200 || res.statusCode == 201) && body['success'] == true) {
                    if (ctx.mounted) Navigator.pop(ctx);
                    _msg(body['message'] ?? 'Component saved!');
                    await _loadComponents();
                  } else {
                    throw Exception(body['message'] ?? 'Failed to save component');
                  }
                } catch (e) {
                  setS(() => saving = false);
                  _msg(e.toString().replaceFirst('Exception: ', ''));
                }
              },
              child: Text(saving ? 'Saving...' : 'Save Component'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteComponent(dynamic c) async {
    final isActive = c['is_active'] == null || c['is_active'] == 1 || c['is_active'] == true;
    final actionLabel = isActive ? 'Deactivate' : 'Reactivate';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$actionLabel Component?'),
        content: Text(
          isActive
              ? 'Deactivate "${c['name']}"? It can be reactivated anytime.'
              : 'Reactivate "${c['name']}" so it becomes active again?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: isActive ? const Color(0xFFD97706) : const Color(0xFF059669),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(actionLabel),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final res = await ApiClient.delete(
        Uri.parse('${ApiClient.apiHost}/api/payroll/components/${c['component_id']}'),
      );
      final body = jsonDecode(res.body);
      if (res.statusCode == 200 && body['success'] == true) {
        _msg(body['message'] ?? 'Component updated.');
        await _loadComponents();
      } else {
        throw Exception(body['message'] ?? 'Failed to delete component');
      }
    } catch (e) {
      _msg(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  List<Map<String, dynamic>> _buildReadOnlyRuleItems() {
    if (_rules.isEmpty) return const [];
    return [
      {
        'is_read_only_rule': true,
        'name': 'Provident Fund (PF)',
        'code': 'PF_RULE',
        'component_type': 'STATUTORY',
        'calc_label': '% of Basic (Ceiling ₹${_num(_rules['pf_wage_ceiling'] ?? 15000).toStringAsFixed(0)})',
        'value_label': '${_num(_rules['pf_employee_rate'] ?? 12)}% EE / ${_num(_rules['pf_employer_rate'] ?? 12)}% ER',
        'is_active': _rules['pf_enabled'] == 1 ? 1 : 0,
      },
      {
        'is_read_only_rule': true,
        'name': 'Employee State Insurance (ESI)',
        'code': 'ESI_RULE',
        'component_type': 'STATUTORY',
        'calc_label': '% of Gross (Ceiling ₹${_num(_rules['esi_wage_ceiling'] ?? 21000).toStringAsFixed(0)})',
        'value_label': '${_num(_rules['esi_employee_rate'] ?? 0.75)}% EE / ${_num(_rules['esi_employer_rate'] ?? 3.25)}% ER',
        'is_active': _rules['esi_enabled'] == 1 ? 1 : 0,
      },
      {
        'is_read_only_rule': true,
        'name': 'Professional Tax (PT)',
        'code': 'PT_SLAB',
        'component_type': 'STATUTORY',
        'calc_label': 'Slab Based (Monthly Gross)',
        'value_label': 'Configured Slabs',
        'is_active': _rules['pt_enabled'] == 1 ? 1 : 0,
      },
      {
        'is_read_only_rule': true,
        'name': 'TDS (Income Tax)',
        'code': 'TDS_RULE',
        'component_type': 'STATUTORY',
        'calc_label': '${_rules['tds_mode'] ?? 'SLAB'}',
        'value_label': '${_num(_rules['tds_default_rate'] ?? 0)}%',
        'is_active': _rules['tds_enabled'] == 1 ? 1 : 0,
      },
      {
        'is_read_only_rule': true,
        'name': 'Gratuity Rules',
        'code': 'GRATUITY_RULE',
        'component_type': 'BENEFIT',
        'calc_label': '% of Basic (${_rules['gratuity_min_years'] ?? 5}+ Years)',
        'value_label': '${_num(_rules['gratuity_rate'] ?? 4.81)}%',
        'is_active': _rules['gratuity_enabled'] == 1 ? 1 : 0,
      },
      {
        'is_read_only_rule': true,
        'name': 'Applicable Minimum Wage',
        'code': 'MIN_WAGE',
        'component_type': 'COMPLIANCE',
        'calc_label': 'Monthly Wage Floor',
        'value_label': '₹${_num(_rules['min_wage_amount'] ?? 0).toStringAsFixed(0)}',
        'is_active': _rules['min_wage_enabled'] == 1 ? 1 : 0,
      },
      {
        'is_read_only_rule': true,
        'name': 'Statutory Bonus Rules',
        'code': 'STAT_BONUS',
        'component_type': 'BENEFIT',
        'calc_label': '% of Wage (Ceiling ₹${_num(_rules['statutory_bonus_ceiling'] ?? 21000).toStringAsFixed(0)})',
        'value_label': '${_num(_rules['statutory_bonus_rate'] ?? 8.33)}%',
        'is_active': _rules['statutory_bonus_enabled'] == 1 ? 1 : 0,
      },
    ];
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 700;
    final earnings = _components.where((c) => c['component_type'] == 'EARNING').toList();
    final deductions = _components.where((c) => c['component_type'] != 'EARNING').toList();
    final combinedDeductions = [...deductions, ..._buildReadOnlyRuleItems()];

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0.5,
        title: Text(
          'Salary Components',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: isMobile ? 17 : null,
          ),
        ),
        actions: [
          Padding(
            padding: EdgeInsets.only(right: isMobile ? 12 : 16),
            child: PopupMenuButton<String>(
              onSelected: (type) => _showComponentDialog(initialType: type),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'EARNING', child: Text('Earning')),
                PopupMenuItem(value: 'DEDUCTION', child: Text('Deduction')),
              ],
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: isMobile ? 12 : 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F766E),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.add, color: Colors.white, size: 18),
                    const SizedBox(width: 4),
                    Text(
                      isMobile ? 'Add' : 'Add Component',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(width: 2),
                    const Icon(Icons.arrow_drop_down, color: Colors.white, size: 18),
                  ],
                ),
              ),
            ),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: isMobile,
          tabAlignment: isMobile ? TabAlignment.start : null,
          labelColor: const Color(0xFF0F766E),
          unselectedLabelColor: const Color(0xFF64748B),
          indicatorColor: const Color(0xFF0F766E),
          tabs: [
            Tab(text: 'Earnings (${earnings.length})'),
            Tab(text: 'Benefits & Deductions (${combinedDeductions.length})'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: Colors.red)),
            const SizedBox(height: 8),
            ElevatedButton(onPressed: _loadComponents, child: const Text('Retry')),
          ],
        ),
      )
          : TabBarView(
        controller: _tabs,
        children: [
          isMobile ? _buildMobileCards(earnings) : _buildTable(earnings),
          isMobile ? _buildMobileCards(combinedDeductions) : _buildTable(combinedDeductions),
        ],
      ),
    );
  }

  Widget _buildMobileCards(List<dynamic> list) {
    if (list.isEmpty) {
      return const Center(child: Text('No salary components found.'));
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final c = list[index];
        final isRule = c['is_read_only_rule'] == true;
        final isFixed = c['calc_mode'] == 'FIXED';
        final valText = isRule
            ? '${c['value_label'] ?? ''}'
            : (isFixed
                ? '₹${_num(c['default_value']).toStringAsFixed(0)}'
                : '${_num(c['default_value']).toStringAsFixed(1)}%');
        final active = c['is_active'] == 1;
        final isEarning = c['component_type'] == 'EARNING';

        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFCBD5E1)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0A0F172A),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${c['name'] ?? ''}',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F766E),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '${c['code'] ?? ''}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF475569),
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: isEarning
                                    ? const Color(0xFFECFDF5)
                                    : const Color(0xFFFEF3C7),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '${c['component_type'] ?? ''}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: isEarning
                                      ? const Color(0xFF059669)
                                      : const Color(0xFFD97706),
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: active
                                    ? const Color(0xFFDCFCE7)
                                    : const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                active ? 'Active' : 'Inactive',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: active
                                      ? const Color(0xFF15803D)
                                      : const Color(0xFF64748B),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (isRule)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.lock_outline_rounded, size: 12, color: Color(0xFF64748B)),
                          SizedBox(width: 4),
                          Text('Rule', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B))),
                        ],
                      ),
                    )
                  else
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Edit',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.edit_outlined, size: 19, color: Color(0xFF475569)),
                          onPressed: () => _showComponentDialog(existing: c),
                        ),
                        IconButton(
                          tooltip: (c['is_active'] == null || c['is_active'] == 1 || c['is_active'] == true) ? 'Deactivate' : 'Reactivate',
                          visualDensity: VisualDensity.compact,
                          icon: Icon(
                            (c['is_active'] == null || c['is_active'] == 1 || c['is_active'] == true)
                                ? Icons.pause_circle_outline
                                : Icons.check_circle_outline,
                            size: 19,
                            color: (c['is_active'] == null || c['is_active'] == 1 || c['is_active'] == true)
                                ? const Color(0xFFD97706)
                                : const Color(0xFF059669),
                          ),
                          onPressed: () => _deleteComponent(c),
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'CALCULATION',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF64748B),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isRule
                                ? '${c['calc_label'] ?? ''}'
                                : (isFixed ? 'Fixed Amount' : '% of Basic'),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        const Text(
                          'AMOUNT / %',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF64748B),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          valText,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTable(List<dynamic> list) {
    if (list.isEmpty) {
      return const Center(child: Text('No salary components found.'));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: const BoxDecoration(
                  color: Color(0xFFCBD5E1),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
                  border: Border(bottom: BorderSide(color: Color(0xFFCBD5E1))),
                ),
                child: const Row(
                  children: [
                    Expanded(flex: 3, child: Text('COMPONENT NAME', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                    Expanded(flex: 2, child: Text('TYPE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                    Expanded(flex: 2, child: Text('CALCULATION', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                    Expanded(flex: 2, child: Text('AMOUNT / %', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                    Expanded(flex: 1, child: Text('STATUS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                    SizedBox(width: 104, child: Text('ACTION', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                  ],
                ),
              ),
              ...list.map((c) {
                final isRule = c['is_read_only_rule'] == true;
                final isFixed = c['calc_mode'] == 'FIXED';
                final calcText = isRule
                    ? '${c['calc_label'] ?? ''}'
                    : (isFixed ? 'Fixed Amount' : '% of Basic');
                final valText = isRule
                    ? '${c['value_label'] ?? ''}'
                    : (isFixed
                        ? '₹${_num(c['default_value']).toStringAsFixed(0)}'
                        : '${_num(c['default_value']).toStringAsFixed(1)}%');
                final active = c['is_active'] == 1;
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: Color(0xFFCBD5E1))),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${c['name']}', style: const TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF0F766E))),
                            Text('${c['code']}', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                          ],
                        ),
                      ),
                      Expanded(flex: 2, child: Text('${c['component_type']}', style: const TextStyle(fontSize: 12.5))),
                      Expanded(
                        flex: 2,
                        child: Text(calcText, style: const TextStyle(fontSize: 12.5)),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(valText, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                      ),
                      Expanded(
                        flex: 1,
                        child: Text(
                          active ? 'Active' : 'Inactive',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: active ? Colors.green.shade700 : Colors.grey,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 104,
                        child: isRule
                            ? Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.lock_outline_rounded, size: 12, color: Color(0xFF64748B)),
                                        SizedBox(width: 4),
                                        Text('Rule', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B))),
                                      ],
                                    ),
                                  ),
                                ],
                              )
                            : Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  IconButton(
                                    tooltip: 'Edit',
                                    icon: const Icon(Icons.edit_outlined, size: 18),
                                    onPressed: () => _showComponentDialog(existing: c),
                                  ),
                                  IconButton(
                                    tooltip: (c['is_active'] == null || c['is_active'] == 1 || c['is_active'] == true) ? 'Deactivate' : 'Reactivate',
                                    icon: Icon(
                                      (c['is_active'] == null || c['is_active'] == 1 || c['is_active'] == true)
                                          ? Icons.pause_circle_outline
                                          : Icons.check_circle_outline,
                                      size: 18,
                                      color: (c['is_active'] == null || c['is_active'] == 1 || c['is_active'] == true)
                                          ? const Color(0xFFD97706)
                                          : const Color(0xFF059669),
                                    ),
                                    onPressed: () => _deleteComponent(c),
                                  ),
                                ],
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
}
