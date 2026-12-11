import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/network/api_client.dart';

class SalaryRulesScreen extends StatefulWidget {
  const SalaryRulesScreen({super.key});

  @override
  State<SalaryRulesScreen> createState() => _SalaryRulesScreenState();
}

class _SalaryRulesScreenState extends State<SalaryRulesScreen> {
  bool _loading = true;
  bool _canEdit = false;
  String? _error;
  Map<String, dynamic> _rules = {};
  List<Map<String, dynamic>> _customRules = [];

  @override
  void initState() {
    super.initState();
    _loadRules();
  }

  double _num(dynamic v) => double.tryParse('${v ?? 0}') ?? 0.0;

  void _msg(String text, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        backgroundColor: isError ? Colors.red.shade700 : const Color(0xFF0F766E),
      ),
    );
  }

  Future<void> _loadRules() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiClient.get(
        Uri.parse('${ApiClient.apiHost}/api/payroll/rules'),
      );
      final body = jsonDecode(res.body);
      if (res.statusCode == 200 && body['success'] == true) {
        if (!mounted) return;
        final rawCustom = (body['custom_rules'] as List?) ?? [];
        setState(() {
          _canEdit = body['can_edit'] == true;
          _rules = Map<String, dynamic>.from(body['data'] ?? {});
          _customRules = rawCustom
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          _loading = false;
        });
      } else {
        throw Exception(body['message'] ?? 'Failed to load salary rules');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _savePayload(Map<String, dynamic> updated) async {
    final res = await ApiClient.put(
      Uri.parse('${ApiClient.apiHost}/api/payroll/rules'),
      body: jsonEncode({
        'pf_enabled': updated['pf_enabled'] == 1 || updated['pf_enabled'] == true,
        'pf_employee_rate': _num(updated['pf_employee_rate'] ?? 12),
        'pf_employer_rate': _num(updated['pf_employer_rate'] ?? 12),
        'pf_wage_ceiling': _num(updated['pf_wage_ceiling'] ?? 15000),
        'esi_enabled': updated['esi_enabled'] == 1 || updated['esi_enabled'] == true,
        'esi_employee_rate': _num(updated['esi_employee_rate'] ?? 0.75),
        'esi_employer_rate': _num(updated['esi_employer_rate'] ?? 3.25),
        'esi_wage_ceiling': _num(updated['esi_wage_ceiling'] ?? 21000),
        'pt_enabled': updated['pt_enabled'] == 1 || updated['pt_enabled'] == true,
        'pt_slabs_json': '${updated['pt_slabs_json'] ?? '[]'}',
        'tds_enabled': updated['tds_enabled'] == 1 || updated['tds_enabled'] == true,
        'tds_mode': '${updated['tds_mode'] ?? 'SLAB'}',
        'tds_default_rate': _num(updated['tds_default_rate'] ?? 0),
        'gratuity_enabled': updated['gratuity_enabled'] == 1 || updated['gratuity_enabled'] == true,
        'gratuity_rate': _num(updated['gratuity_rate'] ?? 4.81),
        'gratuity_min_years': int.tryParse('${updated['gratuity_min_years'] ?? 5}') ?? 5,
        'min_wage_enabled': updated['min_wage_enabled'] == 1 || updated['min_wage_enabled'] == true,
        'min_wage_amount': _num(updated['min_wage_amount'] ?? 0),
        'statutory_bonus_enabled': updated['statutory_bonus_enabled'] == 1 || updated['statutory_bonus_enabled'] == true,
        'statutory_bonus_rate': _num(updated['statutory_bonus_rate'] ?? 8.33),
        'statutory_bonus_ceiling': _num(updated['statutory_bonus_ceiling'] ?? 21000),
      }),
    );
    final body = jsonDecode(res.body);
    if (res.statusCode == 200 && body['success'] == true) {
      _msg(body['message'] ?? 'Salary rule updated!');
      await _loadRules();
    } else {
      throw Exception(body['message'] ?? 'Failed to update rule');
    }
  }

  Future<void> _editRule(String key) async {
    if (!_canEdit) return;
    final copy = Map<String, dynamic>.from(_rules);
    bool saving = false;

    String title = '';
    bool active = false;
    final c1 = TextEditingController();
    final c2 = TextEditingController();
    final c3 = TextEditingController();
    String l1 = '';
    String l2 = '';
    String l3 = '';
    String tdsMode = '${copy['tds_mode'] ?? 'SLAB'}';

    switch (key) {
      case 'PF':
        title = 'Edit Provident Fund (PF) Rule';
        active = copy['pf_enabled'] == 1;
        l1 = 'Employee PF Rate (%)';
        l2 = 'Employer PF Rate (%)';
        l3 = 'PF Wage Ceiling (₹)';
        c1.text = '${copy['pf_employee_rate'] ?? 12}';
        c2.text = '${copy['pf_employer_rate'] ?? 12}';
        c3.text = '${copy['pf_wage_ceiling'] ?? 15000}';
        break;
      case 'ESI':
        title = 'Edit ESI Rule';
        active = copy['esi_enabled'] == 1;
        l1 = 'Employee ESI Rate (%)';
        l2 = 'Employer ESI Rate (%)';
        l3 = 'ESI Gross Ceiling (₹)';
        c1.text = '${copy['esi_employee_rate'] ?? 0.75}';
        c2.text = '${copy['esi_employer_rate'] ?? 3.25}';
        c3.text = '${copy['esi_wage_ceiling'] ?? 21000}';
        break;
      case 'PT':
        title = 'Edit Professional Tax (PT) Rule';
        active = copy['pt_enabled'] == 1;
        l1 = 'PT Slabs JSON';
        c1.text = '${copy['pt_slabs_json'] ?? '[]'}';
        break;
      case 'TDS':
        title = 'Edit TDS (Income Tax) Rule';
        active = copy['tds_enabled'] == 1;
        l1 = 'Default TDS Rate (%)';
        c1.text = '${copy['tds_default_rate'] ?? 0}';
        break;
      case 'GRATUITY':
        title = 'Edit Gratuity Rule';
        active = copy['gratuity_enabled'] == 1;
        l1 = 'Gratuity Rate (% of Basic)';
        l2 = 'Minimum Service (Years)';
        c1.text = '${copy['gratuity_rate'] ?? 4.81}';
        c2.text = '${copy['gratuity_min_years'] ?? 5}';
        break;
      case 'MIN_WAGE':
        title = 'Edit Minimum Wage Rule';
        active = copy['min_wage_enabled'] == 1;
        l1 = 'Minimum Monthly Wage (₹)';
        c1.text = '${copy['min_wage_amount'] ?? 0}';
        break;
      case 'STAT_BONUS':
        title = 'Edit Statutory Bonus Rule';
        active = copy['statutory_bonus_enabled'] == 1;
        l1 = 'Statutory Bonus Rate (%)';
        l2 = 'Wage Ceiling (₹)';
        c1.text = '${copy['statutory_bonus_rate'] ?? 8.33}';
        c2.text = '${copy['statutory_bonus_ceiling'] ?? 21000}';
        break;
    }

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Rule Active'),
                    activeThumbColor: const Color(0xFF0F766E),
                    value: active,
                    onChanged: (v) => setS(() => active = v),
                  ),
                  if (key == 'TDS') ...[
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: tdsMode,
                      decoration: const InputDecoration(labelText: 'TDS Mode', border: OutlineInputBorder()),
                      items: const [
                        DropdownMenuItem(value: 'SLAB', child: Text('Tax Slab / Declared')),
                        DropdownMenuItem(value: 'FLAT_PERCENT', child: Text('Flat % of Gross')),
                      ],
                      onChanged: (v) => setS(() => tdsMode = v ?? 'SLAB'),
                    ),
                  ],
                  if (l1.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: c1,
                      maxLines: key == 'PT' ? 3 : 1,
                      keyboardType: key == 'PT' ? TextInputType.text : TextInputType.number,
                      decoration: InputDecoration(labelText: l1, border: const OutlineInputBorder()),
                    ),
                  ],
                  if (l2.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: c2,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: l2, border: const OutlineInputBorder()),
                    ),
                  ],
                  if (l3.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: c3,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: l3, border: const OutlineInputBorder()),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: saving ? null : () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white),
              onPressed: saving
                  ? null
                  : () async {
                      setS(() => saving = true);
                      try {
                        switch (key) {
                          case 'PF':
                            copy['pf_enabled'] = active ? 1 : 0;
                            copy['pf_employee_rate'] = _num(c1.text);
                            copy['pf_employer_rate'] = _num(c2.text);
                            copy['pf_wage_ceiling'] = _num(c3.text);
                            break;
                          case 'ESI':
                            copy['esi_enabled'] = active ? 1 : 0;
                            copy['esi_employee_rate'] = _num(c1.text);
                            copy['esi_employer_rate'] = _num(c2.text);
                            copy['esi_wage_ceiling'] = _num(c3.text);
                            break;
                          case 'PT':
                            copy['pt_enabled'] = active ? 1 : 0;
                            copy['pt_slabs_json'] = c1.text.trim();
                            break;
                          case 'TDS':
                            copy['tds_enabled'] = active ? 1 : 0;
                            copy['tds_mode'] = tdsMode;
                            copy['tds_default_rate'] = _num(c1.text);
                            break;
                          case 'GRATUITY':
                            copy['gratuity_enabled'] = active ? 1 : 0;
                            copy['gratuity_rate'] = _num(c1.text);
                            copy['gratuity_min_years'] = int.tryParse(c2.text) ?? 5;
                            break;
                          case 'MIN_WAGE':
                            copy['min_wage_enabled'] = active ? 1 : 0;
                            copy['min_wage_amount'] = _num(c1.text);
                            break;
                          case 'STAT_BONUS':
                            copy['statutory_bonus_enabled'] = active ? 1 : 0;
                            copy['statutory_bonus_rate'] = _num(c1.text);
                            copy['statutory_bonus_ceiling'] = _num(c2.text);
                            break;
                        }
                        await _savePayload(copy);
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        setS(() => saving = false);
                        _msg(e.toString().replaceFirst('Exception: ', ''), isError: true);
                      }
                    },
              child: Text(saving ? 'Saving...' : 'Save Rule'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openCustomRuleModal({Map<String, dynamic>? existing}) async {
    if (!_canEdit) return;
    final isEdit = existing != null;
    final nameCtrl = TextEditingController(text: '${existing?['rule_name'] ?? ''}');
    final codeCtrl = TextEditingController(text: '${existing?['rule_code'] ?? ''}');
    final rateCtrl = TextEditingController(
      text: isEdit ? '${_num(existing['rate_or_amount'])}' : '',
    );
    final ceilingCtrl = TextEditingController(
      text: isEdit ? '${_num(existing['wage_ceiling'])}' : '0',
    );
    String category = '${existing?['rule_category'] ?? 'EARNING'}'.toUpperCase();
    if (category != 'EARNING' && category != 'DEDUCTION') category = 'EARNING';
    String calcMode = '${existing?['calc_mode'] ?? 'PERCENT_OF_BASIC'}'.toUpperCase();
    if (!['PERCENT_OF_BASIC', 'PERCENT_OF_GROSS', 'FIXED'].contains(calcMode)) {
      calcMode = 'PERCENT_OF_BASIC';
    }
    bool active = isEdit
        ? (existing['is_active'] == 1 || existing['is_active'] == true)
        : true;
    bool saving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(isEdit ? 'Edit Salary Rule' : 'Add New Salary Rule'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Rule Type *',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('Earning')),
                          selected: category == 'EARNING',
                          selectedColor: const Color(0xFFD1FAE5),
                          labelStyle: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: category == 'EARNING' ? const Color(0xFF065F46) : const Color(0xFF475569),
                          ),
                          onSelected: (_) => setS(() => category = 'EARNING'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('Deduction')),
                          selected: category == 'DEDUCTION',
                          selectedColor: const Color(0xFFFEE2E2),
                          labelStyle: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: category == 'DEDUCTION' ? const Color(0xFF991B1B) : const Color(0xFF475569),
                          ),
                          onSelected: (_) => setS(() => category = 'DEDUCTION'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Rule Name *',
                      hintText: 'e.g. Labour Welfare Fund / Night Allowance',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: codeCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Rule Code *',
                      hintText: 'e.g. LWF_RULE',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: calcMode,
                    decoration: const InputDecoration(
                      labelText: 'Calculation Mode',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'PERCENT_OF_BASIC', child: Text('% of Basic Salary')),
                      DropdownMenuItem(value: 'PERCENT_OF_GROSS', child: Text('% of Gross Salary')),
                      DropdownMenuItem(value: 'FIXED', child: Text('Fixed Monthly Amount (₹)')),
                    ],
                    onChanged: (v) => setS(() => calcMode = v ?? 'PERCENT_OF_BASIC'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: rateCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: calcMode == 'FIXED' ? 'Amount (₹) *' : 'Rate (%) *',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (calcMode != 'FIXED') ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: ceilingCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Wage Ceiling (₹, 0 = No Limit)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Rule Active'),
                    activeThumbColor: const Color(0xFF0F766E),
                    value: active,
                    onChanged: (v) => setS(() => active = v),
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
                      final name = nameCtrl.text.trim();
                      final code = codeCtrl.text.trim().toUpperCase().replaceAll(' ', '_');
                      if (name.isEmpty || code.isEmpty) {
                        _msg('Rule Name and Rule Code are required.', isError: true);
                        return;
                      }
                      setS(() => saving = true);
                      try {
                        final payload = jsonEncode({
                          'rule_name': name,
                          'rule_code': code,
                          'rule_category': category,
                          'calc_mode': calcMode,
                          'rate_or_amount': _num(rateCtrl.text),
                          'wage_ceiling': calcMode == 'FIXED' ? 0 : _num(ceilingCtrl.text),
                          'is_active': active,
                        });
                        final res = isEdit
                            ? await ApiClient.put(
                                Uri.parse('${ApiClient.apiHost}/api/payroll/rules/custom/${existing['rule_id']}'),
                                body: payload,
                              )
                            : await ApiClient.post(
                                Uri.parse('${ApiClient.apiHost}/api/payroll/rules/custom'),
                                body: payload,
                              );
                        final body = jsonDecode(res.body);
                        if ((res.statusCode == 200 || res.statusCode == 201) && body['success'] == true) {
                          _msg(body['message'] ?? 'Salary rule saved!');
                          if (ctx.mounted) Navigator.pop(ctx);
                          await _loadRules();
                        } else {
                          throw Exception(body['message'] ?? 'Failed to save rule');
                        }
                      } catch (e) {
                        setS(() => saving = false);
                        _msg(e.toString().replaceFirst('Exception: ', ''), isError: true);
                      }
                    },
              child: Text(saving ? 'Saving...' : (isEdit ? 'Update Rule' : 'Add Rule')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteCustomRule(Map<String, dynamic> rule) async {
    if (!_canEdit) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Salary Rule'),
        content: Text('Delete "${rule['rule_name']}" (${rule['rule_code']})?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade700, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final res = await ApiClient.delete(
        Uri.parse('${ApiClient.apiHost}/api/payroll/rules/custom/${rule['rule_id']}'),
      );
      final body = jsonDecode(res.body);
      if (res.statusCode == 200 && body['success'] == true) {
        _msg(body['message'] ?? 'Salary rule deleted!');
        await _loadRules();
      } else {
        throw Exception(body['message'] ?? 'Failed to delete rule');
      }
    } catch (e) {
      _msg(e.toString().replaceFirst('Exception: ', ''), isError: true);
    }
  }

  List<Map<String, dynamic>> _buildRows() {
    return [
      {
        'key': 'PF',
        'name': 'Provident Fund (PF)',
        'code': 'PF_RULE',
        'type': 'STATUTORY',
        'calc': '% of Basic (Ceiling ₹${_num(_rules['pf_wage_ceiling'] ?? 15000).toStringAsFixed(0)})',
        'value': '${_num(_rules['pf_employee_rate'] ?? 12)}% EE / ${_num(_rules['pf_employer_rate'] ?? 12)}% ER',
        'active': _rules['pf_enabled'] == 1,
      },
      {
        'key': 'ESI',
        'name': 'Employee State Insurance (ESI)',
        'code': 'ESI_RULE',
        'type': 'STATUTORY',
        'calc': '% of Gross (Ceiling ₹${_num(_rules['esi_wage_ceiling'] ?? 21000).toStringAsFixed(0)})',
        'value': '${_num(_rules['esi_employee_rate'] ?? 0.75)}% EE / ${_num(_rules['esi_employer_rate'] ?? 3.25)}% ER',
        'active': _rules['esi_enabled'] == 1,
      },
      {
        'key': 'PT',
        'name': 'Professional Tax (PT)',
        'code': 'PT_SLAB',
        'type': 'STATUTORY',
        'calc': 'Slab Based (Monthly Gross)',
        'value': 'Configured Slabs',
        'active': _rules['pt_enabled'] == 1,
      },
      {
        'key': 'TDS',
        'name': 'TDS (Income Tax)',
        'code': 'TDS_RULE',
        'type': 'STATUTORY',
        'calc': '${_rules['tds_mode'] ?? 'SLAB'}',
        'value': '${_num(_rules['tds_default_rate'] ?? 0)}%',
        'active': _rules['tds_enabled'] == 1,
      },
      {
        'key': 'GRATUITY',
        'name': 'Gratuity Rules',
        'code': 'GRATUITY_RULE',
        'type': 'BENEFIT',
        'calc': '% of Basic (${_rules['gratuity_min_years'] ?? 5}+ Years)',
        'value': '${_num(_rules['gratuity_rate'] ?? 4.81)}%',
        'active': _rules['gratuity_enabled'] == 1,
      },
      {
        'key': 'MIN_WAGE',
        'name': 'Applicable Minimum Wage',
        'code': 'MIN_WAGE',
        'type': 'COMPLIANCE',
        'calc': 'Monthly Wage Floor',
        'value': '₹${_num(_rules['min_wage_amount'] ?? 0).toStringAsFixed(0)}',
        'active': _rules['min_wage_enabled'] == 1,
      },
      {
        'key': 'STAT_BONUS',
        'name': 'Statutory Bonus Rules',
        'code': 'STAT_BONUS',
        'type': 'BENEFIT',
        'calc': '% of Wage (Ceiling ₹${_num(_rules['statutory_bonus_ceiling'] ?? 21000).toStringAsFixed(0)})',
        'value': '${_num(_rules['statutory_bonus_rate'] ?? 8.33)}%',
        'active': _rules['statutory_bonus_enabled'] == 1,
      },
      ..._customRules.map((cr) {
        final mode = '${cr['calc_mode'] ?? 'FIXED'}';
        final rate = _num(cr['rate_or_amount']);
        final ceiling = _num(cr['wage_ceiling']);
        final calcLabel = mode == 'FIXED'
            ? 'Fixed Monthly'
            : (mode == 'PERCENT_OF_GROSS'
                ? '% of Gross${ceiling > 0 ? ' (Ceiling ₹${ceiling.toStringAsFixed(0)})' : ''}'
                : '% of Basic${ceiling > 0 ? ' (Ceiling ₹${ceiling.toStringAsFixed(0)})' : ''}');
        final valLabel = mode == 'FIXED'
            ? '₹${rate.toStringAsFixed(2)}'
            : '${rate.toStringAsFixed(2)}%';
        return {
          'key': 'CUSTOM_${cr['rule_id']}',
          'isCustom': true,
          'custom': cr,
          'name': '${cr['rule_name'] ?? ''}',
          'code': '${cr['rule_code'] ?? ''}',
          'type': '${cr['rule_category'] ?? 'DEDUCTION'}',
          'calc': calcLabel,
          'value': valLabel,
          'active': cr['is_active'] == 1 || cr['is_active'] == true,
        };
      }),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final rows = _buildRows();
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0.5,
        title: const Text('Salary Rules & Rates (Statutory)', style: TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          if (_canEdit && !_loading)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0F766E),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: () => _openCustomRuleModal(),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add New Rule', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
        ],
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
                  ElevatedButton(onPressed: _loadRules, child: const Text('Retry')),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (!_canEdit)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFDE68A)),
                    ),
                    child: const Text(
                      'View-Only Access: Only Admin / Super Admin can modify statutory government rates and rules.',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFB45309)),
                    ),
                  ),
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF94A3B8), width: 1.1),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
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
                            Expanded(flex: 3, child: Text('RULE NAME', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                            Expanded(flex: 2, child: Text('TYPE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                            Expanded(flex: 3, child: Text('CALCULATION', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                            Expanded(flex: 2, child: Text('RATE / VALUE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                            Expanded(flex: 1, child: Text('STATUS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                            SizedBox(width: 72, child: Text('ACTION', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)))),
                          ],
                        ),
                      ),
                      ...rows.map((r) {
                        final active = r['active'] == true;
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
                                    Text('${r['name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: Color(0xFF0F766E))),
                                    Text('${r['code']}', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                                  ],
                                ),
                              ),
                              Expanded(flex: 2, child: Text('${r['type']}', style: const TextStyle(fontSize: 12))),
                              Expanded(flex: 3, child: Text('${r['calc']}', style: const TextStyle(fontSize: 12))),
                              Expanded(flex: 2, child: Text('${r['value']}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5))),
                              Expanded(
                                flex: 1,
                                child: Text(
                                  active ? 'Active' : 'Inactive',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: active ? Colors.green : Colors.grey,
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 72,
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: _canEdit
                                      ? Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Tooltip(
                                              message: 'Edit Rule',
                                              child: InkWell(
                                                borderRadius: BorderRadius.circular(6),
                                                onTap: () {
                                                  if (r['isCustom'] == true) {
                                                    _openCustomRuleModal(
                                                      existing: Map<String, dynamic>.from(r['custom'] as Map),
                                                    );
                                                  } else {
                                                    _editRule('${r['key']}');
                                                  }
                                                },
                                                child: const Padding(
                                                  padding: EdgeInsets.all(6),
                                                  child: Icon(Icons.edit_outlined, size: 18),
                                                ),
                                              ),
                                            ),
                                            if (r['isCustom'] == true)
                                              Tooltip(
                                                message: 'Delete Rule',
                                                child: InkWell(
                                                  borderRadius: BorderRadius.circular(6),
                                                  onTap: () => _deleteCustomRule(
                                                    Map<String, dynamic>.from(r['custom'] as Map),
                                                  ),
                                                  child: Padding(
                                                    padding: const EdgeInsets.all(6),
                                                    child: Icon(
                                                      Icons.delete_outline,
                                                      size: 18,
                                                      color: Colors.red.shade600,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        )
                                      : const Text('View', style: TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8))),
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
            ),
    );
  }
}
