import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/network/api_client.dart';
import '../../core/network/session_manager.dart';
import '../../core/utils/phone_country_codes.dart';
import '../03_dashboard/admin_dashboard_screen.dart';

class AdminProfileSetupScreen extends StatefulWidget {
  final String companyName;
  final String adminEmail;
  final String role;
  final String initialName;
  final int? userId;
  final int? companyId;
  final Map<String, dynamic> permissions;

  const AdminProfileSetupScreen({
    super.key,
    required this.companyName,
    required this.adminEmail,
    required this.role,
    required this.initialName,
    this.userId,
    this.companyId,
    required this.permissions,
  });

  @override
  State<AdminProfileSetupScreen> createState() => _AdminProfileSetupScreenState();
}

class _AdminProfileSetupScreenState extends State<AdminProfileSetupScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  final _empCodeCtrl = TextEditingController(text: 'ADM-001');
  final _desigCtrl = TextEditingController(text: 'System Administrator');
  final _deptCtrl = TextEditingController(text: 'Management');
  final _phoneCtrl = TextEditingController();
  final _salaryCtrl = TextEditingController(text: '0');
  final _casualCtrl = TextEditingController(text: '12');
  final _sickCtrl = TextEditingController(text: '8');
  final _paidCtrl = TextEditingController(text: '15');

  DateTime _joinDate = DateTime.now();
  String _selectedPhoneCountryCode = '+91';
  String _weeklyOff = 'Sunday';
  String _employmentType = 'Permanent';
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _empCodeCtrl.dispose();
    _desigCtrl.dispose();
    _deptCtrl.dispose();
    _phoneCtrl.dispose();
    _salaryCtrl.dispose();
    _casualCtrl.dispose();
    _sickCtrl.dispose();
    _paidCtrl.dispose();
    super.dispose();
  }

  void _goToDashboard() {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => AdminDashboardScreen(
          companyName: widget.companyName,
          adminEmail: widget.adminEmail,
          role: widget.role,
        ),
      ),
    );
  }

  Future<void> _saveAndContinue() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final res = await ApiClient.post(
        Uri.parse('${ApiClient.baseUrl}/auth/complete-admin-profile'),
        body: jsonEncode({
          'full_name': _nameCtrl.text.trim(),
          'emp_code': _empCodeCtrl.text.trim().toUpperCase(),
          'designation': _desigCtrl.text.trim(),
          'department_name': _deptCtrl.text.trim(),
          'phone': _phoneCtrl.text.trim().isEmpty
              ? ''
              : '$_selectedPhoneCountryCode ${_phoneCtrl.text.trim()}',
          'join_date': _joinDate.toIso8601String().split('T')[0],
          'salary_base': double.tryParse(_salaryCtrl.text.trim()) ?? 0,
          'weekly_off': _weeklyOff,
          'employment_type': _employmentType,
          'leave_balance_casual': int.tryParse(_casualCtrl.text.trim()) ?? 12,
          'leave_balance_sick': int.tryParse(_sickCtrl.text.trim()) ?? 8,
          'leave_balance_paid': int.tryParse(_paidCtrl.text.trim()) ?? 15,
        }),
      );

      final decoded = jsonDecode(res.body);
      if (res.statusCode == 200 && decoded['success'] == true) {
        final data = decoded['data'] as Map<String, dynamic>? ?? {};
        await SessionManager.saveSession(
          token: (data['token'] ?? '').toString(),
          email: widget.adminEmail,
          fullName: (data['fullName'] ?? _nameCtrl.text.trim()).toString(),
          role: widget.role,
          companyName: widget.companyName,
          userId: widget.userId,
          companyId: widget.companyId,
          employeeId: int.tryParse(data['employee_id']?.toString() ?? ''),
          permissions: widget.permissions,
        );
        if (!mounted) return;
        _goToDashboard();
        return;
      }

      setState(() {
        _error = decoded['message']?.toString() ?? 'Failed to save profile.';
        _saving = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Network error: $e';
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    const em = Color(0xFF0F9D6E);
    const ink = Color(0xFF101714);
    const muted = Color(0xFF64748B);
    const border = Color(0xFFE2E8F0);

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAF9),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Container(
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: border),
                  boxShadow: const [
                    BoxShadow(color: Color(0x0D000000), blurRadius: 20, offset: Offset(0, 8)),
                  ],
                ),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: const Color(0xFFDFF3EA),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.badge_outlined, color: em),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Complete Your Admin Profile',
                                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: ink),
                                ),
                                Text(
                                  '${widget.companyName} · ${widget.adminEmail}',
                                  style: const TextStyle(fontSize: 13, color: muted),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Enter your employee details if you want your salary, leaves, and attendance tracked, or skip to continue as an account-only admin.',
                        style: TextStyle(fontSize: 13, color: muted),
                      ),
                      const SizedBox(height: 20),
                      if (_error != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          margin: const EdgeInsets.only(bottom: 16),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFDEBE8),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(_error!, style: const TextStyle(color: Color(0xFFE5483B), fontSize: 13)),
                        ),
                      ],
                      _rowFields([
                        _input('Full Name *', _nameCtrl, required: true),
                        _input('Employee Code *', _empCodeCtrl, required: true),
                      ]),
                      const SizedBox(height: 12),
                      _rowFields([
                        _input('Designation', _desigCtrl),
                        _input('Department', _deptCtrl),
                      ]),
                      const SizedBox(height: 12),
                      _rowFields([
                        _input('Monthly Base Salary (₹)', _salaryCtrl, isNumber: true),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 102,
                              child: DropdownButtonFormField<String>(
                                initialValue: _selectedPhoneCountryCode,
                                isExpanded: true,
                                decoration: InputDecoration(
                                  labelText: 'Code',
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                items: kPhoneCountryCodes
                                    .map((c) => DropdownMenuItem<String>(
                                          value: c.code,
                                          child: Text(c.shortLabel, overflow: TextOverflow.ellipsis),
                                        ))
                                    .toList(),
                                onChanged: (val) {
                                  if (val != null) {
                                    setState(() {
                                      _selectedPhoneCountryCode = val;
                                      clampPhoneControllerToCountry(_phoneCtrl, val);
                                    });
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(child: _input('Phone Number', _phoneCtrl, isPhone: true)),
                          ],
                        ),
                      ]),
                      const SizedBox(height: 12),
                      _rowFields([
                        InkWell(
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _joinDate,
                              firstDate: DateTime(2010),
                              lastDate: DateTime(2035),
                            );
                            if (picked != null) setState(() => _joinDate = picked);
                          },
                          child: InputDecorator(
                            decoration: InputDecoration(
                              labelText: 'Joining Date',
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            child: Text(_joinDate.toIso8601String().split('T')[0]),
                          ),
                        ),
                      ]),
                      const SizedBox(height: 12),
                      _rowFields([
                        DropdownButtonFormField<String>(
                          initialValue: _employmentType,
                          decoration: InputDecoration(
                            labelText: 'Employment Type',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          items: const ['Permanent', 'Contract', 'Probation']
                              .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                              .toList(),
                          onChanged: (v) => setState(() => _employmentType = v ?? 'Permanent'),
                        ),
                        DropdownButtonFormField<String>(
                          initialValue: _weeklyOff,
                          decoration: InputDecoration(
                            labelText: 'Weekly Off',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          items: const ['Sunday', 'Saturday', 'Monday']
                              .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                              .toList(),
                          onChanged: (v) => setState(() => _weeklyOff = v ?? 'Sunday'),
                        ),
                      ]),
                      const SizedBox(height: 12),
                      _rowFields([
                        _input('Casual Leaves', _casualCtrl, isNumber: true),
                        _input('Sick Leaves', _sickCtrl, isNumber: true),
                        _input('Paid Leaves', _paidCtrl, isNumber: true),
                      ]),
                      const SizedBox(height: 22),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: _saving ? null : _goToDashboard,
                            child: const Text('Skip for Now', style: TextStyle(color: muted, fontWeight: FontWeight.w600)),
                          ),
                          const SizedBox(width: 12),
                          ElevatedButton.icon(
                            onPressed: _saving ? null : _saveAndContinue,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: em,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            icon: _saving
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                  )
                                : const Icon(Icons.check_circle_outline, size: 18),
                            label: Text(_saving ? 'Saving...' : 'Save & Enter Dashboard'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _rowFields(List<Widget> children) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 460) {
          return Column(
            children: [
              for (int i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(height: 12),
                children[i],
              ],
            ],
          );
        }
        return Row(
          children: [
            for (int i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(width: 12),
              Expanded(child: children[i]),
            ],
          ],
        );
      },
    );
  }

  Widget _input(
    String label,
    TextEditingController ctrl, {
    bool required = false,
    bool isNumber = false,
    bool isPhone = false,
  }) {
    return TextFormField(
      controller: ctrl,
      keyboardType: isPhone
          ? TextInputType.phone
          : (isNumber ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text),
      inputFormatters: isPhone
          ? [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(
                phoneDigitRangeForCountry(_selectedPhoneCountryCode).max,
              ),
            ]
          : (isNumber
              ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))]
              : null),
      validator: (v) {
        final text = (v ?? '').trim();
        if (required && text.isEmpty) return 'Required';
        if (isPhone &&
            text.isNotEmpty &&
            !isValidPhoneForCountry(text, _selectedPhoneCountryCode)) {
          return phoneLengthErrorMessage(_selectedPhoneCountryCode);
        }
        return null;
      },
      decoration: InputDecoration(
        labelText: label,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}
