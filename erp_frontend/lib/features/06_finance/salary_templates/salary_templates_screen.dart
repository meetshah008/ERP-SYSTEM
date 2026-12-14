import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/network/api_client.dart';

class SalaryTemplatesScreen extends StatefulWidget {
  const SalaryTemplatesScreen({super.key});

  @override
  State<SalaryTemplatesScreen> createState() => _SalaryTemplatesScreenState();
}

class _SalaryTemplatesScreenState extends State<SalaryTemplatesScreen> {
  bool _loading = true;
  String? _error;
  List<dynamic> _templates = [];
  List<dynamic> _employees = [];
  List<dynamic> _masterComponents = [];
  Map<String, dynamic> _statutoryRules = {};
  final Set<int> _selectedEmpIds = {};
  String _search = '';
  String _templateSearch = '';
  String _statusFilter = 'ALL'; // 'ALL', 'ACTIVE', 'INACTIVE'
  bool _isGridView = false;

  List<dynamic> get _filteredTemplates {
    final q = _templateSearch.trim().toLowerCase();
    return _templates.where((t) {
      final active = (t['is_active'] ?? 1) == 1;
      if (_statusFilter == 'ACTIVE' && !active) return false;
      if (_statusFilter == 'INACTIVE' && active) return false;
      if (q.isEmpty) return true;
      final name = '${t['template_name'] ?? ''}'.toLowerCase();
      final desc = '${t['description'] ?? ''}'.toLowerCase();
      final type = '${t['salary_type'] ?? ''}'.toLowerCase();
      return name.contains(q) || desc.contains(q) || type.contains(q);
    }).toList();
  }

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  double _num(dynamic v) => double.tryParse('${v ?? 0}') ?? 0.0;

  void _msg(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await Future.wait([
        ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/payroll/templates?include_inactive=1')),
        ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/payroll/structures')),
        ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/payroll/components?scope=company')),
        ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/payroll/rules')),
      ]);
      final tBody = jsonDecode(res[0].body);
      final eBody = jsonDecode(res[1].body);
      final rBody = res[3].statusCode == 200 ? jsonDecode(res[3].body) : {};
      if (res[0].statusCode == 200 && res[1].statusCode == 200) {
        if (!mounted) return;
        setState(() {
          _templates = tBody['data'] ?? [];
          _masterComponents = (jsonDecode(res[2].body)['data'] as List?) ?? [];
          _statutoryRules = Map<String, dynamic>.from(rBody['data'] ?? {});
          _employees = eBody['data'] ?? [];
          _loading = false;
        });
      } else {
        throw Exception(tBody['message'] ?? eBody['message'] ?? 'Failed to load templates');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  List<Map<String, dynamic>> _parseCustomAllowances(dynamic raw) {
    try {
      final list = raw is List ? raw : jsonDecode('${raw ?? '[]'}');
      if (list is List) {
        return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (_) {}
    return [];
  }

  double _componentAmount(dynamic comp, double basic, [double gross = 0]) {
    final mode = '${comp['calc_mode'] ?? 'FIXED'}';
    final val = _num(comp['value_override'] ?? comp['default_value']);
    if (mode == 'PERCENT_OF_BASIC') {
      return (basic * val) / 100.0;
    }
    if (mode == 'PERCENT_OF_GROSS') {
      return (gross * val) / 100.0;
    }
    return val;
  }

  double _calcPtFromSlabs(double gross) {
    final raw = _statutoryRules['pt_slabs_json'];
    List<dynamic> slabs = [];
    try {
      if (raw is List) {
        slabs = raw;
      } else if (raw is String && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) slabs = decoded;
      }
    } catch (_) {}
    if (slabs.isNotEmpty) {
      for (final s in slabs) {
        if (s is Map) {
          final minVal = _num(s['min']);
          final maxVal = _num(s['max']);
          final taxVal = _num(s['tax']);
          if (gross >= minVal && gross <= maxVal) {
            return taxVal;
          }
        }
      }
      return 0.0;
    }
    return gross > 10000 ? 200.0 : (gross > 7500 ? 175.0 : 0.0);
  }

  Map<String, double> _calculateBreakup({
    required double gross,
    required double basicPct,
    required double hraPct,
    double daPct = 0,
    required double convFixed,
    required List<Map<String, dynamic>> customAllowances,
    required bool pf,
    required bool esi,
    required bool pt,
    List<dynamic> linkedComponents = const [],
  }) {
    final basic = (gross * basicPct) / 100.0;
    final hra = (basic * hraPct) / 100.0;
    final da = (basic * daPct) / 100.0;
    final conv = convFixed.clamp(0.0, (gross - basic - hra - da).clamp(0.0, gross));
    final customSum = customAllowances.fold<double>(0, (s, c) => s + _num(c['amount']));

    const coreCodes = {'BASIC', 'HRA', 'DA', 'CONV', 'SPECIAL', 'PF_EE', 'ESI_EE', 'PT'};
    double extraEarn = 0;
    double extraDed = 0;
    dynamic linkedPf;
    dynamic linkedEsi;
    dynamic linkedPt;
    for (final comp in linkedComponents) {
      final code = '${comp['code'] ?? ''}'.toUpperCase();
      if (code == 'PF_EE') {
        linkedPf = comp;
        continue;
      }
      if (code == 'ESI_EE') {
        linkedEsi = comp;
        continue;
      }
      if (code == 'PT') {
        linkedPt = comp;
        continue;
      }
      if (coreCodes.contains(code)) continue;
      final type = '${comp['component_type'] ?? ''}';
      final amt = _componentAmount(comp, basic, gross);
      if (type == 'EARNING') {
        extraEarn += amt;
      } else if (type == 'DEDUCTION') {
        extraDed += amt;
      }
    }

    final special = (gross - basic - hra - da - conv - customSum - extraEarn).clamp(0.0, gross);
    final pfCeil = _num(_statutoryRules['pf_wage_ceiling'] ?? 15000);
    final pfRate = _num(_statutoryRules['pf_employee_rate'] ?? 12);
    final esiCeil = _num(_statutoryRules['esi_wage_ceiling'] ?? 21000);
    final esiRate = _num(_statutoryRules['esi_employee_rate'] ?? 0.75);

    final pfCut = linkedPf != null
        ? (_componentAmount(linkedPf, basic) > 0
            ? _componentAmount(linkedPf, basic)
            : (basic.clamp(0.0, pfCeil > 0 ? pfCeil : 15000.0) * (pfRate / 100.0)))
        : (pf ? (basic.clamp(0.0, pfCeil > 0 ? pfCeil : 15000.0) * (pfRate / 100.0)) : 0.0);
    final esiCut = linkedEsi != null
        ? (_componentAmount(linkedEsi, gross) > 0
            ? _componentAmount(linkedEsi, gross)
            : (gross <= (esiCeil > 0 ? esiCeil : 21000.0) ? (gross * (esiRate / 100.0)) : 0.0))
        : (esi && (esiCeil <= 0 || gross <= esiCeil) ? (gross * (esiRate / 100.0)) : 0.0);
    final ptCut = linkedPt != null
        ? (_componentAmount(linkedPt, basic) > 0
            ? _componentAmount(linkedPt, basic)
            : _calcPtFromSlabs(gross))
        : (pt ? _calcPtFromSlabs(gross) : 0.0);
    final net = (gross - pfCut - esiCut - ptCut - extraDed).clamp(0.0, gross);
    return {
      'gross': gross,
      'basic': basic,
      'hra': hra,
      'da': da,
      'conv': conv,
      'custom': customSum + extraEarn,
      'special': special,
      'pf': pfCut,
      'esi': esiCut,
      'pt': ptCut,
      'extraDed': extraDed,
      'net': net,
    };
  }

  Widget _previewRow(String label, String value, {bool bold = false, Color? valueColor}) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFCBD5E1))),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              color: bold ? const Color(0xFF0F172A) : const Color(0xFF475569),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: valueColor ?? const Color(0xFF0F172A),
            ),
          ),
        ],
      ),
    );
  }

  Widget _previewBox(Map<String, double> b) {
    final da = b['da'] ?? 0;
    final conv = b['conv'] ?? 0;
    final custom = b['custom'] ?? 0;
    final pf = b['pf'] ?? 0;
    final esi = b['esi'] ?? 0;
    final pt = b['pt'] ?? 0;
    final extraDed = b['extraDed'] ?? 0;

    String fmt(double v) => '₹${v.toStringAsFixed(0)}';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFDCE5DD)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Monthly pay preview',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5, color: Color(0xFF0F172A)),
          ),
          const SizedBox(height: 10),
          _previewRow('Basic', fmt(b['basic'] ?? 0)),
          _previewRow('HRA', fmt(b['hra'] ?? 0)),
          if (da > 0) _previewRow('DA (Dearness Allowance)', fmt(da)),
          if (conv > 0) _previewRow('Conveyance', fmt(conv)),
          if (custom > 0) _previewRow('Custom / Linked', fmt(custom)),
          _previewRow('Special Allowance', fmt(b['special'] ?? 0)),
          _previewRow('Gross', fmt(b['gross'] ?? 0), bold: true),
          if (pf > 0) _previewRow('PF (Employee)', '– ${fmt(pf)}', valueColor: const Color(0xFFDC2626)),
          if (esi > 0) _previewRow('ESI (Employee)', '– ${fmt(esi)}', valueColor: const Color(0xFFDC2626)),
          if (pt > 0) _previewRow('Professional Tax', '– ${fmt(pt)}', valueColor: const Color(0xFFDC2626)),
          if (extraDed > 0) _previewRow('Other Deductions', '– ${fmt(extraDed)}', valueColor: const Color(0xFFDC2626)),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFA7F3D0)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Net Pay',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5, color: Color(0xFF065F46)),
                ),
                Text(
                  fmt(b['net'] ?? 0),
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: Color(0xFF059669)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Sample numbers only, to check the template before saving.',
            style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
          ),
        ],
      ),
    );
  }

  Future<void> _pickDate(BuildContext ctx, TextEditingController ctrl) async {
    final init = DateTime.tryParse(ctrl.text.trim()) ?? DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: init,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null) {
      ctrl.text = picked.toIso8601String().substring(0, 10);
    }
  }

  Future<void> _showTemplateDialog({dynamic existing, bool isClone = false}) async {
    final nameCtrl = TextEditingController(
      text: existing == null
          ? ''
          : (isClone ? '${existing['template_name']} (Copy)' : '${existing['template_name']}'),
    );
    final descCtrl = TextEditingController(text: '${existing?['description'] ?? ''}');
    final basicCtrl = TextEditingController(text: '${existing?['basic_percent'] ?? 50}');
    final hraCtrl = TextEditingController(text: '${existing?['hra_percent'] ?? 40}');
    final daCtrl = TextEditingController(text: '${existing?['da_percent'] ?? 10}');
    final convCtrl = TextEditingController(text: '${existing?['conveyance_fixed'] ?? 1600}');
    final sampleGrossCtrl = TextEditingController(
      text: _num(existing?['test_gross'] ?? 35000).toStringAsFixed(0),
    );
    final customAllowances = _parseCustomAllowances(existing?['custom_allowances_json']);
    final customNameCtrl = TextEditingController();
    final customAmtCtrl = TextEditingController();

    String salaryType = existing?['salary_type'] ?? 'MONTHLY';
    bool saving = false;
    bool rulePf = existing != null ? existing['pf_applicable'] == 1 : (_statutoryRules['pf_enabled'] == 1);
    bool rulePfEmployer = existing != null ? (existing['pf_employer_applicable'] ?? existing['pf_applicable']) == 1 : (_statutoryRules['pf_enabled'] == 1);
    bool ruleEsi = existing != null ? existing['esi_applicable'] == 1 : (_statutoryRules['esi_enabled'] == 1);
    bool ruleEsiEmployer = existing != null ? (existing['esi_employer_applicable'] ?? existing['esi_applicable']) == 1 : (_statutoryRules['esi_enabled'] == 1);
    bool rulePt = existing != null ? existing['pt_applicable'] == 1 : (_statutoryRules['pt_enabled'] == 1);
    bool ruleTds = existing != null ? existing['tds_applicable'] == 1 : (_statutoryRules['tds_enabled'] == 1);
    bool ruleGratuity = existing != null ? existing['gratuity_applicable'] == 1 : (_statutoryRules['gratuity_enabled'] == 1);
    bool ruleMinWage = existing != null ? existing['min_wage_applicable'] == 1 : (_statutoryRules['min_wage_enabled'] == 1);
    bool ruleStatBonus = existing != null ? existing['statutory_bonus_applicable'] == 1 : (_statutoryRules['statutory_bonus_enabled'] == 1);

    final selectedCompIds = <int>{
      for (final it in (existing?['items'] as List? ?? []))
        if (it['component_id'] != null) it['component_id'] as int,
    };
    final daComp = _masterComponents.cast<dynamic>().firstWhere(
      (c) => '${c['code'] ?? ''}'.toUpperCase() == 'DA',
      orElse: () => null,
    );
    final int? daCompId = daComp?['component_id'] as int?;
    if (selectedCompIds.isEmpty) {
      for (final c in _masterComponents) {
        final code = '${c['code'] ?? ''}'.toUpperCase();
        if (code == 'BASIC' || code == 'HRA' || code == 'DA' || code == 'CONV') {
          selectedCompIds.add(c['component_id'] as int);
        }
      }
    } else if (daCompId != null && !selectedCompIds.contains(daCompId)) {
      daCtrl.text = '0';
    }

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final selectedComps = _masterComponents
              .where((c) => selectedCompIds.contains(c['component_id']))
              .toList();

          final effectiveDaPct = (daCompId == null || selectedCompIds.contains(daCompId)) ? _num(daCtrl.text) : 0.0;
          final preview = _calculateBreakup(
            gross: _num(sampleGrossCtrl.text),
            basicPct: _num(basicCtrl.text),
            hraPct: _num(hraCtrl.text),
            daPct: effectiveDaPct,
            convFixed: _num(convCtrl.text),
            customAllowances: customAllowances,
            pf: rulePf,
            esi: ruleEsi,
            pt: rulePt,
            linkedComponents: selectedComps,
          );
          return AlertDialog(
            title: Text(existing == null || isClone ? 'Create Salary Template' : 'Edit Salary Template'),
            content: SizedBox(
              width: 470,
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Template Name', border: OutlineInputBorder())),
                    const SizedBox(height: 10),
                    TextField(controller: descCtrl, decoration: const InputDecoration(labelText: 'Description', border: OutlineInputBorder())),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: salaryType,
                            decoration: const InputDecoration(labelText: 'Salary Type', border: OutlineInputBorder()),
                            items: const ['MONTHLY', 'DAILY', 'HOURLY'].map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
                            onChanged: (v) => setS(() => salaryType = v ?? 'MONTHLY'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: sampleGrossCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setS(() {}),
                            decoration: const InputDecoration(labelText: 'Test Gross (₹)', border: OutlineInputBorder()),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(child: TextField(controller: basicCtrl, keyboardType: TextInputType.number, onChanged: (_) => setS(() {}), decoration: const InputDecoration(labelText: 'Basic %', border: OutlineInputBorder()))),
                        const SizedBox(width: 8),
                        Expanded(child: TextField(controller: hraCtrl, keyboardType: TextInputType.number, onChanged: (_) => setS(() {}), decoration: const InputDecoration(labelText: 'HRA % of Basic', border: OutlineInputBorder()))),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: daCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (val) => setS(() {
                              if (daCompId != null) {
                                if (_num(val) > 0) {
                                  selectedCompIds.add(daCompId);
                                } else {
                                  selectedCompIds.remove(daCompId);
                                }
                              }
                            }),
                            decoration: const InputDecoration(labelText: 'DA % of Basic', border: OutlineInputBorder()),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: TextField(controller: convCtrl, keyboardType: TextInputType.number, onChanged: (_) => setS(() {}), decoration: const InputDecoration(labelText: 'Conveyance ₹', border: OutlineInputBorder()))),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: customNameCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Custom Allowance (e.g. Medical)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: customAmtCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Amount ₹',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.add_circle, color: Color(0xFF0F766E)),
                          onPressed: () {
                            if (customNameCtrl.text.trim().isEmpty || _num(customAmtCtrl.text) <= 0) return;
                            setS(() {
                              customAllowances.add({
                                'name': customNameCtrl.text.trim(),
                                'amount': _num(customAmtCtrl.text),
                              });
                              customNameCtrl.clear();
                              customAmtCtrl.clear();
                            });
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    if (_masterComponents.isNotEmpty || customAllowances.isNotEmpty) ...[
                      const Divider(height: 18),
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text('Linked Salary Components', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Column(
                          children: [
                            ..._masterComponents.where((c) => c['is_active'] == 1).map((c) {
                              final cid = c['component_id'] as int;
                              final picked = selectedCompIds.contains(cid);
                              final compType = '${c['component_type'] ?? ''}'.toUpperCase();
                              return CheckboxListTile(
                                dense: true,
                                visualDensity: VisualDensity.compact,
                                controlAffinity: ListTileControlAffinity.leading,
                                activeColor: const Color(0xFF0F766E),
                                value: picked,
                                title: Text(
                                  '${c['name']}',
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                                ),
                                secondary: compType.isEmpty
                                    ? null
                                    : Text(
                                        compType == 'DEDUCTION' ? 'Deduction' : 'Earning',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: compType == 'DEDUCTION'
                                              ? Colors.redAccent
                                              : const Color(0xFF0F766E),
                                        ),
                                      ),
                                onChanged: (v) => setS(() {
                                  if (v == true) {
                                    selectedCompIds.add(cid);
                                    if (cid == daCompId && _num(daCtrl.text) <= 0) {
                                      daCtrl.text = '${existing?['da_percent'] ?? 10}';
                                      if (_num(daCtrl.text) <= 0) daCtrl.text = '10';
                                    }
                                  } else {
                                    selectedCompIds.remove(cid);
                                    if (cid == daCompId) {
                                      daCtrl.text = '0';
                                    }
                                  }
                                }),
                              );
                            }),
                            ...customAllowances.asMap().entries.map((entry) {
                              return CheckboxListTile(
                                dense: true,
                                visualDensity: VisualDensity.compact,
                                controlAffinity: ListTileControlAffinity.leading,
                                activeColor: const Color(0xFF0F766E),
                                value: true,
                                title: Text(
                                  '${entry.value['name']} (₹${_num(entry.value['amount']).toStringAsFixed(0)})',
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                                ),
                                secondary: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      'Earning',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF0F766E),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    InkWell(
                                      borderRadius: BorderRadius.circular(10),
                                      onTap: () => setS(() => customAllowances.removeAt(entry.key)),
                                      child: const Padding(
                                        padding: EdgeInsets.all(2),
                                        child: Icon(Icons.close_rounded, size: 15, color: Colors.redAccent),
                                      ),
                                    ),
                                  ],
                                ),
                                onChanged: (v) {
                                  if (v == false) {
                                    setS(() => customAllowances.removeAt(entry.key));
                                  }
                                },
                              );
                            }),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    const Divider(height: 18),
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text('Applicable Salary Rules & Rates (Admin Managed)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        children: [
                          CheckboxListTile(
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: const Color(0xFF0F766E),
                            value: rulePf,
                            title: const Text('Employee PF Contribution', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                            secondary: Text('${_num(_statutoryRules['pf_employee_rate'] ?? 12)}% (Deduction)', style: const TextStyle(fontSize: 11, color: Colors.redAccent)),
                            onChanged: (v) => setS(() => rulePf = v ?? false),
                          ),
                          CheckboxListTile(
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: const Color(0xFF0F766E),
                            value: rulePfEmployer,
                            title: const Text('Employer PF Contribution', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                            secondary: Text('${_num(_statutoryRules['pf_employer_rate'] ?? 12)}% (Company)', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                            onChanged: (v) => setS(() => rulePfEmployer = v ?? false),
                          ),
                          CheckboxListTile(
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: const Color(0xFF0F766E),
                            value: ruleEsi,
                            title: const Text('Employee ESI Contribution', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                            secondary: Text('${_num(_statutoryRules['esi_employee_rate'] ?? 0.75)}% (<= ₹${_num(_statutoryRules['esi_wage_ceiling'] ?? 21000).toStringAsFixed(0)})', style: const TextStyle(fontSize: 11, color: Colors.redAccent)),
                            onChanged: (v) => setS(() => ruleEsi = v ?? false),
                          ),
                          CheckboxListTile(
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: const Color(0xFF0F766E),
                            value: ruleEsiEmployer,
                            title: const Text('Employer ESI Contribution', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                            secondary: Text('${_num(_statutoryRules['esi_employer_rate'] ?? 3.25)}% (Company)', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                            onChanged: (v) => setS(() => ruleEsiEmployer = v ?? false),
                          ),
                          CheckboxListTile(
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: const Color(0xFF0F766E),
                            value: rulePt,
                            title: const Text('Professional Tax (PT)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                            secondary: const Text('Slab Rules', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                            onChanged: (v) => setS(() => rulePt = v ?? false),
                          ),
                          CheckboxListTile(
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: const Color(0xFF0F766E),
                            value: ruleTds,
                            title: const Text('TDS (Income Tax)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                            secondary: Text('${_statutoryRules['tds_mode'] ?? 'SLAB'} (${_num(_statutoryRules['tds_default_rate'] ?? 0)}%)', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                            onChanged: (v) => setS(() => ruleTds = v ?? false),
                          ),
                          CheckboxListTile(
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: const Color(0xFF0F766E),
                            value: ruleGratuity,
                            title: const Text('Gratuity Rules', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                            secondary: Text('${_num(_statutoryRules['gratuity_rate'] ?? 4.81)}% / ${_statutoryRules['gratuity_min_years'] ?? 5} yrs', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                            onChanged: (v) => setS(() => ruleGratuity = v ?? false),
                          ),
                          CheckboxListTile(
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: const Color(0xFF0F766E),
                            value: ruleMinWage,
                            title: const Text('Minimum Wage Check', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                            secondary: Text('₹${_num(_statutoryRules['min_wage_amount'] ?? 0).toStringAsFixed(0)} / mo', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                            onChanged: (v) => setS(() => ruleMinWage = v ?? false),
                          ),
                          CheckboxListTile(
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: const Color(0xFF0F766E),
                            value: ruleStatBonus,
                            title: const Text('Statutory Bonus Rules', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                            secondary: Text('${_num(_statutoryRules['statutory_bonus_rate'] ?? 8.33)}% (<= ₹${_num(_statutoryRules['statutory_bonus_ceiling'] ?? 21000).toStringAsFixed(0)})', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                            onChanged: (v) => setS(() => ruleStatBonus = v ?? false),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    _previewBox(preview),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: saving ? null : () => Navigator.pop(ctx), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: saving
                    ? null
                    : () async {
                  if (nameCtrl.text.trim().isEmpty) {
                    _msg('Template name is required.');
                    return;
                  }
                  setS(() => saving = true);
                  try {
                    final res = await ApiClient.post(
                      Uri.parse('${ApiClient.apiHost}/api/payroll/templates'),
                      body: jsonEncode({
                        if (existing != null && !isClone) 'template_id': existing['template_id'],
                        'template_name': nameCtrl.text.trim(),
                        'description': descCtrl.text.trim(),
                        'salary_type': salaryType,
                        'basic_percent': _num(basicCtrl.text),
                        'hra_percent': _num(hraCtrl.text),
                        'da_percent': effectiveDaPct,
                        'conveyance_fixed': _num(convCtrl.text),
                        'test_gross': _num(sampleGrossCtrl.text),
                        'custom_allowances': customAllowances,
                        'pf_applicable': rulePf,
                        'pf_employer_applicable': rulePfEmployer,
                        'esi_applicable': ruleEsi,
                        'esi_employer_applicable': ruleEsiEmployer,
                        'pt_applicable': rulePt,
                        'tds_applicable': ruleTds,
                        'gratuity_applicable': ruleGratuity,
                        'min_wage_applicable': ruleMinWage,
                        'statutory_bonus_applicable': ruleStatBonus,
                        'ot_eligible': true,
                        'items': selectedCompIds.map((cid) {
                          final comp = _masterComponents.firstWhere((c) => c['component_id'] == cid);
                          return {
                            'component_id': cid,
                            'calc_mode': comp['calc_mode'] ?? 'FIXED',
                            'value_override': _num(comp['default_value']),
                          };
                        }).toList(),
                      }),
                    );
                    final body = jsonDecode(res.body);
                    if ((res.statusCode == 200 || res.statusCode == 201) && body['success'] == true) {
                      if (ctx.mounted) Navigator.pop(ctx);
                      _msg(body['message'] ?? 'Template saved!');
                      await _loadData();
                    } else {
                      throw Exception(body['message'] ?? 'Failed to save template');
                    }
                  } catch (e) {
                    setS(() => saving = false);
                    _msg(e.toString());
                  }
                },
                child: Text(saving ? 'Saving...' : 'Save Template'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _deleteTemplate(dynamic tpl) async {
    final isActive = tpl['is_active'] == null || tpl['is_active'] == 1 || tpl['is_active'] == true;
    final actionLabel = isActive ? 'Deactivate' : 'Reactivate';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$actionLabel Template?'),
        content: Text(
          isActive
              ? 'Deactivate "${tpl['template_name']}"? It can be reactivated anytime.'
              : 'Reactivate "${tpl['template_name']}" so it becomes active again?',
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
    final res = await ApiClient.delete(Uri.parse('${ApiClient.apiHost}/api/payroll/templates/${tpl['template_id']}'));
    if (res.statusCode == 200) {
      _msg('Template ${isActive ? 'deactivated' : 'reactivated'}.');
      await _loadData();
    }
  }

  Future<void> _applyTemplate(dynamic emp, int templateId) async {
    final tpl = _templates.firstWhere((t) => t['template_id'] == templateId, orElse: () => null);
    if (tpl == null) return;
    final grossCtrl = TextEditingController(
      text: _num(emp['gross_monthly'] ?? emp['salary_base'] ?? 20000).toStringAsFixed(0),
    );
    final now = DateTime.now();
    final effCtrl = TextEditingController(
      text: '${now.year}-${String.fromCharCode(48)}${now.month}'.replaceFirst('0${now.month}', now.month.toString().padLeft(2, '0')) + '-01',
    );
    final customAllowances = _parseCustomAllowances(tpl['custom_allowances_json']);

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final preview = _calculateBreakup(
            gross: _num(grossCtrl.text),
            basicPct: _num(tpl['basic_percent']),
            hraPct: _num(tpl['hra_percent']),
            daPct: _num(tpl['da_percent'] ?? 0),
            convFixed: _num(tpl['conveyance_fixed']),
            customAllowances: customAllowances,
            pf: tpl['pf_applicable'] == 1,
            esi: tpl['esi_applicable'] == 1,
            pt: tpl['pt_applicable'] == 1,
            linkedComponents: (tpl['items'] as List?) ?? const [],
          );
          return AlertDialog(
            title: Text('Confirm Template: "${tpl['template_name']}"'),
            content: SizedBox(
              width: 430,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Employee: ${emp['full_name']} (${emp['emp_code']})', style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: grossCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setS(() {}),
                          decoration: const InputDecoration(labelText: 'Monthly Gross (₹)', border: OutlineInputBorder()),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: effCtrl,
                          readOnly: true,
                          onTap: () => _pickDate(ctx, effCtrl),
                          decoration: const InputDecoration(
                            labelText: 'Effective From',
                            suffixIcon: Icon(Icons.calendar_today, size: 18),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _previewBox(preview),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () async {
                  final res = await ApiClient.post(
                    Uri.parse('${ApiClient.apiHost}/api/payroll/templates/apply'),
                    body: jsonEncode({
                      'employee_id': emp['employee_id'],
                      'template_id': templateId,
                      'gross_monthly': _num(grossCtrl.text),
                      'effective_from': effCtrl.text.trim(),
                    }),
                  );
                  final body = jsonDecode(res.body);
                  if (res.statusCode == 200 && body['success'] == true) {
                    if (ctx.mounted) Navigator.pop(ctx);
                    _msg(body['message'] ?? 'Template applied!');
                    await _loadData();
                  } else {
                    _msg(body['message'] ?? 'Failed to apply');
                  }
                },
                child: const Text('Confirm & Apply'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showEmployeeBreakup(dynamic emp) async {
    final tpl = _templates.firstWhere((t) => t['template_id'] == emp['template_id'], orElse: () => null);
    final gross = _num(emp['gross_monthly'] ?? emp['salary_base']);
    final tplItems = (tpl?['items'] as List?) ?? [];
    final b = _calculateBreakup(
      gross: gross,
      basicPct: _num(tpl?['basic_percent'] ?? 50),
      hraPct: _num(tpl?['hra_percent'] ?? 40),
      daPct: _num(tpl?['da_percent'] ?? 0),
      convFixed: _num(tpl?['conveyance_fixed'] ?? 1600),
      customAllowances: _parseCustomAllowances(tpl?['custom_allowances_json']),
      pf: emp['pf_applicable'] == 1 || tpl?['pf_applicable'] == 1,
      esi: emp['esi_applicable'] == 1 || tpl?['esi_applicable'] == 1,
      pt: emp['pt_applicable'] == 1 || tpl?['pt_applicable'] == 1,
      linkedComponents: tplItems,
    );

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Salary Breakup — ${emp['full_name']}'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Template: ${emp['template_name'] ?? 'Custom'} • Effective: ${emp['effective_from'] ?? '-'}'),
              const SizedBox(height: 12),
              _previewBox(b),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _showEmployeeHistory(dynamic emp) async {
    final res = await ApiClient.get(
      Uri.parse('${ApiClient.apiHost}/api/payroll/structures/${emp['employee_id']}/history'),
    );
    final body = jsonDecode(res.body);
    final history = (body['data'] as List?) ?? [];
    if (!mounted) return;

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Template History — ${emp['full_name']}'),
        content: SizedBox(
          width: 460,
          height: 360,
          child: history.isEmpty
              ? const Center(child: Text('No salary history recorded yet.'))
              : ListView.builder(
            itemCount: history.length,
            itemBuilder: (_, i) {
              final h = history[i];
              final isCurrent = h['is_current'] == 1;
              return Card(
                child: ListTile(
                  title: Text(
                    '${h['template_name'] ?? 'Custom'} — ₹${_num(h['gross_monthly']).toStringAsFixed(0)} ${isCurrent ? '(Current)' : ''}',
                    style: TextStyle(fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal),
                  ),
                  subtitle: Text(
                    'Effective: ${h['effective_from']} to ${h['effective_to'] ?? 'Present'}\nChanged by ${h['changed_by_name']} on ${h['changed_at']}',
                  ),
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _showAssignMembersDialog(dynamic t) async {
    final tplId = t['template_id'] as int;
    final pickedEmpIds = <int>{
      for (final e in _employees)
        if (e['template_id'] == tplId && e['employee_id'] != null) e['employee_id'] as int,
    };
    final now = DateTime.now();
    final effCtrl = TextEditingController(
      text: '${now.year}-${now.month.toString().padLeft(2, '0')}-01',
    );
    String memberSearch = '';
    bool saving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final q = memberSearch.trim().toLowerCase();
          final filteredEmps = _employees.where((e) {
            if (q.isEmpty) return true;
            final name = '${e['full_name'] ?? ''}'.toLowerCase();
            final code = '${e['emp_code'] ?? ''}'.toLowerCase();
            final dept = '${e['department_name'] ?? ''}'.toLowerCase();
            final desig = '${e['designation'] ?? ''}'.toLowerCase();
            return name.contains(q) || code.contains(q) || dept.contains(q) || desig.contains(q);
          }).toList();

          return AlertDialog(
            title: Text('Assign Members — ${t['template_name']}'),
            content: SizedBox(
              width: 480,
              height: 460,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      hintText: 'Search employee by name, ID, or department...',
                      prefixIcon: Icon(Icons.search, size: 18),
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) => setS(() => memberSearch = v),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${pickedEmpIds.length} member(s) selected',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF0F766E),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 170,
                        child: TextField(
                          controller: effCtrl,
                          readOnly: true,
                          onTap: () => _pickDate(ctx, effCtrl),
                          style: const TextStyle(fontSize: 12.5),
                          decoration: const InputDecoration(
                            labelText: 'Effective From',
                            isDense: true,
                            suffixIcon: Icon(Icons.calendar_today, size: 16),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: filteredEmps.isEmpty
                        ? const Center(child: Text('No employees found.'))
                        : ListView.builder(
                            itemCount: filteredEmps.length,
                            itemBuilder: (_, i) {
                              final e = filteredEmps[i];
                              final eid = e['employee_id'] as int;
                              final checked = pickedEmpIds.contains(eid);
                              final curTplId = e['template_id'];
                              final curTplName = '${e['template_name'] ?? ''}'.trim();
                              final otherTpl = (curTplId != null && curTplId != tplId && curTplName.isNotEmpty)
                                  ? curTplName
                                  : null;
                              final baseSub = '${e['designation'] ?? e['department_name'] ?? 'Staff'}';
                              return CheckboxListTile(
                                dense: true,
                                value: checked,
                                activeColor: const Color(0xFF0F766E),
                                title: Text(
                                  '${e['full_name'] ?? ''} (${e['emp_code'] ?? ''})',
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                                ),
                                subtitle: Text(
                                  otherTpl != null ? '$baseSub • Currently: $otherTpl' : baseSub,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: otherTpl != null ? Colors.orange.shade800 : const Color(0xFF64748B),
                                  ),
                                ),
                                onChanged: (v) => setS(() {
                                  if (v == true) {
                                    pickedEmpIds.add(eid);
                                  } else {
                                    pickedEmpIds.remove(eid);
                                  }
                                }),
                              );
                            },
                          ),
                  ),
                ],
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
                onPressed: saving || pickedEmpIds.isEmpty
                    ? null
                    : () async {
                        setS(() => saving = true);
                        try {
                          final res = await ApiClient.post(
                            Uri.parse('${ApiClient.apiHost}/api/payroll/templates/bulk-apply'),
                            body: jsonEncode({
                              'template_id': tplId,
                              'employee_ids': pickedEmpIds.toList(),
                              'effective_from': effCtrl.text.trim(),
                            }),
                          );
                          final body = jsonDecode(res.body);
                          if (res.statusCode == 200 && body['success'] == true) {
                            if (ctx.mounted) Navigator.pop(ctx);
                            _msg(body['message'] ?? 'Members assigned!');
                            await _loadData();
                          } else {
                            setS(() => saving = false);
                            _msg(body['message'] ?? 'Failed to assign members');
                          }
                        } catch (e) {
                          setS(() => saving = false);
                          _msg(e.toString());
                        }
                      },
                child: Text(saving ? 'Assigning...' : 'Assign Members'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    /* Employee Salary Templates section disabled
    final filtered = _employees.where((e) {
      if (_search.trim().isEmpty) return true;
      final q = _search.toLowerCase();
      return '${e['full_name']} ${e['emp_code']} ${e['department_name'] ?? ''}'
          .toLowerCase()
          .contains(q);
    }).toList();
    */

    final filteredTemplates = _filteredTemplates;
    final totalTemplates = _templates.length;
    final activeTemplates = _templates.where((t) => (t['is_active'] ?? 1) == 1).length;
    final assignedStaff = _employees.where((e) => e['template_id'] != null).length;
    final unassignedStaff = _employees.where((e) => e['template_id'] == null).length;

    return Scaffold(
      backgroundColor: const Color(0xFFF6FAF6),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0.5,
        title: const Text('Salary Templates (HR & Accounts)', style: TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: ElevatedButton.icon(
              onPressed: () => _showTemplateDialog(),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('New Template', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF059669),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFF059669)))
          : _error != null
          ? Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: Colors.red)),
            const SizedBox(height: 10),
            ElevatedButton(onPressed: _loadData, child: const Text('Retry')),
          ],
        ),
      )
          : RefreshIndicator(
        onRefresh: _loadData,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // 1. 4 KPI CARDS (2x2 Grid matching clean ERP style)
            LayoutBuilder(
              builder: (context, constraints) {
                final isNarrow = constraints.maxWidth < 560;
                final gap = 12.0;
                final cols = isNarrow ? 1 : (constraints.maxWidth >= 900 ? 4 : 2);
                final cardW = (constraints.maxWidth - gap * (cols - 1)) / cols;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    _buildTemplateKpiCard(
                      width: cardW,
                      count: '$totalTemplates',
                      label: 'Total Templates',
                      icon: Icons.layers_outlined,
                      iconBg: const Color(0xFFEFF6FF),
                      iconColor: const Color(0xFF0284C7),
                    ),
                    _buildTemplateKpiCard(
                      width: cardW,
                      count: '$activeTemplates',
                      label: 'Active Tiers',
                      icon: Icons.check_circle_outline_rounded,
                      iconBg: const Color(0xFFECFDF5),
                      iconColor: const Color(0xFF059669),
                    ),
                    _buildTemplateKpiCard(
                      width: cardW,
                      count: '$assignedStaff',
                      label: 'Staff Assigned',
                      icon: Icons.groups_outlined,
                      iconBg: const Color(0xFFF3E8FF),
                      iconColor: const Color(0xFF7C3AED),
                    ),
                    _buildTemplateKpiCard(
                      width: cardW,
                      count: '$unassignedStaff',
                      label: 'Unassigned Staff',
                      icon: Icons.person_outline_rounded,
                      iconBg: const Color(0xFFFFFBEB),
                      iconColor: const Color(0xFFD97706),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),

            // 2. SEARCH + ALL / ACTIVE / INACTIVE + CARDS / TABLE SWITCHER
            LayoutBuilder(
              builder: (context, constraints) {
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: constraints.maxWidth < 520 ? constraints.maxWidth : 260,
                          height: 38,
                          child: TextField(
                            onChanged: (v) => setState(() => _templateSearch = v),
                            style: const TextStyle(fontSize: 13),
                            decoration: InputDecoration(
                              hintText: 'Search template name, type...',
                              hintStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
                              prefixIcon: const Icon(Icons.search_rounded, size: 17, color: Color(0xFF94A3B8)),
                              prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                              filled: true,
                              fillColor: Colors.white,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: Color(0xFFDCE5DD)),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: Color(0xFFDCE5DD)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: Color(0xFF059669)),
                              ),
                            ),
                          ),
                        ),
                        _buildStatusFilterPill('ALL', 'All'),
                        _buildStatusFilterPill('ACTIVE', 'Active'),
                        _buildStatusFilterPill('INACTIVE', 'Inactive'),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${filteredTemplates.length} templates',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                        ),
                        const SizedBox(width: 12),
                        Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFDCE5DD)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildViewToggleBtn(
                                label: 'Table',
                                icon: Icons.view_list_rounded,
                                selected: !_isGridView,
                                onTap: () => setState(() => _isGridView = false),
                              ),
                              _buildViewToggleBtn(
                                label: 'Cards',
                                icon: Icons.grid_view_rounded,
                                selected: _isGridView,
                                onTap: () => setState(() => _isGridView = true),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),

            // 3. TABLE (DEFAULT) OR CARDS VIEW
            if (!_isGridView)
              _buildTemplatesTable(filteredTemplates)
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  final maxW = constraints.maxWidth;
                  final cols = maxW >= 1100 ? 4 : (maxW >= 720 ? 2 : 1);
                  const gap = 14.0;
                  final cardWidth = (maxW - (gap * (cols - 1))) / cols;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      ...filteredTemplates.map((t) => _buildTemplateCard(t, width: cardWidth)),
                      // _buildCreateTemplateCard(width: cardWidth),
                    ],
                  );
                },
              ),
            /* Employee Salary Templates (Preview, Switch & History) disabled
            const SizedBox(height: 24),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 10,
              children: [
                const Text('Employee Salary Templates (Preview, Switch & History)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                SizedBox(
                  width: 300,
                  height: 36,
                  child: TextField(
                    style: const TextStyle(fontSize: 13),
                    textAlignVertical: TextAlignVertical.center,
                    decoration: InputDecoration(
                      hintText: 'Search employee by name, ID...',
                      hintStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
                      prefixIcon: const Icon(Icons.search, size: 17, color: Color(0xFF94A3B8)),
                      prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                      filled: true,
                      fillColor: Colors.white,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFF0F766E)),
                      ),
                    ),
                    onChanged: (v) => setState(() => _search = v),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ...filtered.map((emp) => _buildEmployeeRow(emp)),
            */
          ],
        ),
      ),
    );
  }

  Widget _buildTemplateKpiCard({
    required double width,
    required String count,
    required String label,
    required IconData icon,
    required Color iconBg,
    required Color iconColor,
  }) {
    return SizedBox(
      width: width,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFDCE5DD)),
          boxShadow: const [
            BoxShadow(color: Color(0x0A0F172A), blurRadius: 10, offset: Offset(0, 3)),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(color: iconBg, borderRadius: BorderRadius.circular(11)),
              child: Icon(icon, color: iconColor, size: 21),
            ),
            const SizedBox(width: 14),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  count,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusFilterPill(String key, String label) {
    final active = _statusFilter == key;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: () => setState(() => _statusFilter = key),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF059669) : Colors.white,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: active ? const Color(0xFF059669) : const Color(0xFFDCE5DD)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: active ? Colors.white : const Color(0xFF475569),
          ),
        ),
      ),
    );
  }

  Widget _buildViewToggleBtn({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFECFDF5) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: selected ? const Color(0xFF059669) : const Color(0xFF64748B)),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: selected ? const Color(0xFF059669) : const Color(0xFF475569),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTemplateCard(dynamic t, {double width = 310}) {
    final active = (t['is_active'] ?? 1) == 1;
    final custom = _parseCustomAllowances(t['custom_allowances_json']);
    final empCount = t['employees_count'] ?? 0;
    final isMobile = MediaQuery.of(context).size.width < 600;

    return SizedBox(
      width: width,
      height: isMobile ? null : 325,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: active ? Colors.white : const Color(0xFFFEF2F2),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: active ? const Color(0xFFCBD5E1) : const Color(0xFFFECACA)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.03),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${t['template_name']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: Color(0xFF0F172A)),
                  ),
                ),
                InkWell(
                  onTap: () => _showTemplateDialog(existing: t),
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(Icons.edit_outlined, size: 17, color: Color(0xFF64748B)),
                  ),
                ),
                PopupMenuButton<String>(
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.more_vert, size: 18, color: Color(0xFF64748B)),
                  onSelected: (val) {
                    if (val == 'clone') _showTemplateDialog(existing: t, isClone: true);
                    if (val == 'delete') _deleteTemplate(t);
                  },
                  itemBuilder: (_) {
                    final isActive = t['is_active'] == null || t['is_active'] == 1 || t['is_active'] == true;
                    return [
                      const PopupMenuItem(value: 'clone', child: Text('Clone Template')),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(
                          isActive ? 'Deactivate Template' : 'Reactivate Template',
                          style: TextStyle(color: isActive ? const Color(0xFFD97706) : const Color(0xFF059669)),
                        ),
                      ),
                    ];
                  },
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              '${t['description'] ?? 'Standard company salary breakup'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            ),
            const Divider(height: 20, color: Color(0xFFCBD5E1)),
            _ruleRow('Basic Allowance:', '${_num(t['basic_percent']).toStringAsFixed(0)}% of Gross'),
            _ruleRow('HRA:', '${_num(t['hra_percent']).toStringAsFixed(0)}% of Basic'),
            _ruleRow('DA:', '${_num(t['da_percent'] ?? 0).toStringAsFixed(0)}% of Basic'),
            _ruleRow('Conveyance:', '₹${_num(t['conveyance_fixed']).toStringAsFixed(0)} / mo'),
            _ruleRow(
              custom.isNotEmpty ? '${custom.first['name']}:' : 'Special Allowance:',
              custom.isNotEmpty ? '₹${_num(custom.first['amount']).toStringAsFixed(0)} / mo' : 'Remaining Balance',
            ),
            if (isMobile) const SizedBox(height: 10) else const Spacer(),
            const Divider(height: 18, color: Color(0xFFCBD5E1)),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('$empCount Staff Assigned', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                InkWell(
                  onTap: () => _showRulePreviewDialog(t),
                  child: const Text(
                    'Preview Rule',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF0F766E)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _ruleRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
          Text(value, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF0F172A))),
        ],
      ),
    );
  }

  Widget _buildTemplatesTable(List<dynamic> templatesList) {
    if (templatesList.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(32),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFCBD5E1)),
        ),
        child: const Center(
          child: Text(
            'No salary templates found.',
            style: TextStyle(color: Color(0xFF64748B)),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 680) {
          return Column(
            children: templatesList.map((t) {
              final active = (t['is_active'] ?? 1) == 1;
              final empCount = int.tryParse('${t['employees_count'] ?? 0}') ?? 0;
              final descText = '${t['description'] ?? ''}'.trim();
              final ruleSub =
                  'Basic ${_num(t['basic_percent']).toStringAsFixed(0)}% • HRA ${_num(t['hra_percent']).toStringAsFixed(0)}% • DA ${_num(t['da_percent'] ?? 0).toStringAsFixed(0)}% • Conv ₹${_num(t['conveyance_fixed']).toStringAsFixed(0)}';

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: active ? Colors.white : const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: active ? const Color(0xFFCBD5E1) : const Color(0xFFFECACA)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${t['template_name'] ?? '-'}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                          decoration: BoxDecoration(
                            color: active ? const Color(0xFFECFDF5) : const Color(0xFFFEE2E2),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            active ? 'Active' : 'Inactive',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: active ? const Color(0xFF047857) : const Color(0xFFDC2626),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (descText.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        descText,
                        style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Text(
                      ruleSub,
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF0F766E)),
                    ),
                    const SizedBox(height: 10),
                    const Divider(height: 1, color: Color(0xFFCBD5E1)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => _showTemplateMembersDialog(t),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFFCBD5E1)),
                            ),
                            child: Text(
                              '$empCount Staff',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: 'Edit Template',
                          onPressed: () => _showTemplateDialog(existing: t),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                          icon: const Icon(Icons.edit_outlined, size: 18, color: Color(0xFF059669)),
                        ),
                        IconButton(
                          tooltip: 'Preview Rule',
                          onPressed: () => _showRulePreviewDialog(t),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                          icon: const Icon(Icons.visibility_outlined, size: 18, color: Color(0xFF64748B)),
                        ),
                        IconButton(
                          tooltip: 'Assign Members',
                          onPressed: () => _showAssignMembersDialog(t),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                          icon: const Icon(Icons.group_add_outlined, size: 18, color: Color(0xFF0F766E)),
                        ),
                        IconButton(
                          tooltip: (t['is_active'] == null || t['is_active'] == 1 || t['is_active'] == true) ? 'Deactivate' : 'Reactivate',
                          onPressed: () => _deleteTemplate(t),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                          icon: Icon(
                            (t['is_active'] == null || t['is_active'] == 1 || t['is_active'] == true)
                                ? Icons.pause_circle_outline
                                : Icons.check_circle_outline,
                            size: 18,
                            color: (t['is_active'] == null || t['is_active'] == 1 || t['is_active'] == true)
                                ? const Color(0xFFD97706)
                                : const Color(0xFF059669),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }).toList(),
          );
        }

        final tableWidth = constraints.maxWidth > 720 ? constraints.maxWidth : 720.0;
        return Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: tableWidth,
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
                        Expanded(
                          flex: 3,
                          child: Text(
                            'NAME',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                          ),
                        ),
                        Expanded(
                          flex: 4,
                          child: Text(
                            'DESCRIPTION',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            'EMPLOYEE COUNT',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            'STATUS',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                          ),
                        ),
                        SizedBox(
                          width: 108,
                          child: Text(
                            'ACTIONS',
                            textAlign: TextAlign.right,
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                          ),
                        ),
                      ],
                    ),
                  ),
                  ...templatesList.map((t) {
                    final active = (t['is_active'] ?? 1) == 1;
                    final empCount = int.tryParse('${t['employees_count'] ?? 0}') ?? 0;
                    final descText = '${t['description'] ?? ''}'.trim();
                    final ruleSub =
                        'Basic ${_num(t['basic_percent']).toStringAsFixed(0)}% • HRA ${_num(t['hra_percent']).toStringAsFixed(0)}% • DA ${_num(t['da_percent'] ?? 0).toStringAsFixed(0)}% • Conv ₹${_num(t['conveyance_fixed']).toStringAsFixed(0)}';

                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: active ? null : const Color(0xFFFEF2F2),
                        border: const Border(top: BorderSide(color: Color(0xFFCBD5E1))),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${t['template_name'] ?? '-'}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: active ? const Color(0xFF0F172A) : const Color(0xFF991B1B),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  ruleSub,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF0F766E)),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            flex: 4,
                            child: Text(
                              descText.isEmpty ? '-' : descText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Tooltip(
                                message: 'View assigned members',
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(6),
                                  onTap: () => _showTemplateMembersDialog(t),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                    child: Text(
                                      '$empCount',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                width: 110,
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: active ? const Color(0xFFECFDF5) : const Color(0xFFFEE2E2),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  active ? 'Active' : 'Inactive',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: active ? const Color(0xFF047857) : const Color(0xFFDC2626),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 136,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Tooltip(
                                  message: 'Edit',
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(6),
                                    onTap: () => _showTemplateDialog(existing: t),
                                    child: const Padding(
                                      padding: EdgeInsets.all(5),
                                      child: Icon(Icons.edit_outlined, size: 18, color: Color(0xFF475569)),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Tooltip(
                                  message: 'Preview Rule',
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(6),
                                    onTap: () => _showRulePreviewDialog(t),
                                    child: const Padding(
                                      padding: EdgeInsets.all(5),
                                      child: Icon(Icons.visibility_outlined, size: 18, color: Color(0xFF64748B)),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Tooltip(
                                  message: 'Assign Members',
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(6),
                                    onTap: () => _showAssignMembersDialog(t),
                                    child: const Padding(
                                      padding: EdgeInsets.all(5),
                                      child: Icon(Icons.group_add_outlined, size: 18, color: Color(0xFF0F766E)),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Tooltip(
                                  message: (t['is_active'] == null || t['is_active'] == 1 || t['is_active'] == true) ? 'Deactivate' : 'Reactivate',
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(6),
                                    onTap: () => _deleteTemplate(t),
                                    child: Padding(
                                      padding: const EdgeInsets.all(5),
                                      child: Icon(
                                        (t['is_active'] == null || t['is_active'] == 1 || t['is_active'] == true)
                                            ? Icons.pause_circle_outline
                                            : Icons.check_circle_outline,
                                        size: 18,
                                        color: (t['is_active'] == null || t['is_active'] == 1 || t['is_active'] == true)
                                            ? const Color(0xFFD97706)
                                            : const Color(0xFF059669),
                                      ),
                                    ),
                                  ),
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
          ),
        );
      },
    );
  }

  Future<void> _showTemplateMembersDialog(dynamic t) async {
    final tplId = t['template_id'];
    final members = _employees.where((e) => e['template_id'] == tplId).toList();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${t['template_name']} — Members (${members.length})'),
        content: SizedBox(
          width: 440,
          height: 360,
          child: members.isEmpty
              ? const Center(
                  child: Text(
                    'No members assigned to this template yet.',
                    style: TextStyle(color: Color(0xFF64748B)),
                  ),
                )
              : ListView.separated(
                  itemCount: members.length,
                  separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                  itemBuilder: (_, i) {
                    final e = members[i];
                    final gross = _num(e['gross_monthly'] ?? e['salary_base']);
                    return ListTile(
                      dense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      title: Text(
                        '${e['full_name'] ?? ''} (${e['emp_code'] ?? ''})',
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                      subtitle: Text(
                        '${e['designation'] ?? e['department_name'] ?? 'Staff'}',
                        style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                      ),
                      trailing: Text(
                        '₹${gross.toStringAsFixed(0)}/mo',
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: Color(0xFF0F766E)),
                      ),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _showAssignMembersDialog(t);
            },
            child: const Text('Assign Members'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _showRulePreviewDialog(dynamic t) async {
    final grossCtrl = TextEditingController(
      text: _num(t['test_gross'] ?? 35000).toStringAsFixed(0),
    );
    final custom = _parseCustomAllowances(t['custom_allowances_json']);
    final items = (t['items'] as List?) ?? [];
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final b = _calculateBreakup(
            gross: _num(grossCtrl.text),
            basicPct: _num(t['basic_percent']),
            hraPct: _num(t['hra_percent']),
            daPct: _num(t['da_percent'] ?? 0),
            convFixed: _num(t['conveyance_fixed']),
            customAllowances: custom,
            pf: t['pf_applicable'] == 1,
            esi: t['esi_applicable'] == 1,
            pt: t['pt_applicable'] == 1,
            linkedComponents: items,
          );
          return AlertDialog(
            title: Text('Preview: ${t['template_name']}'),
            content: SizedBox(
              width: 390,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: grossCtrl,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setS(() {}),
                    decoration: const InputDecoration(labelText: 'Sample Gross Salary (₹)', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  _previewBox(b),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
            ],
          );
        },
      ),
    );
  }
  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return 'EM';
    if (parts.length == 1) return parts[0].substring(0, parts[0].length >= 2 ? 2 : 1).toUpperCase();
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }

  Widget _buildEmployeeRow(dynamic emp) {
    final empId = emp['employee_id'] as int;
    final currentTplId = emp['template_id'] as int?;
    final fullName = '${emp['full_name'] ?? ''}';
    final empCode = '${emp['emp_code'] ?? ''}';
    final baseSub = '${emp['designation'] ?? emp['department_name'] ?? 'Staff'}';
    final subTitle = baseSub;
    final gross = _num(emp['gross_monthly'] ?? emp['salary_base']);
    final tplName = emp['template_name'];
    final hasTpl = tplName != null && '$tplName'.isNotEmpty;

    final avatarColors = [
      const Color(0xFF4F46E5),
      const Color(0xFF0D9488),
      const Color(0xFF7C3AED),
      const Color(0xFF0284C7),
      const Color(0xFF059669),
    ];
    final avatarColor = avatarColors[empId % avatarColors.length];
    final isMobile = MediaQuery.of(context).size.width < 600;

    if (isMobile) {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFCBD5E1)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Row 1: Checkbox + Avatar + Name/ID + Designation
            Row(
              children: [
                Checkbox(
                  value: _selectedEmpIds.contains(empId),
                  visualDensity: VisualDensity.compact,
                  onChanged: (v) => setState(() {
                    if (v == true) {
                      _selectedEmpIds.add(empId);
                    } else {
                      _selectedEmpIds.remove(empId);
                    }
                  }),
                ),
                CircleAvatar(
                  radius: 18,
                  backgroundColor: avatarColor.withValues(alpha: 0.12),
                  child: Text(
                    _initials(fullName),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: avatarColor),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            fullName,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: Color(0xFF0F172A)),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: const Color(0xFFCBD5E1)),
                            ),
                            child: Text(
                              'ID: $empCode',
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 18, color: Color(0xFFCBD5E1)),

            // Row 2: Monthly Gross + Status Badge
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Monthly Gross', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                    const SizedBox(height: 2),
                    Text(
                      '₹${gross.toStringAsFixed(2)}',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: Color(0xFF0F172A)),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: hasTpl ? const Color(0xFFECFDF5) : const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: hasTpl ? const Color(0xFFA7F3D0) : const Color(0xFFFDE68A)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: hasTpl ? const Color(0xFF10B981) : const Color(0xFFD97706),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        hasTpl ? '$tplName' : 'Custom / Not assigned',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: hasTpl ? const Color(0xFF047857) : const Color(0xFFB45309),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Row 3: Template Dropdown + View Breakup + History
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 38,
                    child: DropdownButtonFormField<int>(
                      key: ValueKey('m_tpl_${empId}_$currentTplId'),
                      initialValue: _templates.any((t) => t['template_id'] == currentTplId) ? currentTplId : null,
                      hint: const Text('Select Template', style: TextStyle(fontSize: 12.5)),
                      isDense: true,
                      isExpanded: true,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                      ),
                      items: _templates
                          .map<DropdownMenuItem<int>>(
                            (t) => DropdownMenuItem(value: t['template_id'], child: Text('${t['template_name']}', style: const TextStyle(fontSize: 12.5))),
                      )
                          .toList(),
                      onChanged: (val) {
                        if (val != null) _applyTemplate(emp, val);
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'View Breakup',
                  icon: const Icon(Icons.visibility_outlined, size: 20, color: Color(0xFF64748B)),
                  onPressed: () => _showEmployeeBreakup(emp),
                ),
                IconButton(
                  tooltip: 'Template History',
                  icon: const Icon(Icons.history, size: 20, color: Color(0xFF64748B)),
                  onPressed: () => _showEmployeeHistory(emp),
                ),
              ],
            ),
          ],
        ),
      );
    }

    // 💻 DESKTOP VIEW (existing return Container(...) waisa hi rahega)

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      child: Row(
        children: [
          Checkbox(
            value: _selectedEmpIds.contains(empId),
            visualDensity: VisualDensity.compact,
            onChanged: (v) => setState(() {
              if (v == true) {
                _selectedEmpIds.add(empId);
              } else {
                _selectedEmpIds.remove(empId);
              }
            }),
          ),
          CircleAvatar(
            radius: 18,
            backgroundColor: avatarColor.withValues(alpha: 0.12),
            child: Text(
              _initials(fullName),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: avatarColor),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(fullName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: Color(0xFF0F172A))),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: Text('ID: $empCode', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Color(0xFF475569))),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(subTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: Row(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Monthly Gross', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                    const SizedBox(height: 2),
                    Text('₹${gross.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: Color(0xFF0F172A))),
                  ],
                ),
                Container(
                  height: 28,
                  width: 1,
                  margin: const EdgeInsets.symmetric(horizontal: 14),
                  color: const Color(0xFFE2E8F0),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Current Status', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                    const SizedBox(height: 3),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: hasTpl ? const Color(0xFFECFDF5) : const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: hasTpl ? const Color(0xFFA7F3D0) : const Color(0xFFFDE68A)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: hasTpl ? const Color(0xFF10B981) : const Color(0xFFD97706),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            hasTpl ? '$tplName' : 'Custom / Not assigned',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: hasTpl ? const Color(0xFF047857) : const Color(0xFFB45309),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(
            width: 185,
            height: 36,
            child: DropdownButtonFormField<int>(
              key: ValueKey('d_tpl_${empId}_$currentTplId'),
              initialValue: _templates.any((t) => t['template_id'] == currentTplId) ? currentTplId : null,
              hint: const Text('Select Template', style: TextStyle(fontSize: 12.5)),
              isDense: true,
              decoration: InputDecoration(
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
              ),
              items: _templates
                  .map<DropdownMenuItem<int>>(
                    (t) => DropdownMenuItem(value: t['template_id'], child: Text('${t['template_name']}', style: const TextStyle(fontSize: 12.5))),
              )
                  .toList(),
              onChanged: (val) {
                if (val != null) _applyTemplate(emp, val);
              },
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'View Breakup',
            icon: const Icon(Icons.visibility_outlined, size: 19, color: Color(0xFF64748B)),
            onPressed: () => _showEmployeeBreakup(emp),
          ),
          IconButton(
            tooltip: 'Template History',
            icon: const Icon(Icons.history, size: 19, color: Color(0xFF64748B)),
            onPressed: () => _showEmployeeHistory(emp),
          ),
        ],
      ),
    );
  }

  // Widget _buildCreateTemplateCard({double width = 310}) {
  //   return SizedBox(
  //     width: width,
  //     height: 325,
  //     child: InkWell(
  //       onTap: () => _showTemplateDialog(),
  //       borderRadius: BorderRadius.circular(14),
  //       child: CustomPaint(
  //         painter: _DashedBorderPainter(
  //           color: const Color(0xFFCBD5E1),
  //           radius: 14,
  //         ),
  //         child: Container(
  //           padding: const EdgeInsets.all(24),
  //           decoration: BoxDecoration(
  //             color: Colors.white.withValues(alpha: 0.6),
  //             borderRadius: BorderRadius.circular(14),
  //           ),
  //           child: Column(
  //             mainAxisAlignment: MainAxisAlignment.center,
  //             children: [
  //               Container(
  //                 width: 44,
  //                 height: 44,
  //                 decoration: BoxDecoration(
  //                   color: Colors.white,
  //                   shape: BoxShape.circle,
  //                   border: Border.all(color: const Color(0xFFCBD5E1)),
  //                 ),
  //                 child: const Icon(Icons.add, size: 22, color: Color(0xFF64748B)),
  //               ),
  //               const SizedBox(height: 14),
  //               const Text(
  //                 'Create Custom Tier',
  //                 style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: Color(0xFF0F172A)),
  //               ),
  //               const SizedBox(height: 6),
  //               const Text(
  //                 'Add customized compensation\nmatrix for specialized roles',
  //                 textAlign: TextAlign.center,
  //                 style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B), height: 1.4),
  //               ),
  //             ],
  //           ),
  //         ),
  //       ),
  //     ),
  //   );
  // }
}

class _DashedBorderPainter extends CustomPainter {
  final Color color;
  final double radius;

  _DashedBorderPainter({required this.color, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;

    final rrect = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    final path = Path()..addRRect(rrect);
    const dashWidth = 6.0;
    const dashSpace = 4.0;

    for (final metric in path.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        final next = (distance + dashWidth).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance += dashWidth + dashSpace;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorderPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}
