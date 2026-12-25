import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/network/api_client.dart';
import '../../core/theme/enterprise_theme.dart';
import '../../core/theme/theme_controller.dart';
import '../../core/widgets/app_dropdown.dart';
import 'attendance_master_screen.dart';

class AttendanceSettingsScreen extends StatefulWidget {
  const AttendanceSettingsScreen({super.key});

  @override
  State<AttendanceSettingsScreen> createState() => _AttendanceSettingsScreenState();
}

class _AttendanceSettingsScreenState extends State<AttendanceSettingsScreen> {
  static String get _apiHost => ApiClient.apiHost;

  bool _isLoading = true;
  bool _isSaving = false;

  // 1. Shift & Auto Absent/Present
  final _shiftStartCtrl = TextEditingController(text: '09:00');
  final _shiftEndCtrl = TextEditingController(text: '18:00');
  final _graceMinsCtrl = TextEditingController(text: '30');
  String _noPunchDefaultStatus = 'Absent';
  String _weeklyOffStatus = 'Weekly Off';
  String _leaveOverrideStatus = 'On Leave';

  // 2. Late Mark Rule
  bool _enableLateRule = true;
  bool _enableWarningQuota = true;
  final _warningLimitCtrl = TextEditingController(text: '3');
  String _latePenaltyAction = 'Half-Day';

  // 3. Half Day / Full Day & Missing Out-Punch
  bool _enableWorkingHoursRule = true;
  final _fullDayHoursCtrl = TextEditingController(text: '8');
  final _workingHoursGraceCtrl = TextEditingController(text: '0');
  final _halfDayHoursCtrl = TextEditingController(text: '4');
  String _belowHalfDayStatus = 'Absent';
  String _missingOutStatus = 'Missing';

  // 4. Early Going Rule
  bool _enableEarlyGoing = true;
  final _earlyGraceCtrl = TextEditingController(text: '15');
  String _earlyGoingAction = 'Half-Day';

  // 5. Overtime (OT) Rule
  bool _enableAutoOvertime = false;
  final _otBufferCtrl = TextEditingController(text: '30');
  final _otMultiplierCtrl = TextEditingController(text: '1.5');
  final _otFixedRateCtrl = TextEditingController(text: '0');

  // 6. Leave & Payroll Integration
  bool _enableLeaveIntegration = true;
  bool _autoSyncPayrollDeduction = false;
  String _recalcScope = 'current_month'; // 'current_month', 'future_only', 'custom_date'
  DateTime _recalcFromDate = DateTime(DateTime.now().year, DateTime.now().month, 1);

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _shiftStartCtrl.dispose();
    _shiftEndCtrl.dispose();
    _graceMinsCtrl.dispose();
    _warningLimitCtrl.dispose();
    _fullDayHoursCtrl.dispose();
    _workingHoursGraceCtrl.dispose();
    _halfDayHoursCtrl.dispose();
    _earlyGraceCtrl.dispose();
    _otBufferCtrl.dispose();
    _otMultiplierCtrl.dispose();
    _otFixedRateCtrl.dispose();
    super.dispose();
  }

  String _formatHours(dynamic minutesVal, String fallback) {
    final mins = int.tryParse((minutesVal ?? '').toString());
    if (mins == null || mins <= 0) return fallback;
    return (mins / 60).toStringAsFixed(mins % 60 == 0 ? 0 : 1);
  }

  Future<void> _loadSettings() async {
    setState(() => _isLoading = true);
    try {
      final res = await ApiClient.get(Uri.parse('$_apiHost/api/hr/attendance-settings'));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['data'] != null) {
          final s = data['data'];
          _shiftStartCtrl.text = (s['shift_start'] ?? '09:00').toString();
          _shiftEndCtrl.text = (s['shift_end'] ?? '18:00').toString();
          _graceMinsCtrl.text = (s['grace_minutes'] ?? 30).toString();
          _noPunchDefaultStatus = (s['no_punch_default_status'] ?? 'Absent').toString();
          _weeklyOffStatus = (s['weekly_off_status'] ?? 'Weekly Off').toString();
          _leaveOverrideStatus = (s['leave_override_status'] ?? 'On Leave').toString();

          _enableLateRule = (s['enable_late_rule'] ?? 1) == 1;
          _enableWarningQuota = (s['enable_late_warning_quota'] ?? 1) == 1;
          _warningLimitCtrl.text = (s['late_warning_limit'] ?? 3).toString();
          _latePenaltyAction = (s['late_penalty_action'] ?? 'Half-Day').toString();

          _enableWorkingHoursRule = (s['enable_working_hours_rule'] ?? 1) == 1;
          _fullDayHoursCtrl.text = _formatHours(s['full_day_minutes'], '8');
          _workingHoursGraceCtrl.text = (s['working_hours_grace_minutes'] ?? 0).toString();
          _halfDayHoursCtrl.text = _formatHours(s['half_day_minutes'], '4');
          _belowHalfDayStatus = (s['below_half_day_status'] ?? 'Absent').toString();
          _missingOutStatus = (s['missing_out_punch_status'] ?? 'Missing').toString();

          _enableEarlyGoing = (s['enable_early_going_rule'] ?? 1) == 1;
          _earlyGraceCtrl.text = (s['early_going_grace_minutes'] ?? 15).toString();
          _earlyGoingAction = (s['early_going_action'] ?? 'Half-Day').toString();

          _enableAutoOvertime = (s['enable_auto_overtime'] ?? 1) == 1;
          _otBufferCtrl.text = (s['overtime_buffer_minutes'] ?? 30).toString();
          _otMultiplierCtrl.text = (s['overtime_rate_multiplier'] ?? 1.5).toString();
          _otFixedRateCtrl.text = (s['overtime_fixed_hourly_rate'] ?? 0).toString();

          _enableLeaveIntegration = (s['enable_leave_integration'] ?? 1) == 1;
          _autoSyncPayrollDeduction = (s['auto_sync_payroll_deduction'] ?? 1) == 1;
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _saveSettings() async {
    setState(() => _isSaving = true);
    try {
      final fullHours = double.tryParse(_fullDayHoursCtrl.text.trim()) ?? 8.0;
      final halfHours = double.tryParse(_halfDayHoursCtrl.text.trim()) ?? 4.0;
      final res = await ApiClient.post(
        Uri.parse('$_apiHost/api/hr/attendance-settings'),
        body: jsonEncode({
          'shift_start': _shiftStartCtrl.text.trim(),
          'shift_end': _shiftEndCtrl.text.trim(),
          'grace_minutes': int.tryParse(_graceMinsCtrl.text.trim()) ?? 30,
          'no_punch_default_status': _noPunchDefaultStatus,
          'weekly_off_status': _weeklyOffStatus,
          'leave_override_status': _leaveOverrideStatus,
          'enable_late_rule': _enableLateRule ? 1 : 0,
          'enable_late_warning_quota': _enableWarningQuota ? 1 : 0,
          'late_warning_limit': int.tryParse(_warningLimitCtrl.text.trim()) ?? 3,
          'late_penalty_action': _latePenaltyAction,
          'enable_working_hours_rule': _enableWorkingHoursRule ? 1 : 0,
          'full_day_minutes': (fullHours * 60).round(),
          'working_hours_grace_minutes': int.tryParse(_workingHoursGraceCtrl.text.trim()) ?? 0,
          'half_day_minutes': (halfHours * 60).round(),
          'below_half_day_status': _belowHalfDayStatus,
          'missing_out_punch_status': _missingOutStatus,
          'enable_early_going_rule': _enableEarlyGoing ? 1 : 0,
          'early_going_grace_minutes': int.tryParse(_earlyGraceCtrl.text.trim()) ?? 15,
          'early_going_action': _earlyGoingAction,
          'enable_auto_overtime': _enableAutoOvertime ? 1 : 0,
          'overtime_buffer_minutes': int.tryParse(_otBufferCtrl.text.trim()) ?? 30,
          'overtime_rate_multiplier': double.tryParse(_otMultiplierCtrl.text.trim()) ?? 1.5,
          'overtime_fixed_hourly_rate': double.tryParse(_otFixedRateCtrl.text.trim()) ?? 0.0,
          'enable_leave_integration': _enableLeaveIntegration ? 1 : 0,
          'auto_sync_payroll_deduction': _autoSyncPayrollDeduction ? 1 : 0,
          'recalculate': _recalcScope != 'future_only',
          'recalculate_from': _recalcScope == 'current_month'
              ? '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-01'
              : (_recalcScope == 'custom_date'
              ? '${_recalcFromDate.year}-${_recalcFromDate.month.toString().padLeft(2, '0')}-${_recalcFromDate.day.toString().padLeft(2, '0')}'
              : null),
        }),
      );
      final data = jsonDecode(res.body);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(data['message'] ?? 'Settings saved!'),
            backgroundColor: res.statusCode == 200 ? EnterpriseColors.emerald : Colors.redAccent,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.redAccent),
        );
      }
    }
    if (mounted) setState(() => _isSaving = false);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: ThemeController.isDarkMode,
      builder: (context, isDark, _) {
        final bg = isDark ? const Color(0xFF0B1120) : Colors.white;
        final cardBg = isDark ? const Color(0xFF111827) : EnterpriseColors.surface;
        final borderColor = isDark ? Colors.white12 : EnterpriseColors.border;
        final textTitle = isDark ? Colors.white : EnterpriseColors.textPrimary;
        final textSub = isDark ? Colors.white60 : EnterpriseColors.textSecondary;

        final isMobile = MediaQuery.sizeOf(context).width < 650;
        final mobileInk = isDark ? Colors.white : const Color(0xFF101714);
        final mobileMuted = isDark ? Colors.white60 : const Color(0xFF6F7A73);
        final mobileLine = isDark ? Colors.white12 : const Color(0xFFCBD5E1);

        return DefaultTabController(
          length: 2,
          child: Scaffold(
            backgroundColor: isMobile && !isDark ? const Color(0xFFF1F5F9) : bg,
            appBar: AppBar(
              title: Text(
                isMobile ? 'Attendance Settings' : 'Attendance Setting & Rules',
                style: TextStyle(
                  color: isMobile ? mobileInk : textTitle,
                  fontWeight: isMobile ? FontWeight.w800 : FontWeight.w700,
                  fontSize: isMobile ? 18 : 17,
                ),
              ),
              backgroundColor: isMobile && !isDark ? Colors.white : cardBg,
              foregroundColor: isMobile ? mobileInk : textTitle,
              elevation: 0,
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(49),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TabBar(
                      labelColor: isMobile ? mobileInk : EnterpriseColors.emerald,
                      unselectedLabelColor: isMobile ? mobileMuted : textSub,
                      indicatorColor: isMobile ? const Color(0xFF16A34A) : EnterpriseColors.emerald,
                      indicatorWeight: isMobile ? 3 : 2.5,
                      labelStyle: TextStyle(fontWeight: isMobile ? FontWeight.w700 : FontWeight.w600, fontSize: 13.5),
                      tabs: [
                        Tab(text: isMobile ? 'Attendance rules' : 'Attendance Rules'),
                        Tab(text: isMobile ? 'Attendance master' : 'Attendance Master'),
                      ],
                    ),
                    Divider(height: 1, color: isMobile ? mobileLine : borderColor),
                  ],
                ),
              ),
            ),
            body: TabBarView(
              children: [
                _isLoading
                    ? const Center(child: CircularProgressIndicator(color: EnterpriseColors.emerald))
                    : SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(isMobile ? 16 : 24, isMobile ? 16 : 24, isMobile ? 16 : 24, isMobile ? 96 : 24),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 860),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 1. SHIFT & AUTO ABSENT / PRESENT
                          _sectionCard(
                            isMobile: isMobile,
                            cardBg: cardBg,
                            borderColor: isMobile ? mobileLine : borderColor,
                            title: '1. Shift Timings & Auto Absent / Present',
                            subtitle: 'Configure office shift timings and default status when no punch is recorded.',
                            textTitle: isMobile ? mobileInk : textTitle,
                            textSub: isMobile ? mobileMuted : textSub,
                            child: _responsiveFields(
                              isMobile: isMobile,
                              children: [
                                _field('Shift Start (HH:mm)', _shiftStartCtrl, isMobile ? mobileInk : textTitle, isMobile ? mobileLine : borderColor, isMobile: isMobile),
                                _field('Shift End (HH:mm)', _shiftEndCtrl, isMobile ? mobileInk : textTitle, isMobile ? mobileLine : borderColor, isMobile: isMobile),
                                _field('Grace Minutes', _graceMinsCtrl, isMobile ? mobileInk : textTitle, isMobile ? mobileLine : borderColor, isNumber: true, isMobile: isMobile),
                                _dropdown(
                                  label: 'No Punch Rule',
                                  value: _noPunchDefaultStatus,
                                  items: const ['Absent', 'Present'],
                                  cardBg: cardBg,
                                  textTitle: isMobile ? mobileInk : textTitle,
                                  textSub: isMobile ? mobileMuted : textSub,
                                  borderColor: isMobile ? mobileLine : borderColor,
                                  isMobile: isMobile,
                                  onChanged: (v) => setState(() => _noPunchDefaultStatus = v ?? 'Absent'),
                                ),
                                _dropdown(
                                  label: 'Weekly Off Status',
                                  value: _weeklyOffStatus,
                                  items: const ['Weekly Off', 'Present'],
                                  cardBg: cardBg,
                                  textTitle: isMobile ? mobileInk : textTitle,
                                  textSub: isMobile ? mobileMuted : textSub,
                                  borderColor: isMobile ? mobileLine : borderColor,
                                  isMobile: isMobile,
                                  onChanged: (v) => setState(() => _weeklyOffStatus = v ?? 'Weekly Off'),
                                ),
                                _dropdown(
                                  label: 'Approved Leave Status',
                                  value: _leaveOverrideStatus,
                                  items: const ['On Leave', 'Present'],
                                  cardBg: cardBg,
                                  textTitle: isMobile ? mobileInk : textTitle,
                                  textSub: isMobile ? mobileMuted : textSub,
                                  borderColor: isMobile ? mobileLine : borderColor,
                                  isMobile: isMobile,
                                  onChanged: (v) => setState(() => _leaveOverrideStatus = v ?? 'On Leave'),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(height: isMobile ? 18 : 16),

                          // 2. LATE MARK RULE
                          _sectionCard(
                            isMobile: isMobile,
                            cardBg: cardBg,
                            borderColor: isMobile ? mobileLine : borderColor,
                            title: '2. Late Mark Rule & Warning Quota',
                            subtitle: 'Set monthly late warning allowances after grace time and the penalty once exhausted.',
                            textTitle: isMobile ? mobileInk : textTitle,
                            textSub: isMobile ? mobileMuted : textSub,
                            child: Column(
                              children: [
                                _ruleToggle(
                                  isMobile: isMobile,
                                  title: isMobile ? 'Late mark check' : 'Enable Late Mark Check',
                                  subtitle: 'Mark check-ins after Shift Start + Grace Minutes as Late.',
                                  value: _enableLateRule,
                                  textTitle: isMobile ? mobileInk : textTitle,
                                  textSub: isMobile ? mobileMuted : textSub,
                                  onChanged: (v) => setState(() => _enableLateRule = v),
                                ),
                                if (_enableLateRule) ...[
                                  const SizedBox(height: 8),
                                  _ruleToggle(
                                    isMobile: isMobile,
                                    title: isMobile ? 'Late warning quota' : 'Enable Late Warning Quota -> Penalty',
                                    subtitle: 'After exhausting allowed warnings (e.g. 3 lates), apply the chosen penalty action.',
                                    value: _enableWarningQuota,
                                    textTitle: isMobile ? mobileInk : textTitle,
                                    textSub: isMobile ? mobileMuted : textSub,
                                    onChanged: (v) => setState(() => _enableWarningQuota = v),
                                  ),
                                  if (_enableWarningQuota) ...[
                                    const SizedBox(height: 10),
                                    _responsiveFields(
                                      isMobile: isMobile,
                                      children: [
                                        _field('Allowed Warnings / Month (e.g. 3 or 4)', _warningLimitCtrl, isMobile ? mobileInk : textTitle, isMobile ? mobileLine : borderColor, isNumber: true, isMobile: isMobile),
                                        _dropdown(
                                          label: 'Action After Quota Ends',
                                          value: _latePenaltyAction,
                                          items: const ['Half-Day', 'Short Leave', 'Absent', 'Late'],
                                          cardBg: cardBg,
                                          textTitle: isMobile ? mobileInk : textTitle,
                                          textSub: isMobile ? mobileMuted : textSub,
                                          borderColor: isMobile ? mobileLine : borderColor,
                                          isMobile: isMobile,
                                          onChanged: (v) => setState(() => _latePenaltyAction = v ?? 'Half-Day'),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ],
                            ),
                          ),
                          SizedBox(height: isMobile ? 18 : 16),

                          // 3. HALF DAY / FULL DAY & MISSING OUT-PUNCH
                          _sectionCard(
                            isMobile: isMobile,
                            cardBg: cardBg,
                            borderColor: isMobile ? mobileLine : borderColor,
                            title: '3. Half-Day / Full-Day & Missing Punch Rules',
                            subtitle: 'Configure minimum working hours for Full-Day/Half-Day, grace buffer, and missing out-punch behavior.',
                            textTitle: isMobile ? mobileInk : textTitle,
                            textSub: isMobile ? mobileMuted : textSub,
                            child: Column(
                              children: [
                                _ruleToggle(
                                  isMobile: isMobile,
                                  title: isMobile ? 'Working hours rule' : 'Enable Full-Day / Half-Day Working Hours Rule',
                                  subtitle: 'Check total worked hours between punch-in and punch-out against Full-Day and Half-Day thresholds.',
                                  value: _enableWorkingHoursRule,
                                  textTitle: isMobile ? mobileInk : textTitle,
                                  textSub: isMobile ? mobileMuted : textSub,
                                  onChanged: (v) => setState(() => _enableWorkingHoursRule = v),
                                ),
                                const SizedBox(height: 10),
                                _responsiveFields(
                                  isMobile: isMobile,
                                  children: [
                                    if (_enableWorkingHoursRule) ...[
                                      _field('Full Day Min Hours (e.g. 8 or 9)', _fullDayHoursCtrl, isMobile ? mobileInk : textTitle, isMobile ? mobileLine : borderColor, isNumber: true, isMobile: isMobile),
                                      _field('Full Day Grace Minutes (e.g. 15)', _workingHoursGraceCtrl, isMobile ? mobileInk : textTitle, isMobile ? mobileLine : borderColor, isNumber: true, isMobile: isMobile),
                                      _field('Half Day Min Hours (e.g. 4)', _halfDayHoursCtrl, isMobile ? mobileInk : textTitle, isMobile ? mobileLine : borderColor, isNumber: true, isMobile: isMobile),
                                      _dropdown(
                                        label: 'Below Half-Day Action',
                                        value: _belowHalfDayStatus,
                                        items: const ['Absent', 'Half-Day'],
                                        cardBg: cardBg,
                                        textTitle: isMobile ? mobileInk : textTitle,
                                        textSub: isMobile ? mobileMuted : textSub,
                                        borderColor: isMobile ? mobileLine : borderColor,
                                        isMobile: isMobile,
                                        onChanged: (v) => setState(() => _belowHalfDayStatus = v ?? 'Absent'),
                                      ),
                                    ],
                                    _dropdown(
                                      label: 'Missing Out-Punch Rule',
                                      value: _missingOutStatus,
                                      items: const ['Missing', 'Half-Day', 'Absent', 'Present'],
                                      cardBg: cardBg,
                                      textTitle: isMobile ? mobileInk : textTitle,
                                      textSub: isMobile ? mobileMuted : textSub,
                                      borderColor: isMobile ? mobileLine : borderColor,
                                      isMobile: isMobile,
                                      onChanged: (v) => setState(() => _missingOutStatus = v ?? 'Missing'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          SizedBox(height: isMobile ? 18 : 16),

                          // 4. EARLY GOING RULE
                          _sectionCard(
                            isMobile: isMobile,
                            cardBg: cardBg,
                            borderColor: isMobile ? mobileLine : borderColor,
                            title: '4. Early Going Rule',
                            subtitle: 'Configure action when an employee leaves before the shift end time.',
                            textTitle: isMobile ? mobileInk : textTitle,
                            textSub: isMobile ? mobileMuted : textSub,
                            child: Column(
                              children: [
                                _ruleToggle(
                                  isMobile: isMobile,
                                  title: isMobile ? 'Early going check' : 'Enable Early Going Check',
                                  subtitle: isMobile ? 'Track employees who leave before shift end.' : null,
                                  value: _enableEarlyGoing,
                                  textTitle: isMobile ? mobileInk : textTitle,
                                  textSub: isMobile ? mobileMuted : textSub,
                                  onChanged: (v) => setState(() => _enableEarlyGoing = v),
                                ),
                                if (_enableEarlyGoing) ...[
                                  const SizedBox(height: 10),
                                  _responsiveFields(
                                    isMobile: isMobile,
                                    children: [
                                      _field('Early Grace Minutes (before Shift End)', _earlyGraceCtrl, isMobile ? mobileInk : textTitle, isMobile ? mobileLine : borderColor, isNumber: true, isMobile: isMobile),
                                      _dropdown(
                                        label: 'Early Going Action',
                                        value: _earlyGoingAction,
                                        items: const ['Half-Day', 'Late', 'Ignore'],
                                        cardBg: cardBg,
                                        textTitle: isMobile ? mobileInk : textTitle,
                                        textSub: isMobile ? mobileMuted : textSub,
                                        borderColor: isMobile ? mobileLine : borderColor,
                                        isMobile: isMobile,
                                        onChanged: (v) => setState(() => _earlyGoingAction = v ?? 'Half-Day'),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          SizedBox(height: isMobile ? 18 : 16),

                          // 5. OVERTIME (OT) RULE
                          _sectionCard(
                            isMobile: isMobile,
                            cardBg: cardBg,
                            borderColor: isMobile ? mobileLine : borderColor,
                            title: '5. Overtime (OT) Rule & Rate',
                            subtitle: 'Configure overtime start buffer and hourly pay rate multiplier after shift end.',
                            textTitle: isMobile ? mobileInk : textTitle,
                            textSub: isMobile ? mobileMuted : textSub,
                            child: Column(
                              children: [
                                _ruleToggle(
                                  isMobile: isMobile,
                                  title: 'Auto-Calculate Overtime (OT)',
                                  subtitle: null,
                                  value: _enableAutoOvertime,
                                  textTitle: isMobile ? mobileInk : textTitle,
                                  textSub: isMobile ? mobileMuted : textSub,
                                  onChanged: (v) => setState(() => _enableAutoOvertime = v),
                                ),
                                if (_enableAutoOvertime) ...[
                                  const SizedBox(height: 10),
                                  _responsiveFields(
                                    isMobile: isMobile,
                                    children: [
                                      _field('OT Buffer Minutes', _otBufferCtrl, isMobile ? mobileInk : textTitle, isMobile ? mobileLine : borderColor, isNumber: true, isMobile: isMobile),
                                      _field('OT Multiplier (e.g. 1.5x)', _otMultiplierCtrl, isMobile ? mobileInk : textTitle, isMobile ? mobileLine : borderColor, isNumber: true, isMobile: isMobile),
                                      _field('Fixed OT Rate (₹/hr, 0 = Auto)', _otFixedRateCtrl, isMobile ? mobileInk : textTitle, isMobile ? mobileLine : borderColor, isNumber: true, isMobile: isMobile),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          SizedBox(height: isMobile ? 18 : 16),

                          // 6. LEAVE & PAYROLL INTEGRATION
                          _sectionCard(
                            isMobile: isMobile,
                            cardBg: cardBg,
                            borderColor: isMobile ? mobileLine : borderColor,
                            isLast: isMobile,
                            title: '6. Leave Balance & Payroll Integration',
                            subtitle: 'Connect approved leaves with attendance and sync absences/half-days with payroll deductions.',
                            textTitle: isMobile ? mobileInk : textTitle,
                            textSub: isMobile ? mobileMuted : textSub,
                            child: Column(
                              children: [
                                _ruleToggle(
                                  isMobile: isMobile,
                                  title: 'Sync Approved Leaves with Biometric Logs ("On Leave")',
                                  subtitle: 'Approved leave days will automatically show as "On Leave" instead of Absent.',
                                  value: _enableLeaveIntegration,
                                  textTitle: isMobile ? mobileInk : textTitle,
                                  textSub: isMobile ? mobileMuted : textSub,
                                  onChanged: (v) => setState(() => _enableLeaveIntegration = v),
                                ),
                                if (isMobile) const SizedBox(height: 8),
                                _ruleToggle(
                                  isMobile: isMobile,
                                  title: 'Auto-Sync Attendance Deductions to Employee Payroll',
                                  subtitle: 'Automatically update monthly salary deductions based on Absent and Half-Day counts.',
                                  value: _autoSyncPayrollDeduction,
                                  textTitle: isMobile ? mobileInk : textTitle,
                                  textSub: isMobile ? mobileMuted : textSub,
                                  onChanged: (v) => setState(() => _autoSyncPayrollDeduction = v),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),

                          AppDropdown<String>(
                            label: 'Apply Rule Changes To',
                            icon: Icons.rule_rounded,
                            value: _recalcScope,
                            showSearch: false,
                            isDark: Theme.of(context).brightness == Brightness.dark,
                            items: [
                              const AppDropdownItem(
                                value: 'current_month',
                                label: 'Current Month Only (Recommended)',
                              ),
                              const AppDropdownItem(
                                value: 'future_only',
                                label: 'Future Uploads Only (No Past Recalculation)',
                              ),
                              AppDropdownItem(
                                value: 'custom_date',
                                label: _recalcScope == 'custom_date'
                                    ? 'From Specific Date (${_recalcFromDate.year}-${_recalcFromDate.month.toString().padLeft(2, '0')}-${_recalcFromDate.day.toString().padLeft(2, '0')})'
                                    : 'From Specific Date...',
                              ),
                            ],
                            onChanged: (v) async {
                              if (v == null) return;
                              if (v == 'custom_date') {
                                final picked = await showDatePicker(
                                  context: context,
                                  initialDate: _recalcFromDate,
                                  firstDate: DateTime(2020),
                                  lastDate: DateTime(2035),
                                );
                                if (picked != null) {
                                  setState(() {
                                    _recalcScope = v;
                                    _recalcFromDate = picked;
                                  });
                                }
                              } else {
                                setState(() => _recalcScope = v);
                              }
                            },
                          ),
                          const SizedBox(height: 12),

                          SizedBox(
                            width: double.infinity,
                            height: 48,
                            child: ElevatedButton.icon(
                              onPressed: _isSaving ? null : _saveSettings,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: isMobile ? const Color(0xFF16A34A) : EnterpriseColors.emerald,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: isMobile
                                    ? const StadiumBorder()
                                    : RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(EnterpriseRadius.md),
                                      ),
                              ),
                              icon: _isSaving
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                    )
                                  : const Icon(Icons.sync_rounded, size: 18),
                              label: Text(
                                isMobile ? 'Save rules & recalculate' : 'Save All Rules & Recalculate Biometric Logs',
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const AttendanceMasterScreen(embedded: true),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _sectionCard({
    required Color cardBg,
    required Color borderColor,
    required String title,
    required String subtitle,
    required Color textTitle,
    required Color textSub,
    required Widget child,
    bool isMobile = false,
    bool isLast = false,
  }) {
    if (isMobile) {
      return Container(
        padding: const EdgeInsets.only(bottom: 20),
        decoration: isLast
            ? null
            : BoxDecoration(
                border: Border(bottom: BorderSide(color: borderColor)),
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(color: textTitle, fontSize: 16.5, fontWeight: FontWeight.w800)),
            const SizedBox(height: 3),
            Text(subtitle, style: TextStyle(color: textSub, fontSize: 12.5)),
            const SizedBox(height: 14),
            child,
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: EnterpriseTheme.card(
        color: cardBg,
        borderColor: borderColor,
        radius: EnterpriseRadius.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(color: textTitle, fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 3),
          Text(subtitle, style: TextStyle(color: textSub, fontSize: 12)),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }

  Widget _ruleToggle({
    required bool isMobile,
    required String title,
    required String? subtitle,
    required bool value,
    required Color textTitle,
    required Color textSub,
    required ValueChanged<bool> onChanged,
  }) {
    if (isMobile) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(color: textTitle, fontWeight: FontWeight.w700, fontSize: 14)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(subtitle, style: TextStyle(color: textSub, fontSize: 12.5)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Switch.adaptive(
              value: value,
              activeTrackColor: const Color(0xFF16A34A),
              activeThumbColor: Colors.white,
              onChanged: onChanged,
            ),
          ],
        ),
      );
    }

    return CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      activeColor: EnterpriseColors.emerald,
      title: Text(title, style: TextStyle(color: textTitle, fontWeight: FontWeight.w600, fontSize: 14)),
      subtitle: subtitle != null ? Text(subtitle, style: TextStyle(color: textSub, fontSize: 12)) : null,
      value: value,
      onChanged: (v) => onChanged(v ?? true),
    );
  }

  Widget _dropdown({
    required String label,
    required String value,
    required List<String> items,
    required Color cardBg,
    required Color textTitle,
    required Color textSub,
    required Color borderColor,
    required ValueChanged<String?> onChanged,
    bool isMobile = false,
  }) {
    final safeValue = items.contains(value) ? value : items.first;
    return AppDropdown<String>(
      label: label,
      icon: Icons.tune_rounded,
      value: safeValue,
      showSearch: false,
      isDark: Theme.of(context).brightness == Brightness.dark,
      height: isMobile ? 48 : 46,
      items: items
          .map((e) => AppDropdownItem<String>(value: e, label: e))
          .toList(),
      onChanged: onChanged,
    );
  }

  Widget _field(
    String label,
    TextEditingController ctrl,
    Color textColor,
    Color borderColor, {
    bool isNumber = false,
    bool isMobile = false,
  }) {
    final radius = isMobile ? 14.0 : 12.0;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final labelColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);
    final fillColor = isDark ? const Color(0xFF0F172A) : Colors.white;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: labelColor,
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: isMobile ? 48 : 46,
          child: TextField(
            controller: ctrl,
            keyboardType: isNumber ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
            style: TextStyle(color: textColor, fontSize: 14),
            decoration: InputDecoration(
              filled: true,
              fillColor: fillColor,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(radius)),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(radius),
                borderSide: BorderSide(color: borderColor),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(radius),
                borderSide: BorderSide(color: isMobile ? const Color(0xFF16A34A) : EnterpriseColors.emerald, width: 1.5),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _responsiveFields({required bool isMobile, required List<Widget> children}) {
    if (isMobile) {
      return Column(
        children: [
          for (int i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            children[i],
          ],
        ],
      );
    }
    const maxPerRow = 3;
    if (children.length <= 4) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (int i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(child: children[i]),
          ],
        ],
      );
    }
    final rows = <List<Widget>>[];
    for (int i = 0; i < children.length; i += maxPerRow) {
      rows.add(children.sublist(i, (i + maxPerRow).clamp(0, children.length)));
    }
    return Column(
      children: [
        for (int r = 0; r < rows.length; r++) ...[
          if (r > 0) const SizedBox(height: 12),
          Row(
            children: [
              for (int c = 0; c < maxPerRow; c++) ...[
                if (c > 0) const SizedBox(width: 12),
                if (c < rows[r].length)
                  Expanded(child: rows[r][c])
                else
                  const Expanded(child: SizedBox.shrink()),
              ],
            ],
          ),
        ],
      ],
    );
  }
}
