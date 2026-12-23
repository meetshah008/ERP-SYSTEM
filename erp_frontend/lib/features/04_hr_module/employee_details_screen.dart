import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../core/theme/theme_controller.dart';
import '../../core/widgets/botanical_background.dart';
import '../../core/network/session_manager.dart';
import '../../core/network/api_client.dart';
import 'employee_edit_screen.dart';

class EmployeeDetailsScreen extends StatefulWidget {
  final dynamic employeeId;

  /// When an Employee opens their own profile from Employee Directory, only
  /// the profile/lifecycle tabs are relevant. HR/Admin keep the full view.
  final bool selfProfileOnly;

  const EmployeeDetailsScreen({
    super.key,
    required this.employeeId,
    this.selfProfileOnly = false,
  });

  @override
  State<EmployeeDetailsScreen> createState() => _EmployeeDetailsScreenState();
}

class _EmployeeDetailsScreenState extends State<EmployeeDetailsScreen>
    with SingleTickerProviderStateMixin {
  static String get _apiHost => ApiClient.apiHost;
  late TabController _tabController;
  bool _isLoading = true;
  bool _isSavingPermissions = false;
  bool _isSuperAdmin = false;
  bool _canManageStaff = false;
  bool _canOverrideAttendance = false;
  Map<String, dynamic> _data = {};
  List<dynamic> _departments = [];

  // System Access & Permissions StateF
  late Map<String, bool> _permissions;
  String _selectedRole = 'Employee';
  bool _userActive = true;

  // Attendance & Biometric Filter State
  int _attMonth = DateTime.now().month;
  int _attYear = DateTime.now().year;
  DateTimeRange? _attCustomRange;
  List<dynamic> _employeeAttendanceList = [];
  bool _isLoadingAttendance = false;

  static const List<String> _attMonthNames = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  @override
  void initState() {
    super.initState();
    _permissions = {};
    _initScreen();
  }

  Future<void> _initScreen() async {
    setState(() => _isLoading = true);
    await _checkUserPermissions();
    final targetLength = widget.selfProfileOnly ? 2 : (_canManageStaff ? 5 : 4);
    _tabController = TabController(length: targetLength, vsync: this);
    await _fetchFullProfile(setLoadingState: false);
    if (mounted) {
      setState(() => _isLoading = false);
      _fetchEmployeeAttendance();
    }
  }

  Future<void> _checkUserPermissions() async {
    final session = await SessionManager.getUserSession();
    final roleStr = (session['role'] ?? session['role_name'] ?? '')
        .toString()
        .toLowerCase();
    final isSuper = roleStr.contains('admin') || roleStr.contains('executive');
    _isSuperAdmin = isSuper;
    final allowed =
        isSuper || await SessionManager.hasPermission('hr_manage_staff');
    final allowedOverride =
        isSuper || await SessionManager.hasPermission('attendance_override');
    _canManageStaff = allowed;
    _canOverrideAttendance = allowedOverride;
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  // 1. Fetch Full Profile
  Future<void> _fetchFullProfile({bool setLoadingState = true}) async {
    if (setLoadingState) setState(() => _isLoading = true);
    try {
      final res = await ApiClient.get(
        Uri.parse(
          '$_apiHost/api/hr/employees/${widget.employeeId}/full-profile',
        ),
      );
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        if (json['success'] == true) {
          _data = json['data'] ?? {};
          final emp = _data['employee'] ?? {};
          final perms = _data['permissions'] ?? {};

          _permissions = Map<String, bool>.from(
            perms.map((k, v) => MapEntry(k.toString(), v == true)),
          );
          _selectedRole = emp['role_name'] ?? 'Employee';
          _userActive = emp['user_active'] == 1 || emp['user_active'] == true;

          final att = (_data['attendance'] as List?) ?? [];
          if (att.isNotEmpty && att[0]['work_date'] != null) {
            try {
              final d = DateTime.tryParse(att[0]['work_date'].toString());
              if (d != null) {
                _attYear = d.year;
              
              }
            } catch (_) {}
          }
        }
      }

      // Fetch departments for edit modal
      try {
        final deptRes = await ApiClient.get(
          Uri.parse('$_apiHost/api/hr/departments'),
        );
        if (deptRes.statusCode == 200) {
          final deptJson = jsonDecode(deptRes.body);
          _departments = deptJson['data'] ?? [];
        }
      } catch (_) {}
    } catch (e) {
      debugPrint('Error fetching profile: $e');
    }
    if (setLoadingState && mounted) {
      setState(() => _isLoading = false);
      _fetchEmployeeAttendance();
    }
  }

  // 1.1 Fetch Attendance
  Future<void> _fetchEmployeeAttendance() async {
    setState(() => _isLoadingAttendance = true);
    try {
      String url =
          '$_apiHost/api/hr/attendance?employee_id=${widget.employeeId}&';
      if (_attCustomRange != null) {
        final start = _attCustomRange!.start.toIso8601String().split('T')[0];
        final end = _attCustomRange!.end.toIso8601String().split('T')[0];
        url += 'start_date=$start&end_date=$end';
      } else {
        if (_attMonth > 0) {
          url += 'month=$_attMonth&year=$_attYear';
        } else {
          url += 'year=$_attYear';
        }
      }

      final res = await ApiClient.get(Uri.parse(url));
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        if (json['success'] == true) {
          setState(() {
            _employeeAttendanceList = json['data'] ?? [];
          });
        }
      }
    } catch (e) {
      debugPrint('Error fetching attendance: $e');
    }
    if (mounted) setState(() => _isLoadingAttendance = false);
  }

  String _formatWorkDuration(
    dynamic minutes, [
    String? inTime,
    String? outTime,
  ]) {
    final m = int.tryParse(minutes?.toString() ?? '0') ?? 0;
    if (m > 0) {
      final hours = m ~/ 60;
      final mins = m % 60;
      return '${hours}h ${mins}m';
    }

    // Agar database se minutes 0 aaye, toh In Time aur Out Time se khud calculate karega
    if (inTime != null &&
        outTime != null &&
        inTime != '--:--' &&
        outTime != '--:--') {
      try {
        final inParts = inTime.split(':');
        final outParts = outTime.split(':');
        if (inParts.length >= 2 && outParts.length >= 2) {
          int inH = int.parse(inParts[0]);
          int inM = int.parse(inParts[1]);
          int outH = int.parse(outParts[0]);
          int outM = int.parse(outParts[1]);

          // Agar out time in time se chota hai (jaise 06:00 vs 09:00), toh 6 PM (18:00) hai
          if (outH < inH && outH < 12) {
            outH += 12; // 6 + 12 = 18:00
          }

          int diff = (outH * 60 + outM) - (inH * 60 + inM);
          if (diff > 0) {
            final hours = diff ~/ 60;
            final mins = diff % 60;
            return '${hours}h ${mins}m';
          }
        }
      } catch (_) {}
    }
    return '--';
  }

  // 1.2 Manual Attendance Override
  void _openEditAttendanceDialog(dynamic row) {
    final attendanceId = row['attendance_id'];
    String selectedStatus = row['status'] ?? 'Present';
    final inCtrl = TextEditingController(
      text:
          row['check_in_time'] ??
          (row['check_in'] != null
              ? row['check_in'].toString().split('T').last.substring(0, 8)
              : ''),
    );
    final outCtrl = TextEditingController(
      text:
          row['check_out_time'] ??
          (row['check_out'] != null
              ? row['check_out'].toString().split('T').last.substring(0, 8)
              : ''),
    );
    bool isSaving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final isDark = ThemeController.isDarkMode.value;
          final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
          final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
          final textSub = isDark ? Colors.white60 : const Color(0xFF64748B);
          final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);

          return Dialog(
            backgroundColor: dialogBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            child: Container(
              width: 420,
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF59E0B)
                              .withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.edit_calendar_rounded,
                          color: Color(0xFFF59E0B),
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Manual Attendance Override',
                              style: TextStyle(
                                color: textTitle,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              'Date: ${row['work_date']?.toString().split('T')[0]}',
                              style: TextStyle(color: textSub, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const Divider(height: 24),
                  Text(
                    'Attendance Status',
                    style: TextStyle(
                      color: textTitle,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.05)
                          : const Color(0xFFFFFFFF),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: cardBorder),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: selectedStatus,
                        isExpanded: true,
                        dropdownColor: dialogBg,
                        style: TextStyle(color: textTitle, fontSize: 13),
                        items: ['Present', 'Late', 'Half-Day', 'Absent']
                            .map(
                              (s) => DropdownMenuItem(value: s, child: Text(s)),
                            )
                            .toList(),
                        onChanged: (val) {
                          if (val != null)
                            setDialogState(() => selectedStatus = val);
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Check-In Time',
                              style: TextStyle(
                                color: textTitle,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            TextField(
                              controller: inCtrl,
                              style: TextStyle(color: textTitle, fontSize: 13),
                              decoration: InputDecoration(
                                hintText: '09:00:00',
                                hintStyle: TextStyle(
                                  color: textSub,
                                  fontSize: 11,
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 10,
                                ),
                                filled: true,
                                fillColor: isDark
                                    ? Colors.white.withValues(alpha: 0.05)
                                    : const Color(0xFFFFFFFF),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide(color: cardBorder),
                                ),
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
                            Text(
                              'Check-Out Time',
                              style: TextStyle(
                                color: textTitle,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            TextField(
                              controller: outCtrl,
                              style: TextStyle(color: textTitle, fontSize: 13),
                              decoration: InputDecoration(
                                hintText: '18:00:00',
                                hintStyle: TextStyle(
                                  color: textSub,
                                  fontSize: 11,
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 10,
                                ),
                                filled: true,
                                fillColor: isDark
                                    ? Colors.white.withValues(alpha: 0.05)
                                    : const Color(0xFFFFFFFF),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide(color: cardBorder),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      foregroundColor: Colors.white,
                      minimumSize: const Size(double.infinity, 45),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      elevation: 0,
                    ),
                    onPressed: isSaving
                        ? null
                        : () async {
                            setDialogState(() => isSaving = true);
                            try {
                              final res = await ApiClient.put(
                                Uri.parse(
                                  '$_apiHost/api/hr/attendance/$attendanceId',
                                ),
                                headers: {'Content-Type': 'application/json'},
                                body: jsonEncode({
                                  'status': selectedStatus,
                                  'check_in': inCtrl.text.trim(),
                                  'check_out': outCtrl.text.trim(),
                                }),
                              );
                              final json = jsonDecode(res.body);
                              if (res.statusCode == 200 &&
                                  json['success'] == true) {
                                Navigator.pop(ctx);
                                _fetchEmployeeAttendance();
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      json['message'] ?? 'Record updated!',
                                    ),
                                    backgroundColor: const Color(0xFF059669),
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                              } else {
                                setDialogState(() => isSaving = false);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      json['message'] ?? 'Update failed',
                                    ),
                                    backgroundColor: Colors.redAccent,
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                              }
                            } catch (e) {
                              setDialogState(() => isSaving = false);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Error: $e'),
                                  backgroundColor: Colors.redAccent,
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                          },
                    child: Text(
                      isSaving ? 'Saving Changes...' : 'Save Override Changes',
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // 2. Save Permissions & Roles
  Future<void> _savePermissions() async {
    final session = await SessionManager.getUserSession();
    final roleStr = (session['role'] ?? session['role_name'] ?? '')
        .toString()
        .toLowerCase();
    final isSuper = roleStr.contains('admin') || roleStr.contains('executive');
    if (!isSuper && !_isSuperAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Access Denied: Only Super Admin can modify system permissions!',
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }
    setState(() => _isSavingPermissions = true);
    try {
      final res = await ApiClient.put(
        Uri.parse(
          '$_apiHost/api/hr/employees/${widget.employeeId}/permissions',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'permissions': _permissions,
          'user_active': _userActive,
          'role_name': _selectedRole,
          'caller_role':
              session['role'] ?? session['role_name'] ?? 'Super Admin',
        }),
      );

      final json = jsonDecode(res.body);

      if (res.statusCode == 200 && json['success'] == true) {
        final myEmpId = int.tryParse(
          '${session['employeeId'] ?? session['employee_id'] ?? ''}',
        );
        if (myEmpId != null && myEmpId == widget.employeeId) {
          await SessionManager.savePermissions(_permissions);
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Row(
                children: [
                  const Icon(Icons.check_circle, color: Colors.white, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      json['message'] ?? 'Permissions saved successfully!',
                    ),
                  ),
                ],
              ),
              backgroundColor: const Color(0xFF059669),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(json['message'] ?? 'Error saving permissions'),
              backgroundColor: Colors.redAccent,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Connection error: $e'),
            backgroundColor: Colors.redAccent,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
    if (mounted) setState(() => _isSavingPermissions = false);
  }

  // 3. Create Login Modal
  void _openCreateLoginDialog() {
    final emp = _data['employee'] ?? {};
    final formKey = GlobalKey<FormState>();
    final emailCtrl = TextEditingController(text: emp['email'] ?? '');
    final passCtrl = TextEditingController(text: '123456');
    final String selectedRole = emp['role_name'] ?? emp['role'] ?? 'Employee';
    String selectedStatus = 'Active';
    bool isSaving = false;
    bool obscurePass = true;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final isDark = ThemeController.isDarkMode.value;
          final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
          final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
          final textSub = isDark
              ? const Color(0xFF94A3B8)
              : const Color(0xFF64748B);
          final borderColor = isDark
              ? Colors.white.withValues(alpha: 0.1)
              : const Color(0xFFE2E8F0);

          return Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 24,
            ),
            child: Container(
              width: 440,
              decoration: BoxDecoration(
                color: dialogBg,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: borderColor),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.5 : 0.15),
                    blurRadius: 30,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 16,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.03)
                            : const Color(0xFFFFFFFF),
                        border: Border(bottom: BorderSide(color: borderColor)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF059669)
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.vpn_key_rounded,
                              color: Color(0xFF10B981),
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Create ERP Login Account',
                                  style: TextStyle(
                                    color: titleColor,
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  'For ${emp['full_name'] ?? 'Staff Member'}',
                                  style: TextStyle(
                                    color: textSub,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded),
                            color: textSub,
                            onPressed: isSaving
                                ? null
                                : () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(20),
                      child: Form(
                        key: formKey,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildTextField(
                              'Login Email / Username',
                              emailCtrl,
                              Icons.email_outlined,
                              isDark,
                              required: true,
                              readOnly: (emp['email'] ?? '').toString().trim().isNotEmpty,
                              hint: 'e.g. staff@company.com',
                            ),
                            const SizedBox(height: 12),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Initial Password',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: isDark
                                        ? Colors.white70
                                        : const Color(0xFF475569),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                TextFormField(
                                  controller: passCtrl,
                                  obscureText: obscurePass,
                                  validator: (v) => v!.trim().isEmpty
                                      ? 'Password is required'
                                      : (v.trim().length < 6
                                            ? 'Min 6 characters'
                                            : null),
                                  style: TextStyle(
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A),
                                    fontSize: 13,
                                  ),
                                  decoration: InputDecoration(
                                    hintText: 'Enter password',
                                    prefixIcon: Icon(
                                      Icons.lock_outline,
                                      color: isDark
                                          ? Colors.white54
                                          : Colors.black45,
                                      size: 17,
                                    ),
                                    suffixIcon: IconButton(
                                      icon: Icon(
                                        obscurePass
                                            ? Icons.visibility_off_outlined
                                            : Icons.visibility_outlined,
                                        size: 17,
                                      ),
                                      onPressed: () => setDialogState(
                                        () => obscurePass = !obscurePass,
                                      ),
                                    ),
                                    filled: true,
                                    fillColor: isDark
                                        ? Colors.white.withValues(alpha: 0.05)
                                        : const Color(0xFFF1F5F9),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 11,
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: BorderSide(
                                        color: isDark
                                            ? Colors.white12
                                            : Colors.black12,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            _buildDropdownField<String>(
                              label: 'Account Status',
                              value: selectedStatus,
                              items: const [
                                DropdownMenuItem(
                                  value: 'Active',
                                  child: Text('Active (Can login immediately)'),
                                ),
                                DropdownMenuItem(
                                  value: 'Frozen',
                                  child: Text('Frozen (Temporary hold)'),
                                ),
                                DropdownMenuItem(
                                  value: 'Banned',
                                  child: Text('Banned (Access blocked)'),
                                ),
                              ],
                              onChanged: (val) => setDialogState(
                                () => selectedStatus = val ?? 'Active',
                              ),
                              icon: Icons.toggle_on_outlined,
                              isDark: isDark,
                            ),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.02)
                            : const Color(0xFFFFFFFF),
                        border: Border(top: BorderSide(color: borderColor)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: isSaving
                                ? null
                                : () => Navigator.pop(ctx),
                            child: Text(
                              'Cancel',
                              style: TextStyle(color: textSub),
                            ),
                          ),
                          const SizedBox(width: 10),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF059669),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              elevation: 0,
                            ),
                            icon: isSaving
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.check_rounded, size: 16),
                            label: Text(
                              isSaving
                                  ? 'Creating...'
                                  : 'Create & Link Account',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            onPressed: isSaving
                                ? null
                                : () async {
                                    if (!formKey.currentState!.validate())
                                      return;
                                    setDialogState(() => isSaving = true);
                                    try {
                                      final res = await ApiClient.post(
                                        Uri.parse(
                                          '$_apiHost/api/hr/employees/${widget.employeeId}/create-login',
                                        ),
                                        headers: {
                                          'Content-Type': 'application/json',
                                        },
                                        body: jsonEncode({
                                          'email': emailCtrl.text.trim(),
                                          'password': passCtrl.text.trim(),
                                          'role_name': selectedRole,
                                          'status': selectedStatus,
                                        }),
                                      );
                                      final json = jsonDecode(res.body);
                                      if (res.statusCode == 201 &&
                                          json['success'] == true) {
                                        Navigator.pop(ctx);
                                        _fetchFullProfile();
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              json['message'] ??
                                                  'Login created!',
                                            ),
                                            backgroundColor: const Color(
                                              0xFF059669,
                                            ),
                                            behavior: SnackBarBehavior.floating,
                                          ),
                                        );
                                      } else {
                                        setDialogState(() => isSaving = false);
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              json['message'] ??
                                                  'Creation failed',
                                            ),
                                            backgroundColor: Colors.redAccent,
                                            behavior: SnackBarBehavior.floating,
                                          ),
                                        );
                                      }
                                    } catch (e) {
                                      setDialogState(() => isSaving = false);
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text('Error: $e'),
                                          backgroundColor: Colors.redAccent,
                                          behavior: SnackBarBehavior.floating,
                                        ),
                                      );
                                    }
                                  },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // 3B. Reset Password Modal
  void _openResetPasswordDialog() {
    final emp = _data['employee'] ?? {};
    final formKey = GlobalKey<FormState>();
    final newPassCtrl = TextEditingController();
    final confirmPassCtrl = TextEditingController();
    bool isSaving = false;
    bool obscureNew = true;
    bool obscureConfirm = true;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final isDark = ThemeController.isDarkMode.value;
          final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
          final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
          final textSub = isDark
              ? const Color(0xFF94A3B8)
              : const Color(0xFF64748B);
          final borderColor = isDark
              ? Colors.white.withValues(alpha: 0.1)
              : const Color(0xFFE2E8F0);

          return Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 24,
            ),
            child: Container(
              width: 440,
              decoration: BoxDecoration(
                color: dialogBg,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: borderColor),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.5 : 0.15),
                    blurRadius: 30,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 16,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.03)
                            : const Color(0xFFFFFFFF),
                        border: Border(bottom: BorderSide(color: borderColor)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF3B82F6)
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.lock_reset_rounded,
                              color: Color(0xFF3B82F6),
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Reset Login Password',
                                  style: TextStyle(
                                    color: titleColor,
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  'For ${emp['full_name'] ?? 'Staff Member'} (${emp['user_email'] ?? 'Account'})',
                                  style: TextStyle(
                                    color: textSub,
                                    fontSize: 11.5,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded),
                            color: textSub,
                            onPressed: isSaving
                                ? null
                                : () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(20),
                      child: Form(
                        key: formKey,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'New Password *',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: isDark
                                        ? Colors.white70
                                        : const Color(0xFF475569),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                TextFormField(
                                  controller: newPassCtrl,
                                  obscureText: obscureNew,
                                  validator: (v) {
                                    if (v == null || v.trim().isEmpty) {
                                      return 'Password is required';
                                    }
                                    if (v.trim().length < 6) {
                                      return 'Minimum 6 characters required';
                                    }
                                    return null;
                                  },
                                  style: TextStyle(
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A),
                                    fontSize: 13,
                                  ),
                                  decoration: InputDecoration(
                                    hintText: 'Enter new password',
                                    prefixIcon: Icon(
                                      Icons.lock_outline,
                                      color: isDark
                                          ? Colors.white54
                                          : Colors.black45,
                                      size: 17,
                                    ),
                                    suffixIcon: IconButton(
                                      icon: Icon(
                                        obscureNew
                                            ? Icons.visibility_off_outlined
                                            : Icons.visibility_outlined,
                                        size: 17,
                                      ),
                                      onPressed: () => setDialogState(
                                        () => obscureNew = !obscureNew,
                                      ),
                                    ),
                                    filled: true,
                                    fillColor: isDark
                                        ? Colors.white.withValues(alpha: 0.05)
                                        : const Color(0xFFF1F5F9),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 11,
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: BorderSide(
                                        color: isDark
                                            ? Colors.white12
                                            : Colors.black12,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Confirm New Password *',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: isDark
                                        ? Colors.white70
                                        : const Color(0xFF475569),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                TextFormField(
                                  controller: confirmPassCtrl,
                                  obscureText: obscureConfirm,
                                  validator: (v) {
                                    if (v == null || v.trim().isEmpty) {
                                      return 'Please confirm password';
                                    }
                                    if (v.trim() != newPassCtrl.text.trim()) {
                                      return 'Passwords do not match';
                                    }
                                    return null;
                                  },
                                  style: TextStyle(
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A),
                                    fontSize: 13,
                                  ),
                                  decoration: InputDecoration(
                                    hintText: 'Re-enter new password',
                                    prefixIcon: Icon(
                                      Icons.lock_outline,
                                      color: isDark
                                          ? Colors.white54
                                          : Colors.black45,
                                      size: 17,
                                    ),
                                    suffixIcon: IconButton(
                                      icon: Icon(
                                        obscureConfirm
                                            ? Icons.visibility_off_outlined
                                            : Icons.visibility_outlined,
                                        size: 17,
                                      ),
                                      onPressed: () => setDialogState(
                                        () => obscureConfirm = !obscureConfirm,
                                      ),
                                    ),
                                    filled: true,
                                    fillColor: isDark
                                        ? Colors.white.withValues(alpha: 0.05)
                                        : const Color(0xFFF1F5F9),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 11,
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: BorderSide(
                                        color: isDark
                                            ? Colors.white12
                                            : Colors.black12,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.02)
                            : const Color(0xFFFFFFFF),
                        border: Border(top: BorderSide(color: borderColor)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: isSaving
                                ? null
                                : () => Navigator.pop(ctx),
                            child: Text(
                              'Cancel',
                              style: TextStyle(color: textSub),
                            ),
                          ),
                          const SizedBox(width: 10),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF2563EB),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              elevation: 0,
                            ),
                            icon: isSaving
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.check_rounded, size: 16),
                            label: Text(
                              isSaving ? 'Updating...' : 'Update Password',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            onPressed: isSaving
                                ? null
                                : () async {
                                    if (!formKey.currentState!.validate()) {
                                      return;
                                    }
                                    setDialogState(() => isSaving = true);
                                    try {
                                      final res = await ApiClient.post(
                                        Uri.parse(
                                          '$_apiHost/api/hr/employees/${widget.employeeId}/reset-password',
                                        ),
                                        headers: {
                                          'Content-Type': 'application/json',
                                        },
                                        body: jsonEncode({
                                          'new_password': newPassCtrl.text
                                              .trim(),
                                        }),
                                      );
                                      final json = jsonDecode(res.body);
                                      if (res.statusCode == 200 &&
                                          json['success'] == true) {
                                        Navigator.pop(ctx);
                                        _fetchFullProfile();
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              json['message'] ?? 'Password updated successfully!',
                                            ),
                                            backgroundColor: const Color(
                                              0xFF059669,
                                            ),
                                            behavior: SnackBarBehavior.floating,
                                          ),
                                        );
                                      } else {
                                        setDialogState(() => isSaving = false);
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              json['message'] ??
                                                  'Failed to reset password',
                                            ),
                                            backgroundColor: Colors.redAccent,
                                            behavior: SnackBarBehavior.floating,
                                          ),
                                        );
                                      }
                                    } catch (e) {
                                      setDialogState(() => isSaving = false);
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text('Error: $e'),
                                          backgroundColor: Colors.redAccent,
                                          behavior: SnackBarBehavior.floating,
                                        ),
                                      );
                                    }
                                  },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // 4. Edit Profile Details Screen (Zero Popups Dedicated Full Screen)
  Future<void> _openEditDetailsDialog() async {
    if (!_canManageStaff) return;
    final updated = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => EmployeeEditScreen(
          employeeId: widget.employeeId,
          initialData: _data,
          onEmployeeUpdated: _fetchFullProfile,
        ),
      ),
    );
    if (updated == true) {
      _fetchFullProfile();
    }
  }

  // ================= 🏗️ BUILD MAIN VIEW =================
  @override
  Widget build(BuildContext context) {
    final isDark = ThemeController.isDarkMode.value;
    final isMobile = MediaQuery.of(context).size.width < 768;

    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);

    final emp = _data['employee'] ?? {};
    final name = emp['full_name'] ?? 'Staff Member';
    final initial = name.isNotEmpty ? name[0].toUpperCase() : 'E';
    final status = (emp['status'] ?? 'active').toString().toLowerCase();

    Color statusColor = const Color(0xFF10B981);
    String statusText = 'ACTIVE';
    if (status == 'suspended') {
      statusColor = const Color(0xFFF59E0B);
      statusText = 'ACCESS BANNED';
    } else if (status == 'terminated') {
      statusColor = Colors.redAccent;
      statusText = 'TERMINATED';
    }

    // ==========================================
    // 📱 MOBILE VIEW: Clean Native Slate Layout (No Heavy Wallpaper)
    // ==========================================
    if (isMobile) {
      return Scaffold(
        key: const ValueKey('emp_details_mobile_scaffold'),
        backgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
        body: SafeArea(
          child: _isLoading
              ? const Center(
                  child: CircularProgressIndicator(color: Color(0xFF059669)),
                )
              : NestedScrollView(
                  headerSliverBuilder: (BuildContext context, bool innerBoxIsScrolled) {
                    return [
                      SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 1.1 TOP BAR (Clean White Minimal Style)
                            Container(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                        color: isDark ? const Color(0xFF0F172A) : Colors.white,
                        child: Row(
                          children: [
                            InkWell(
                              onTap: () => Navigator.pop(context),
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? const Color(0xFF1E293B)
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: cardBorder),
                                ),
                                child: Icon(
                                  Icons.arrow_back_rounded,
                                  size: 20,
                                  color: textTitle,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Employee profile',
                                style: TextStyle(
                                  color: textTitle,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.3,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (_canManageStaff) ...[
                              const SizedBox(width: 8),
                              SizedBox(
                                height: 34,
                                child: ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF059669),
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(horizontal: 14),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    elevation: 0,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: _isSavingPermissions
                                      ? null
                                      : _savePermissions,
                                  child: _isSavingPermissions
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : const Text(
                                          'Save',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),

                      // 1.3 CARDLESS STAFF IDENTITY
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CircleAvatar(
                              radius: 26,
                              backgroundColor: const Color(0xFF059669)
                                  .withValues(alpha: 0.12),
                              child: Text(
                                initial,
                                style: const TextStyle(
                                  color: Color(0xFF059669),
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: Wrap(
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      Text(
                                        name,
                                        style: TextStyle(
                                          color: textTitle,
                                          fontSize: 18,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: statusColor.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(20),
                                        ),
                                        child: Text(
                                          status == 'active' ? 'Active' : statusText,
                                          style: TextStyle(
                                            color: statusColor,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF8B5CF6)
                                              .withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(20),
                                        ),
                                        child: Text(
                                          emp['role_name'] ?? 'Employee',
                                          style: const TextStyle(
                                            color: Color(0xFF7C3AED),
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (_canManageStaff) ...[
                                  const SizedBox(width: 8),
                                  SizedBox(
                                    height: 32,
                                    child: OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        backgroundColor: isDark
                                            ? const Color(0xFF1E293B)
                                            : Colors.white,
                                        foregroundColor: textTitle,
                                        side: BorderSide(color: cardBorder),
                                        padding: const EdgeInsets.symmetric(horizontal: 10),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(9),
                                        ),
                                        elevation: 0,
                                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: _openEditDetailsDialog,
                                      icon: const Icon(Icons.edit_outlined, size: 14),
                                      label: const Text(
                                        'Edit',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 14,
                              runSpacing: 6,
                              children: [
                                Text(
                                  emp['designation'] ?? 'Staff',
                                  style: TextStyle(
                                    color: textSub,
                                    fontSize: 12.5,
                                  ),
                                ),
                                Text(
                                  emp['department_name'] ?? 'Operations',
                                  style: TextStyle(
                                    color: textSub,
                                    fontSize: 12.5,
                                  ),
                                ),
                                RichText(
                                  text: TextSpan(
                                    style: TextStyle(
                                      color: textSub,
                                      fontSize: 12.5,
                                    ),
                                    children: [
                                      const TextSpan(text: 'Joined '),
                                      TextSpan(
                                        text:
                                            '${emp['join_date']?.toString().split("T")[0] ?? "N/A"}',
                                        style: TextStyle(
                                          color: textTitle,
                                          fontWeight: FontWeight.w600,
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
                            const SizedBox(height: 6),
                          ],
                        ),
                      ),

                      // 2. STICKY UNDERLINE TAB BAR
                      SliverPersistentHeader(
                        pinned: true,
                        delegate: _SliverTabBarDelegate(
                          Container(
                            height: 46,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            color: isDark
                                ? const Color(0xFF0F172A)
                                : Colors.white,
                            child: TabBar(
                              controller: _tabController,
                              isScrollable: true,
                              tabAlignment: TabAlignment.start,
                              indicatorColor: const Color(0xFF059669),
                              indicatorWeight: 2.2,
                              indicatorSize: TabBarIndicatorSize.label,
                              dividerColor: cardBorder,
                              dividerHeight: 1,
                              labelColor: textTitle,
                              unselectedLabelColor: textSub,
                              labelPadding: const EdgeInsets.only(right: 22),
                              labelStyle: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                              unselectedLabelStyle: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                              tabs: [
                                const Tab(text: 'Overview'),
                                const Tab(text: 'Personal and job'),
                                if (_canManageStaff)
                                  const Tab(text: 'Access and permissions'),
                                if (!widget.selfProfileOnly) ...[
                                  const Tab(text: 'Attendance and leaves'),
                                  // const Tab(text: 'Salary and payroll'),
                                ],
                              ],
                            ),
                          ),
                          height: 46,
                          backgroundColor: isDark
                              ? const Color(0xFF0F172A)
                              : Colors.white,
                        ),
                      ),
                    ];
                  },
                  body: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        _buildTab1Overview(
                          cardBg,
                          cardBorder,
                          textTitle,
                          textSub,
                          isDark,
                        ),
                        _buildTab2Employment(
                          cardBg,
                          cardBorder,
                          textTitle,
                          textSub,
                          isDark,
                        ),
                        if (_canManageStaff)
                          _buildTab3Permissions(
                            cardBg,
                            cardBorder,
                            textTitle,
                            textSub,
                            isDark,
                          ),
                        if (!widget.selfProfileOnly) ...[
                          _buildTab4AttendanceLeaves(
                            cardBg,
                            cardBorder,
                            textTitle,
                            textSub,
                            isDark,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
        ),
      );
    }

    // ==========================================
    // 💻 DESKTOP LAYOUT (Preserved Full-Width Botanical Layout)
    // ==========================================
    final mainBody = SafeArea(
      child: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFF059669)),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 1. TOP HEADER BAR
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          if (Navigator.canPop(context)) ...[
                            IconButton(
                              icon: const Icon(Icons.arrow_back_rounded),
                              color: textTitle,
                              onPressed: () {
                                if (Navigator.canPop(context)) Navigator.pop(context);
                              },
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Employee Profile & Lifecycle',
                                  style: TextStyle(
                                    color: textTitle,
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  'Live biometric logs, compensation, contract & permissions',
                                  style: TextStyle(
                                    color: textSub,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_canManageStaff)
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: textTitle,
                                side: BorderSide(color: cardBorder),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              icon: const Icon(Icons.edit_outlined, size: 16),
                              label: const Text(
                                'Edit Details',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                              onPressed: _openEditDetailsDialog,
                            ),
                          if (_canManageStaff) ...[
                            const SizedBox(width: 10),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF059669),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                elevation: 0,
                              ),
                              icon: _isSavingPermissions
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.security_update_good_rounded,
                                      size: 16,
                                    ),
                              label: const Text(
                                'Save Permissions',
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                              onPressed: _isSavingPermissions
                                  ? null
                                  : _savePermissions,
                            ),
                          ],
                        ],
                      ),
                    ),

                    // 2. HERO PROFILE HEADER (NO CARD)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 6, 20, 4),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 34,
                            backgroundColor: const Color(0xFF059669)
                                .withValues(alpha: 0.15),
                            child: Text(
                              initial,
                              style: const TextStyle(
                                color: Color(0xFF10B981),
                                fontSize: 26,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const SizedBox(width: 18),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      name,
                                      style: TextStyle(
                                        color: textTitle,
                                        fontSize: 20,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF0284C7)
                                            .withValues(alpha: 0.15),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        emp['emp_code'] ?? 'EMP',
                                        style: const TextStyle(
                                          color: Color(0xFF0284C7),
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: statusColor.withValues(
                                          alpha: 0.15,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: statusColor.withValues(
                                            alpha: 0.3,
                                          ),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Container(
                                            width: 6,
                                            height: 6,
                                            decoration: BoxDecoration(
                                              color: statusColor,
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            statusText,
                                            style: TextStyle(
                                              color: statusColor,
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF8B5CF6)
                                            .withValues(alpha: 0.15),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        emp['role_name'] ?? 'Employee',
                                        style: const TextStyle(
                                          color: Color(0xFF8B5CF6),
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    _buildHeroMeta(
                                      Icons.badge_outlined,
                                      emp['designation'] ?? 'Staff',
                                      textSub,
                                    ),
                                    const SizedBox(width: 18),
                                    _buildHeroMeta(
                                      Icons.apartment_rounded,
                                      emp['department_name'] ?? 'Operations',
                                      textSub,
                                    ),
                                    const SizedBox(width: 18),
                                    _buildHeroMeta(
                                      Icons.calendar_today_outlined,
                                      'Joined: ${emp['join_date']?.toString().split('T')[0] ?? 'N/A'}',
                                      textSub,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // 3. CLEAN UNDERLINE TAB BAR (DESKTOP)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: TabBar(
                        controller: _tabController,
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        indicatorColor: const Color(0xFF059669),
                        indicatorWeight: 2.2,
                        indicatorSize: TabBarIndicatorSize.label,
                        dividerColor: cardBorder,
                        dividerHeight: 1,
                        labelColor: textTitle,
                        unselectedLabelColor: textSub,
                        labelPadding: const EdgeInsets.only(right: 28),
                        labelStyle: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                        unselectedLabelStyle: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                        ),
                        tabs: [
                          const Tab(text: 'Overview'),
                          const Tab(text: 'Personal and job'),
                          if (_canManageStaff)
                            const Tab(text: 'Access and permissions'),
                          if (!widget.selfProfileOnly) ...[
                            const Tab(text: 'Attendance and leaves'),
                            // const Tab(text: 'Salary and payroll'),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // 4. TAB CONTENTS (DESKTOP)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: TabBarView(
                          controller: _tabController,
                          children: [
                            _buildTab1Overview(
                              cardBg,
                              cardBorder,
                              textTitle,
                              textSub,
                              isDark,
                            ),
                            _buildTab2Employment(
                              cardBg,
                              cardBorder,
                              textTitle,
                              textSub,
                              isDark,
                            ),

                            if (_canManageStaff)
                              _buildTab3Permissions(
                                cardBg,
                                cardBorder,
                                textTitle,
                                textSub,
                                isDark,
                              ),
                            if (!widget.selfProfileOnly) ...[
                              _buildTab4AttendanceLeaves(
                                cardBg,
                                cardBorder,
                                textTitle,
                                textSub,
                                isDark,
                              ),
                              // _buildTab5Payroll(
                              //   cardBg,
                              //   cardBorder,
                              //   textTitle,
                              //   textSub,
                              //   isDark,
                              // ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
    );

    return Scaffold(
      backgroundColor: isDark ? null : const Color(0xFFF1F5F9),
      body: isDark
          ? BotanicalBackground(
              cleanDesktop: MediaQuery.sizeOf(context).width >= 900,
              showThemeToggle: false,
              child: mainBody,
            )
          : mainBody,
    );
  }

  // ================= 📊 TAB 1: OVERVIEW & RESPONSIVE METRICS =================
  Widget _buildTab1Overview(
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
    bool isDark,
  ) {
    final perf = _data['performance'] ?? {};
    final emp = _data['employee'] ?? {};

    final totalShifts =
        int.tryParse(perf['total_shifts']?.toString() ?? '0') ?? 0;
    final attRate = perf['attendance_rate'];
    final puncRate = perf['punctuality_rate'];
    final approvedLeaves =
        int.tryParse(perf['approved_leave_days']?.toString() ?? '0') ?? 0;
    final overtime =
        double.tryParse(perf['total_overtime']?.toString() ?? '0') ?? 0.0;

    return ListView(
      padding: const EdgeInsets.only(top: 14, bottom: 24),
      children: [
        // 4 Metric Cards (Mobile: 2x2 grid, Desktop: 4 across)
        LayoutBuilder(
          builder: (context, constraints) {
            final isMobile = constraints.maxWidth < 650;

            final attPct = double.tryParse(attRate?.toString() ?? '');
            final puncPct = double.tryParse(puncRate?.toString() ?? '');

            final card1 = _buildMetricCard(
              title: 'Shift attendance',
              value: attRate != null ? '$attRate%' : 'No logs yet',
              subtitle: totalShifts > 0
                  ? '$totalShifts shifts logged'
                  : '0 machine shifts',
              icon: Icons.access_time_rounded,
              color: const Color(0xFF059669),
              cardBg: cardBg,
              cardBorder: cardBorder,
              textTitle: textTitle,
              textSub: textSub,
              showIcon: false,
              progressValue: attPct != null ? (attPct / 100.0).clamp(0.0, 1.0) : 0.0,
            );

            final card2 = _buildMetricCard(
              title: 'Punctuality',
              value: puncRate != null ? '$puncRate%' : '--',
              subtitle: puncRate != null
                  ? 'On-time check-ins'
                  : 'No punch records',
              icon: Icons.alarm_on_rounded,
              color: const Color(0xFF2563EB),
              cardBg: cardBg,
              cardBorder: cardBorder,
              textTitle: textTitle,
              textSub: textSub,
              showIcon: false,
              progressValue: puncPct != null ? (puncPct / 100.0).clamp(0.0, 1.0) : 0.0,
            );

            final card3 = _buildMetricCard(
              title: 'Approved leaves',
              value: '$approvedLeaves days',
              subtitle: 'This year',
              icon: Icons.event_note_rounded,
              color: const Color(0xFFD97706),
              cardBg: cardBg,
              cardBorder: cardBorder,
              textTitle: textTitle,
              textSub: textSub,
              showIcon: false,
            );

            final card4 = _buildMetricCard(
              title: 'Overtime',
              value: '${overtime % 1 == 0 ? overtime.toInt() : overtime}h',
              subtitle: 'Extra shifts total',
              icon: Icons.more_time_rounded,
              color: const Color(0xFF8B5CF6),
              cardBg: cardBg,
              cardBorder: cardBorder,
              textTitle: textTitle,
              textSub: textSub,
              showIcon: false,
            );

            if (isMobile) {
              return Column(
                children: [
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [card1, const SizedBox(width: 10), card2],
                    ),
                  ),
                  const SizedBox(height: 10),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [card3, const SizedBox(width: 10), card4],
                    ),
                  ),
                ],
              );
            }

            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  card1,
                  const SizedBox(width: 12),
                  card2,
                  const SizedBox(width: 12),
                  card3,
                  const SizedBox(width: 12),
                  card4,
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 16),

        // Two Section Cards (Mobile: Stacked Column, Desktop: 2 Columns)
        LayoutBuilder(
          builder: (context, constraints) {
            final isMobile = constraints.maxWidth < 700;

            final cardWorkforce = _buildFrostedSectionCard(
              title: 'Work and machine details',
              icon: Icons.vpn_key_outlined,
              cardBg: cardBg,
              cardBorder: cardBorder,
              textTitle: textTitle,
              cleanHeader: true,
              children: [
                _buildDetailRow(
                  'Employee code',
                  '${emp['emp_code'] ?? "01"}',
                  textTitle,
                  textSub,
                ),
                // _buildDetailRow(
                //   'Branch',
                //   emp['branch_name'] ?? 'Main Plant / Headquarter',
                //   textTitle,
                //   textSub,
                // ),
                _buildDetailRow(
                  'Department',
                  emp['department_name'] ?? 'Manufacturing Operations',
                  textTitle,
                  textSub,
                ),
                // _buildDetailRow(
                //   'Shift',
                //   'Shift A, 06:00 to 14:30',
                //   textTitle,
                //   textSub,
                //   customValue: Container(
                //     padding: const EdgeInsets.symmetric(
                //       horizontal: 10,
                //       vertical: 3,
                //     ),
                //     decoration: BoxDecoration(
                //       color: const Color(0xFF10B981).withValues(alpha: 0.12),
                //       borderRadius: BorderRadius.circular(12),
                //     ),
                //     child: const Text(
                //       'Shift A, 06:00 to 14:30',
                //       style: TextStyle(
                //         color: Color(0xFF047857),
                //         fontSize: 11,
                //         fontWeight: FontWeight.w600,
                //       ),
                //     ),
                //   ),
                // ),
                _buildDetailRow(
                  'Date of joining',
                  emp['join_date']?.toString().split('T')[0] ?? 'N/A',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'Reporting manager',
                  (emp['reporting_manager_name'] != null &&
                          emp['reporting_manager_name'].toString().trim().isNotEmpty)
                      ? '${emp['reporting_manager_name']} (${emp['reporting_manager_code'] ?? ''})'
                          .replaceAll(' ()', '')
                      : 'None',
                  textTitle,
                  textSub,
                ),
                if ((int.tryParse(emp['direct_reports_count']?.toString() ?? '0') ?? 0) > 0)
                  _buildDetailRow(
                    'Team members under',
                    '${emp['direct_reports_count']} employees',
                    textTitle,
                    textSub,
                  ),
              ],
            );

            final clLeft =
                int.tryParse(emp['leave_balance_casual']?.toString() ?? '0') ??
                0;
            final slLeft =
                int.tryParse(emp['leave_balance_sick']?.toString() ?? '0') ?? 0;
            final elLeft =
                int.tryParse(emp['leave_balance_paid']?.toString() ?? '18') ??
                18;
            final clTotal =
                int.tryParse(emp['leave_total_casual']?.toString() ?? '') ??
                (clLeft > 0 ? clLeft : 0);
            final slTotal =
                int.tryParse(emp['leave_total_sick']?.toString() ?? '') ??
                (slLeft > 0 ? slLeft : 0);
            final elTotal =
                int.tryParse(emp['leave_total_paid']?.toString() ?? '') ??
                (elLeft > 15 ? elLeft : 15);

            final cardSchedule = _buildFrostedSectionCard(
              title: 'Leave balance',
              icon: Icons.calendar_month_outlined,
              cardBg: cardBg,
              cardBorder: cardBorder,
              textTitle: textTitle,
              cleanHeader: true,
              trailing: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF334155)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  emp['employment_type'] ?? 'Permanent',
                  style: TextStyle(
                    color: textSub,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              children: [
                _buildLeaveQuotaProgressBar(
                  title: 'Casual leave',
                  current: clLeft,
                  total: clTotal,
                  color: const Color(0xFF059669),
                  textTitle: textTitle,
                  textSub: textSub,
                ),
                _buildLeaveQuotaProgressBar(
                  title: 'Sick leave',
                  current: slLeft,
                  total: slTotal,
                  color: const Color(0xFF2563EB),
                  textTitle: textTitle,
                  textSub: textSub,
                ),
                _buildLeaveQuotaProgressBar(
                  title: 'Earned leave',
                  current: elLeft,
                  total: elTotal,
                  color: const Color(0xFF7C3AED),
                  textTitle: textTitle,
                  textSub: textSub,
                ),
              ],
            );

            if (isMobile) {
              return Column(
                children: [
                  cardWorkforce,
                  const SizedBox(height: 16),
                  cardSchedule,
                ],
              );
            }

            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: cardWorkforce),
                  const SizedBox(width: 16),
                  Expanded(child: cardSchedule),
                ],
              ),
            );
          },
        ),
      ],
    );
  }

  // ================= 💼 TAB 2: PERSONAL & EMPLOYMENT PROFILE =================
  Widget _buildTab2Employment(
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
    bool isDark,
  ) {
    final emp = _data['employee'] ?? {};
    final baseSalary =
        double.tryParse(emp['salary_base']?.toString() ?? '0') ?? 0.0;
    final customDeduction = double.tryParse(
      emp['unpaid_leave_per_day_deduction']?.toString() ?? '',
    );
    final double perDayDeduction =
        (customDeduction != null && customDeduction > 0)
        ? customDeduction
        : (baseSalary > 0 ? (baseSalary / 30.0) : 0.0);

    return ListView(
      padding: const EdgeInsets.only(top: 14, bottom: 24),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final isMobile = constraints.maxWidth < 750;

            final cardEmployment = _buildFrostedSectionCard(
              title: 'Employment & Organization',
              icon: Icons.business_center_outlined,
              cardBg: cardBg,
              cardBorder: cardBorder,
              textTitle: textTitle,
              trailing: _canManageStaff
                  ? IconButton(
                      icon: const Icon(
                        Icons.edit_outlined,
                        size: 18,
                        color: Color(0xFF059669),
                      ),
                      tooltip: 'Edit Details',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      onPressed: _openEditDetailsDialog,
                    )
                  : null,
              children: [
                _buildDetailRow(
                  'Employment Type',
                  emp['employment_type'] ?? 'Permanent',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'Designation',
                  emp['designation'] ?? 'Staff',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'Department',
                  emp['department_name'] ?? 'Operations',
                  textTitle,
                  textSub,
                ),
                // _buildDetailRow(
                //   'Branch / Unit',
                //   emp['branch_name'] ?? 'Main Plant / Headquarter',
                //   textTitle,
                //   textSub,
                // ),
                _buildDetailRow(
                  'Weekly Off Day',
                  emp['weekly_off'] ?? 'Sunday',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'Date of Joining',
                  emp['join_date']?.toString().split('T')[0] ?? 'Not Specified',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'Official Email',
                  emp['email'] ?? emp['user_email'] ?? 'Not Configured',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'Phone Number',
                  emp['phone'] ?? 'Not Provided',
                  textTitle,
                  textSub,
                ),
              ],
            );

            final cardPersonal = _buildFrostedSectionCard(
              title: 'Personal Identity & KYC Details',
              icon: Icons.person_pin_outlined,
              cardBg: cardBg,
              cardBorder: cardBorder,
              textTitle: textTitle,
              children: [
                _buildDetailRow(
                  'Full Legal Name',
                  emp['full_name'] ?? 'Not Provided',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'Age',
                  emp['age'] != null ? '${emp['age']} yrs' : 'Not Provided',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'Gender',
                  emp['gender'] ?? 'Not Specified',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'Date of Birth',
                  emp['dob']?.toString().split('T')[0] ?? 'Not Provided',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'Emergency Contact',
                  emp['emergency_contact'] ?? 'Not Provided',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'Aadhar Card Number',
                  emp['aadhar_number'] ?? 'Not Provided',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'PAN Card Number',
                  emp['pan_number'] ?? 'Not Provided',
                  textTitle,
                  textSub,
                ),
              ],
            );

            final cardAddress = _buildFrostedSectionCard(
              title: 'Residential & Permanent Address',
              icon: Icons.home_work_outlined,
              cardBg: cardBg,
              cardBorder: cardBorder,
              textTitle: textTitle,
              children: [
                _buildDetailRow(
                  'Street Address',
                  emp['address'] ?? 'Not Provided',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'City / District',
                  emp['city'] ?? 'Not Provided',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'State / Province',
                  emp['state'] ?? 'Not Provided',
                  textTitle,
                  textSub,
                ),
              ],
            );

            final cardLeaves = _buildFrostedSectionCard(
              title: 'Leave Quotas & Policy Entitlements',
              icon: Icons.beach_access_outlined,
              cardBg: cardBg,
              cardBorder: cardBorder,
              textTitle: textTitle,
              children: [
                _buildDetailRow(
                  'Casual Leave Quota',
                  '${emp['leave_balance_casual'] ?? 0} Days / Year',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'Sick Leave Quota',
                  '${emp['leave_balance_sick'] ?? 0} Days / Year',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'Paid Leave Quota',
                  '${emp['leave_balance_paid'] ?? 18} Days / Year',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'Loss of Pay Deduction Rate',
                  '₹${perDayDeduction.toStringAsFixed(2)} / Day',
                  textTitle,
                  textSub,
                ),
              ],
            );


            final cardBank = _buildFrostedSectionCard(
              title: 'Bank & Salary Details',
              icon: Icons.account_balance_outlined,
              cardBg: cardBg,
              cardBorder: cardBorder,
              textTitle: textTitle,
              children: [
                _buildDetailRow(
                  'Bank Name',
                  (emp['bank_name'] ?? '').toString().trim().isNotEmpty
                      ? '${emp['bank_name']}'
                      : 'Not Provided',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'Bank Account Number',
                  (emp['bank_account_no'] ?? '').toString().trim().isNotEmpty
                      ? '${emp['bank_account_no']}'
                      : 'Not Provided',
                  textTitle,
                  textSub,
                ),
                _buildDetailRow(
                  'IFSC Code',
                  (emp['bank_ifsc'] ?? '').toString().trim().isNotEmpty
                      ? '${emp['bank_ifsc']}'
                      : 'Not Provided',
                  textTitle,
                  textSub,
                ),

                _buildDetailRow(
                  'Monthly Base Salary',
                  '₹${emp['salary_base'] ?? 0}',
                  textTitle,
                  textSub,
                ),
              ],
            );

            if (isMobile) {
              return Column(
                children: [
                  cardEmployment,
                  const SizedBox(height: 16),
                  cardPersonal,
                  const SizedBox(height: 16),
                  cardAddress,
                  const SizedBox(height: 16),
                  cardLeaves,
                  const SizedBox(height: 16),
                  cardBank,
                ],
              );
            }

            return Column(
              children: [
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: cardEmployment),
                      const SizedBox(width: 16),
                      Expanded(child: cardPersonal),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: cardAddress),
                      const SizedBox(width: 16),
                      Expanded(child: cardLeaves),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                cardBank,
              ],
            );
          },
        ),
      ],
    );
  }

  // ================= 🔐 TAB 3: ACCESS & GRANULAR PERMISSIONS =================
  Widget _buildTab3Permissions(
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
    bool isDark,
  ) {
    final emp = _data['employee'] ?? {};

    return ListView(
      padding: const EdgeInsets.only(top: 14, bottom: 24),
      children: [
        _buildFrostedSectionCard(
          title: 'System Login & Account Status',
          icon: Icons.account_circle_outlined,
          cardBg: cardBg,
          cardBorder: cardBorder,
          textTitle: textTitle,
          children: [
            if (emp['user_email'] == null && emp['user_id'] == null) ...[
              // NO ACCOUNT LINKED: Show Create Login Button
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6.5),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Login Account',
                          style: TextStyle(
                            color: textTitle,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'No portal login account linked to this employee profile.',
                          style: TextStyle(color: textSub, fontSize: 11.5),
                        ),
                      ],
                    ),
                    _canManageStaff
                        ? ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF059669),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              elevation: 0,
                            ),
                            icon: const Icon(
                              Icons.person_add_alt_1_rounded,
                              size: 14,
                            ),
                            label: const Text(
                              'Create Login',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            onPressed: _openCreateLoginDialog,
                          )
                        : Text(
                            'No Account Linked',
                            style: TextStyle(
                              color: textSub,
                              fontSize: 12,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                  ],
                ),
              ),
              const Divider(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'System Access Status',
                          style: TextStyle(
                            color: textTitle,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          'Create a login account to activate portal credentials',
                          style: TextStyle(color: textSub, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.05)
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: isDark
                            ? Colors.white12
                            : const Color(0xFFCBD5E1),
                      ),
                    ),
                    child: Text(
                      'NOT CONFIGURED',
                      style: TextStyle(
                        color: textSub,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ] else ...[
              // ACCOUNT EXISTS: Display credentials, role, status & secure password reset!
              // 1. Login Email / Username
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6.5),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.alternate_email_rounded,
                          size: 16,
                          color: textSub,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Login Email',
                          style: TextStyle(color: textSub, fontSize: 12.5),
                        ),
                      ],
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.05)
                              : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isDark
                                ? Colors.white10
                                : const Color(0xFFE2E8F0),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.verified_user_outlined,
                              size: 13,
                              color: Color(0xFF059669),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: SelectableText(
                                (emp['user_email'] ?? '').toString(),
                                maxLines: 1,
                                style: TextStyle(
                                  color: textTitle,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 18),

              // 2. Assigned Role
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6.5),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.security_rounded, size: 16, color: textSub),
                        const SizedBox(width: 8),
                        Text(
                          'Assigned Role',
                          style: TextStyle(color: textSub, fontSize: 12.5),
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color:
                            (emp['role_name'] == 'Super Admin'
                                    ? const Color(0xFF8B5CF6)
                                    : emp['role_name'] == 'Module Manager'
                                    ? const Color(0xFF3B82F6)
                                    : const Color(0xFF059669))
                                .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color:
                              (emp['role_name'] == 'Super Admin'
                                      ? const Color(0xFF8B5CF6)
                                      : emp['role_name'] == 'Module Manager'
                                      ? const Color(0xFF3B82F6)
                                      : const Color(0xFF059669))
                                  .withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            emp['role_name'] == 'Super Admin'
                                ? Icons.admin_panel_settings_rounded
                                : emp['role_name'] == 'Module Manager'
                                ? Icons.manage_accounts_rounded
                                : Icons.badge_outlined,
                            size: 13,
                            color: emp['role_name'] == 'Super Admin'
                                ? const Color(0xFF8B5CF6)
                                : emp['role_name'] == 'Module Manager'
                                ? const Color(0xFF3B82F6)
                                : const Color(0xFF059669),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            (emp['role_name'] ?? _selectedRole).toString(),
                            style: TextStyle(
                              color: emp['role_name'] == 'Super Admin'
                                  ? const Color(0xFF8B5CF6)
                                  : emp['role_name'] == 'Module Manager'
                                  ? const Color(0xFF3B82F6)
                                  : const Color(0xFF059669),
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 18),

              // 3. Account Status (Active / Frozen / Banned)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Account Status',
                              style: TextStyle(
                                color: textTitle,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: _userActive
                                    ? const Color(0xFF059669)
                                          .withValues(alpha: 0.12)
                                    : const Color(0xFFEF4444)
                                          .withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: _userActive
                                      ? const Color(0xFF059669)
                                      : const Color(0xFFEF4444),
                                  width: 0.8,
                                ),
                              ),
                              child: Text(
                                _userActive ? 'ACTIVE' : 'FROZEN / BANNED',
                                style: TextStyle(
                                  color: _userActive
                                      ? const Color(0xFF059669)
                                      : const Color(0xFFEF4444),
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _userActive
                              ? 'Employee can log in and perform assigned duties'
                              : 'System login access is currently frozen or banned',
                          style: TextStyle(color: textSub, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: _userActive,
                    activeThumbColor: Colors.white,
                    activeTrackColor: const Color(0xFF059669),
                    onChanged: _canManageStaff
                        ? (v) => setState(() => _userActive = v)
                        : null,
                  ),
                ],
              ),
              const Divider(height: 18),

              // 4. Password Information & Reset Option
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Password & Security',
                            style: TextStyle(
                              color: textTitle,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Text(
                                '••••••••',
                                style: TextStyle(
                                  color: textSub,
                                  fontSize: 12,
                                  letterSpacing: 1.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  '(Bcrypt encrypted)',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: textSub,
                                    fontSize: 11,
                                    fontStyle: FontStyle.italic,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        elevation: 0,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.lock_reset_rounded, size: 14),
                      label: const Text(
                        'Reset Password',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      onPressed: _canManageStaff
                          ? _openResetPasswordDialog
                          : null,
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),

        _buildFrostedSectionCard(
          title: 'Granular Feature Permissions',
          icon: Icons.admin_panel_settings_outlined,
          cardBg: cardBg,
          cardBorder: cardBorder,
          textTitle: textTitle,
          children: [
            Text(
              'Turn switches ON or OFF for each feature, then click Save Permissions.',
              style: TextStyle(color: textSub, fontSize: 12),
            ),
            const SizedBox(height: 14),

            _buildPermissionCategory('👥 Staff & HR', textTitle),
            _buildPermissionSwitch(
              'hr_view_directory',
              'View Staff List',
              'See all employees in the company directory',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'hr_manage_staff',
              'Add & Edit Staff',
              'Add new employees, update details or mark exit',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'hr_manage_departments',
              'Manage Departments',
              'Create or edit company departments',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'hr_view_lifecycle',
              'View Full Staff Profile',
              'See employee documents, salary & work history',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'salary_templates_manage',
              'Manage Salary Templates',
              'Create salary templates and assign staff',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'salary_components_manage',
              'Manage Salary Components',
              'Add or edit earnings and deductions (PF, ESI, HRA)',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'salary_manage_increment',
              'Manage Salary Increments',
              'Give salary hikes and update staff pay',
              textTitle,
              textSub,
            ),

            const Divider(height: 24),
            _buildPermissionCategory(
              '🕒 Attendance & Biometric',
              textTitle,
            ),
            _buildPermissionSwitch(
              'attendance_view_logs',
              'View Daily Attendance',
              'See check-in, check-out and daily punch logs',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'attendance_import_excel',
              'Import Attendance Excel',
              'Upload biometric machine Excel sheets',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'attendance_override',
              'Fix Attendance',
              'Edit missed punches and manual attendance',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'attendance_settings_manage',
              'Attendance Settings',
              'Change shift timing, late rules & holidays',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'attendance_biometric_manage',
              'Biometric Device Setup',
              'Connect biometric machine and sync staff IDs',
              textTitle,
              textSub,
            ),

            const Divider(height: 24),
            _buildPermissionCategory('📅 Leaves', textTitle),
            _buildPermissionSwitch(
              'leaves_apply',
              'Apply for Leave',
              'Send your own leave requests',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'leaves_approve',
              'Approve / Reject Leaves',
              'Accept or reject staff leave requests',
              textTitle,
              textSub,
            ),

            const Divider(height: 24),
            _buildPermissionCategory('📋 Projects & Tasks', textTitle),
            _buildPermissionSwitch(
              'tasks_view',
              'View Projects & Tasks',
              'Open projects, view assigned tasks & log work hours',
              textTitle,
              textSub,
              syncedKeys: ['tasks_view', 'tasks_log_timesheet'],
            ),
            _buildPermissionSwitch(
              'projects_view_all',
              'View All Projects',
              'View all company projects regardless of assignment',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'tasks_view_all_general',
              'View All General Tasks',
              'View all company general tasks regardless of assignment',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'projects_create',
              'Manage Projects',
              'Create and edit projects',
              textTitle,
              textSub,
              syncedKeys: ['projects_create', 'projects_edit'],
            ),
            _buildPermissionSwitch(
              'projects_delete',
              'Deactivate Projects',
              'Deactivate and reactivate projects',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'tasks_create_assign',
              'Create & Assign Tasks',
              'Create new tasks and assign them to team members',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'tasks_edit',
              'Manage Tasks',
              'Edit and delete existing tasks',
              textTitle,
              textSub,
              syncedKeys: ['tasks_edit', 'tasks_delete'],
            ),
            _buildPermissionSwitch(
              'tasks_create_self',
              'Personal Tasks',
              'Create own personal or general tasks',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'tasks_approve',
              'Review & Approve Tasks',
              'Review submitted tasks and approve or reject them',
              textTitle,
              textSub,
              syncedKeys: ['tasks_review', 'tasks_approve'],
            ),
            _buildPermissionSwitch(
              'employee_report',
              'Employee Report',
              'View project & general task report for all employees',
              textTitle,
              textSub,
            ),

            const Divider(height: 24),
            _buildPermissionCategory(
              '🏭 Inventory & Production',
              textTitle,
            ),
            _buildPermissionSwitch(
              'inventory_view_stock',
              'View Stock',
              'See available items and stock quantities',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'inventory_manage_material',
              'Issue & Add Materials',
              'Add new stock and issue materials to floor',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'manufacturing_view_bom',
              'View Product Formulas (BOM)',
              'See raw material list for making products',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'manufacturing_work_orders',
              'Manage Work Orders',
              'Start and track factory production batches',
              textTitle,
              textSub,
            ),

            const Divider(height: 24),
            _buildPermissionCategory('💰 Accounts & Payroll', textTitle),
            _buildPermissionSwitch(
              'finance_view_reports',
              'Bank & Expenses (View Only)',
              'View Bank & Cash balances, transactions and reports',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'chart_of_accounts_view',
              'Chart of Accounts (View Only)',
              'View Chart of Accounts list and balances',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'finance_manage_accounts',
              'Chart of Accounts: Create & Edit',
              'Create and edit accounts in Chart of Accounts',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'finance_create_voucher',
              'Add Bank & Expense',
              'Add money, expenses, transfers & bank accounts',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'finance_manage_bills',
              'Manage Purchase Bills',
              'Add and update supplier bills',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'finance_manage_invoices',
              'Manage Sales Invoices',
              'Create and send customer invoices',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'finance_record_payment',
              'Record Payments',
              'Enter money received or paid entries',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'finance_close_fy',
              'Close Financial Year',
              'Lock accounts at the end of the financial year',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'salary_rules_view',
              'View Salary Rules & Rates',
              'View statutory PF, ESI, PT, TDS, Gratuity & Bonus rules',
              textTitle,
              textSub,
            ),
            const Divider(height: 16),
            _buildPermissionCategory('🧮 Salary Calculation', textTitle),
            _buildPermissionSwitch(
              'salary_calc_view',
              'View Salary Calculation',
              'Open Salary Calculation screen, reports & salary breakup',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'salary_calc_create',
              'Create Salary Calculation',
              'Create new monthly salary calculation runs',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'salary_calc_edit',
              'Edit & Recalculate Salary',
              'Recalculate, adjust bonuses/deductions & submit for approval',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'salary_calc_delete',
              'Delete Draft Calculation',
              'Delete draft or unapproved salary calculation runs',
              textTitle,
              textSub,
            ),

            const Divider(height: 16),
            _buildPermissionCategory('✅ Payroll Approval', textTitle),
            _buildPermissionSwitch(
              'payroll_approval_view',
              'View Payroll Approval',
              'Open Payroll Approval screen and review calculated payroll',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'payroll_approval_approve',
              'Approve / Send Back / Reopen Payroll',
              'Approve processed payroll, send back to draft or reopen',
              textTitle,
              textSub,
            ),

            const Divider(height: 16),
            _buildPermissionCategory('💸 Salary Payments', textTitle),
            _buildPermissionSwitch(
              'salary_payment_view',
              'View Salary Payments',
              'Open Salary Payments screen, disbursement queue & history',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'salary_payment_create',
              'Record Salary Payment',
              'Mark salaries paid via Bank, Cash or UPI',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'salary_payment_edit',
              'Edit Payment Status',
              'Update salary payment status (Hold / Pending)',
              textTitle,
              textSub,
            ),
            _buildPermissionSwitch(
              'salary_payment_delete',
              'Delete Payment Record',
              'Delete unposted salary payment records',
              textTitle,
              textSub,
            ),

            const Divider(height: 16),
            _buildPermissionSwitch(
              'payslip_view_self',
              'View Own Payslip',
              'See and download your own monthly salary slip',
              textTitle,
              textSub,
            ),

            const Divider(height: 16),
            _buildPermissionCategory('🧾 Expense Claims', textTitle),
            _buildPermissionSwitch(
              'expense_claim_create',
              'Submit Expense Claims',
              'Submit own claims and view own claim history',
              textTitle,
              textSub,
              defaultValue: false,
            ),
            _buildPermissionSwitch(
              'expense_claim_approve',
              'Approve Team Expense Claims',
              'Approve or reject claims of employees who report to this person',
              textTitle,
              textSub,
              defaultValue: false,
            ),
            _buildPermissionSwitch(
              'expense_claim_approve_all',
              'Approve All Expense Claims',
              'Approve or reject claims of every employee (HR and Admin)',
              textTitle,
              textSub,
              defaultValue: false,
            ),
            _buildPermissionSwitch(
              'expense_claim_view_all',
              'View Expense Claim History',
              'See the complete claim history in Accounts',
              textTitle,
              textSub,
              defaultValue: false,
            ),

            const Divider(height: 24),
            _buildPermissionCategory('🔒 System & Logs', textTitle),
            _buildPermissionSwitch(
              'system_audit_logs',
              'View Activity Logs',
              'See who changed what in the system',
              textTitle,
              textSub,
            ),
            const SizedBox(height: 20),
            Center(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF059669),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
                icon: _isSavingPermissions
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.security_update_good_rounded, size: 18),
                label: Text(
                  _isSavingPermissions
                      ? 'Saving...'
                      : 'Save Permissions & Access',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                onPressed: (_isSavingPermissions || !_isSuperAdmin)
                    ? null
                    : _savePermissions,
              ),
            ),
            if (!_isSuperAdmin) ...[
              const SizedBox(height: 12),
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Colors.amber.withValues(alpha: 0.3),
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 16,
                        color: Colors.amber,
                      ),
                      SizedBox(width: 6),
                      Text(
                        'Only Super Admin can modify system permissions',
                        style: TextStyle(
                          color: Colors.amber,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildAttStatPill(
    String label,
    int count,
    Color color,
    Color cardBg,
    Color cardBorder,
    Color textSub,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              color: textSub,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 5),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$count',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ================= 🕒 TAB 4: ATTENDANCE & LEAVES HISTORY =================
  Widget _buildTab4AttendanceLeaves(
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
    bool isDark,
  ) {
    final emp = _data['employee'] ?? {};

    final allLeaves = (_data['leaves'] as List?) ?? [];
    final leavesList = allLeaves.where((l) {
      final start = DateTime.tryParse('${l['start_date'] ?? l['created_at'] ?? ''}');
      final end = DateTime.tryParse('${l['end_date'] ?? l['start_date'] ?? l['created_at'] ?? ''}') ?? start;
      if (start == null || end == null) return false;
      final sDay = DateTime(start.year, start.month, start.day);
      final eDay = DateTime(end.year, end.month, end.day);

      if (_attCustomRange != null) {
        final rStart = DateTime(_attCustomRange!.start.year, _attCustomRange!.start.month, _attCustomRange!.start.day);
        final rEnd = DateTime(_attCustomRange!.end.year, _attCustomRange!.end.month, _attCustomRange!.end.day);
        return !eDay.isBefore(rStart) && !sDay.isAfter(rEnd);
      }
      if (_attMonth > 0) {
        final mStart = DateTime(_attYear, _attMonth, 1);
        final mEnd = DateTime(_attYear, _attMonth + 1, 0);
        return !eDay.isBefore(mStart) && !sDay.isAfter(mEnd);
      }
      return sDay.year == _attYear || eDay.year == _attYear;
    }).toList();

    final totalLogs = _employeeAttendanceList.length;
    final totalPresent = _employeeAttendanceList
        .where((r) => r['status'] == 'Present')
        .length;
    final totalLate = _employeeAttendanceList
        .where((r) => r['status'] == 'Late')
        .length;
    final totalHalfDay = _employeeAttendanceList
        .where((r) => r['status'] == 'Half-Day')
        .length;
    final totalAbsent = _employeeAttendanceList
        .where((r) => r['status'] == 'Absent')
        .length;

    int totalWorkMins = 0;
    for (final a in _employeeAttendanceList) {
      final inTime =
          a['check_in_time'] ??
          (a['check_in'] != null
              ? a['check_in'].toString().split('T').last.substring(0, 8)
              : null);
      final outTime =
          a['check_out_time'] ??
          (a['check_out'] != null
              ? a['check_out'].toString().split('T').last.substring(0, 8)
              : null);
      final m = a['work_minutes'] ?? a['work_duration_minutes'];
      final formatted = _formatWorkDuration(m, inTime, outTime);
      final rawM = int.tryParse(m?.toString() ?? '0') ?? 0;
      if (rawM > 0) {
        totalWorkMins += rawM;
      } else if (formatted.contains('h')) {
        try {
          final parts = formatted.split(' ');
          int h = 0;
          int min = 0;
          for (final p in parts) {
            if (p.endsWith('h')) h = int.parse(p.replaceAll('h', ''));
            if (p.endsWith('m')) min = int.parse(p.replaceAll('m', ''));
          }
          totalWorkMins += (h * 60 + min);
        } catch (_) {}
      }
    }
    final totalWorkHoursFormatted = totalWorkMins > 0
        ? '${totalWorkMins ~/ 60}h ${totalWorkMins % 60}m'
        : '--';

    return ListView(
      padding: const EdgeInsets.only(top: 14, bottom: 24),
      children: [
        // Quota Balances (Responsive: 2-column grid on mobile, 3+2 on desktop)
        LayoutBuilder(
          builder: (context, constraints) {
            final isMobile = constraints.maxWidth < 650;
            if (isMobile) {
              return Column(
                children: [
                  Row(
                    children: [
                      _buildLeaveQuotaCard(
                        'Casual Leave',
                        '${emp['leave_balance_casual'] ?? 0} Days',
                        const Color(0xFF0284C7),
                        cardBg,
                        cardBorder,
                        textTitle,
                        textSub,
                      ),
                      const SizedBox(width: 8),
                      _buildLeaveQuotaCard(
                        'Sick Leave',
                        '${emp['leave_balance_sick'] ?? 0} Days',
                        const Color(0xFFD97706),
                        cardBg,
                        cardBorder,
                        textTitle,
                        textSub,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _buildLeaveQuotaCard(
                        'Paid / Annual',
                        '${emp['leave_balance_paid'] ?? 15} Days',
                        const Color(0xFF059669),
                        cardBg,
                        cardBorder,
                        textTitle,
                        textSub,
                      ),
                      const SizedBox(width: 8),
                      _buildLeaveQuotaCard(
                        'Unpaid (LWP)',
                        '${emp['unpaid_leaves_taken'] ?? 0} days',
                        const Color(0xFFEA580C),
                        cardBg,
                        cardBorder,
                        textTitle,
                        textSub,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  // Row(
                  //   children: [
                  //     _buildLeaveQuotaCard(
                  //       'Total Salary Deduction',
                  //       '₹${double.tryParse((emp['total_leave_deduction'] ?? 0).toString())?.toStringAsFixed(2) ?? '0.00'}',
                  //       const Color(0xFFDC2626),
                  //       cardBg,
                  //       cardBorder,
                  //       textTitle,
                  //       textSub,
                  //     ),
                  //   ],
                  // ),
                ],
              );
            }

            return Row(
              children: [
                _buildLeaveQuotaCard(
                  'Casual leave',
                  '${emp['leave_balance_casual'] ?? 0} days',
                  const Color(0xFF1D4ED8),
                  cardBg,
                  cardBorder,
                  textTitle,
                  textSub,
                ),
                const SizedBox(width: 12),
                _buildLeaveQuotaCard(
                  'Sick leave',
                  '${emp['leave_balance_sick'] ?? 0} days',
                  const Color(0xFFB45309),
                  cardBg,
                  cardBorder,
                  textTitle,
                  textSub,
                ),
                const SizedBox(width: 12),
                _buildLeaveQuotaCard(
                  'Paid / annual',
                  '${emp['leave_balance_paid'] ?? 15} days',
                  const Color(0xFF059669),
                  cardBg,
                  cardBorder,
                  textTitle,
                  textSub,
                ),
                const SizedBox(width: 12),
                _buildLeaveQuotaCard(
                  'Unpaid leave taken',
                  '${emp['unpaid_leaves_taken'] ?? 0} Days',
                  const Color(0xFFB45309),
                  cardBg,
                  cardBorder,
                  textTitle,
                  textSub,
                ),
                const SizedBox(width: 12),
                // _buildLeaveQuotaCard(
                //   'Salary deduction',
                //   '₹${double.tryParse((emp['total_leave_deduction'] ?? 0).toString())?.toStringAsFixed(2) ?? '0.00'}',
                //   const Color(0xFFDC2626),
                //   cardBg,
                //   cardBorder,
                //   textTitle,
                //   textSub,
                // ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),

        // Attendance Card with Controls
        _buildFrostedSectionCard(
          title: 'Biometric Attendance Logs',
          icon: Icons.fingerprint_rounded,
          cardBg: cardBg,
          cardBorder: cardBorder,
          textTitle: textTitle,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final filterControls = <Widget>[
                  Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.05)
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: cardBorder),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<int>(
                        value: _attMonth,
                        isDense: true,
                        dropdownColor: isDark
                            ? const Color(0xFF0F172A)
                            : Colors.white,
                        style: TextStyle(color: textTitle, fontSize: 12),
                        items: [
                          const DropdownMenuItem(
                            value: 0,
                            child: Text('All Months'),
                          ),
                          ...List.generate(12, (i) => i + 1).map((m) {
                            return DropdownMenuItem(
                              value: m,
                              child: Text(_attMonthNames[m - 1]),
                            );
                          }),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            setState(() {
                              _attMonth = val;
                              _attCustomRange = null;
                            });
                            _fetchEmployeeAttendance();
                          }
                        },
                      ),
                    ),
                  ),
                  Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.05)
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: cardBorder),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<int>(
                        value: _attYear,
                        isDense: true,
                        dropdownColor: isDark
                            ? const Color(0xFF0F172A)
                            : Colors.white,
                        style: TextStyle(color: textTitle, fontSize: 12),
                        items: (() {
                          final maxY = DateTime.now().year + 1;
                          final years = <int>{
                            for (int y = 2024; y <= maxY; y++) y,
                            _attYear,
                          }.toList()..sort();
                          return years
                              .map(
                                (y) => DropdownMenuItem(value: y, child: Text('$y')),
                              )
                              .toList();
                        })(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() {
                              _attYear = val;
                              _attCustomRange = null;
                            });
                            _fetchEmployeeAttendance();
                          }
                        },
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 36,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _attCustomRange != null
                            ? const Color(0xFF059669)
                            : textTitle,
                        side: BorderSide(
                          color: _attCustomRange != null
                              ? const Color(0xFF059669)
                              : cardBorder,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 0,
                        ),
                      ),
                      icon: Icon(
                        Icons.date_range_rounded,
                        size: 15,
                        color: _attCustomRange != null
                            ? const Color(0xFF059669)
                            : textTitle,
                      ),
                      label: Text(
                        _attCustomRange == null
                            ? 'Custom Date'
                            : '${_attCustomRange!.start.day}/${_attCustomRange!.start.month} - ${_attCustomRange!.end.day}/${_attCustomRange!.end.month}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      onPressed: () async {
                        final picked = await showDateRangePicker(
                          context: context,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2030),
                          initialDateRange: _attCustomRange,
                        );
                        if (picked != null) {
                          setState(() => _attCustomRange = picked);
                          _fetchEmployeeAttendance();
                        }
                      },
                    ),
                  ),
                  if (_attCustomRange != null)
                    IconButton(
                      tooltip: 'Reset Custom Range',
                      icon: const Icon(Icons.close_rounded, size: 16),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () {
                        setState(() => _attCustomRange = null);
                        _fetchEmployeeAttendance();
                      },
                    ),
                  IconButton(
                    tooltip: 'Refresh Attendance',
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: _fetchEmployeeAttendance,
                  ),
                ];

                if (constraints.maxWidth < 650) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: filterControls,
                      ),
                      const SizedBox(height: 16),
                    ],
                  );
                }

                final statPills = <Widget>[
                  _buildAttStatPill(
                    'Total Logs',
                    totalLogs,
                    const Color(0xFF0284C7),
                    cardBg,
                    cardBorder,
                    textSub,
                  ),
                  _buildAttStatPill(
                    'Present',
                    totalPresent,
                    const Color(0xFF059669),
                    cardBg,
                    cardBorder,
                    textSub,
                  ),
                  _buildAttStatPill(
                    'Late',
                    totalLate,
                    const Color(0xFFF59E0B),
                    cardBg,
                    cardBorder,
                    textSub,
                  ),
                  _buildAttStatPill(
                    'Half-Day',
                    totalHalfDay,
                    const Color(0xFF8B5CF6),
                    cardBg,
                    cardBorder,
                    textSub,
                  ),
                  _buildAttStatPill(
                    'Absent',
                    totalAbsent,
                    Colors.redAccent,
                    cardBg,
                    cardBorder,
                    textSub,
                  ),
                ];

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: constraints.maxWidth,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (
                                  int i = 0;
                                  i < filterControls.length;
                                  i++
                                ) ...[
                                  if (i > 0) const SizedBox(width: 8),
                                  filterControls[i],
                                ],
                              ],
                            ),
                            const SizedBox(width: 12),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (int i = 0; i < statPills.length; i++) ...[
                                  if (i > 0) const SizedBox(width: 8),
                                  statPills[i],
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Divider(
                      height: 1,
                      color: cardBorder.withValues(alpha: 0.5),
                    ),
                    const SizedBox(height: 10),
                  ],
                );
              },
            ),

            if (_isLoadingAttendance)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Column(
                    children: [
                      const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFF059669),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Loading attendance records...',
                        style: TextStyle(color: textSub, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              )
            else if (_employeeAttendanceList.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Column(
                    children: [
                      Icon(
                        Icons.history_toggle_off_rounded,
                        size: 40,
                        color: textSub.withValues(alpha: 0.4),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'No attendance records found for this period.',
                        style: TextStyle(
                          color: textTitle,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Selected: Year $_attYear • ${_attMonth == 0 ? "All Months" : _attMonthNames[_attMonth - 1]}.',
                        style: TextStyle(color: textSub, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
              )
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  final isMobile = constraints.maxWidth < 650;

                  // 📱 1. MOBILE ATTENDANCE VIEW (Monthly aggregated summary: Kitni baar aaya, half leaves, etc. - No table clutter)
                  if (isMobile) {
                    return _buildMobileMonthlyAttendanceView(
                      context: context,
                      totalLogs: totalLogs,
                      totalPresent: totalPresent,
                      totalHalfDay: totalHalfDay,
                      totalLate: totalLate,
                      totalAbsent: totalAbsent,
                      totalWorkHoursFormatted: totalWorkHoursFormatted,
                      isDark: isDark,
                      cardBg: cardBg,
                      cardBorder: cardBorder,
                      textTitle: textTitle,
                      textSub: textSub,
                    );
                  }
                  // 💻 2. DESKTOP / TABLET VIEW (100% Full Width Table - Zero Side Gap)
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: cardBorder.withValues(alpha: 0.6),
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minWidth: constraints.maxWidth > 750
                                ? constraints.maxWidth
                                : 750,
                          ),
                          child: Table(
                            border: TableBorder(
                              horizontalInside: BorderSide(
                                color: cardBorder.withValues(alpha: 0.4),
                                width: 1,
                              ),
                              verticalInside: BorderSide(
                                color: cardBorder.withValues(alpha: 0.25),
                                width: 1,
                              ),
                            ),
                            defaultVerticalAlignment:
                                TableCellVerticalAlignment.middle,
                            columnWidths: const {
                              0: FlexColumnWidth(0.5), // #
                              1: FlexColumnWidth(1.4), // Work Date
                              2: FlexColumnWidth(0.8), // Day
                              3: FlexColumnWidth(1.2), // Check In
                              4: FlexColumnWidth(1.2), // Check Out
                              5: FlexColumnWidth(1.1), // Duration
                              6: FlexColumnWidth(1.0), // Overtime
                              7: FlexColumnWidth(1.2), // Status
                              8: FlexColumnWidth(0.8), // Action
                            },
                            children: [
                              // 1. TABLE HEADER ROW
                              TableRow(
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? const Color(0xFF1E293B)
                                      : const Color(0xFFF1F5F9),
                                ),
                                children: [
                                  _buildTableHeaderCell(
                                    '#',
                                    isDark,
                                    align: TextAlign.center,
                                  ),
                                  _buildTableHeaderCell('Work Date', isDark),
                                  _buildTableHeaderCell('Day', isDark),
                                  _buildTableHeaderCell('Check In', isDark),
                                  _buildTableHeaderCell('Check Out', isDark),
                                  _buildTableHeaderCell('Duration', isDark),
                                  _buildTableHeaderCell('Overtime', isDark),
                                  _buildTableHeaderCell(
                                    'Status',
                                    isDark,
                                    align: TextAlign.center,
                                  ),
                                  _buildTableHeaderCell(
                                    'Action',
                                    isDark,
                                    align: TextAlign.center,
                                  ),
                                ],
                              ),

                              // 2. DATA ROWS
                              ..._employeeAttendanceList.asMap().entries.map((
                                entry,
                              ) {
                                final idx = entry.key + 1;
                                final a = entry.value;

                                final rawDate =
                                    a['work_date']?.toString().split('T')[0] ??
                                    '';
                                String dayName = '--';
                                if (rawDate.isNotEmpty) {
                                  try {
                                    final parsedDate = DateTime.parse(rawDate);
                                    const weekdays = [
                                      'Mon',
                                      'Tue',
                                      'Wed',
                                      'Thu',
                                      'Fri',
                                      'Sat',
                                      'Sun',
                                    ];
                                    dayName = weekdays[parsedDate.weekday - 1];
                                  } catch (_) {}
                                }

                                final inTime =
                                    a['check_in_time'] ??
                                    (a['check_in'] != null
                                        ? a['check_in']
                                              .toString()
                                              .split('T')
                                              .last
                                              .substring(0, 8)
                                        : '--:--');

                                final outTime =
                                    a['check_out_time'] ??
                                    (a['check_out'] != null
                                        ? a['check_out']
                                              .toString()
                                              .split('T')
                                              .last
                                              .substring(0, 8)
                                        : '--:--');

                                final duration = _formatWorkDuration(
                                  a['work_minutes'] ??
                                      a['work_duration_minutes'],
                                  inTime,
                                  outTime,
                                );

                                final status = a['status'] ?? 'Present';
                                final overtime =
                                    (a['overtime_hours'] != null &&
                                        double.tryParse(
                                              a['overtime_hours'].toString(),
                                            ) !=
                                            null &&
                                        double.parse(
                                              a['overtime_hours'].toString(),
                                            ) >
                                            0)
                                    ? '+${a['overtime_hours']}h'
                                    : '--';

                                Color statusColor = const Color(0xFF059669);
                                if (status == 'Late')
                                  statusColor = const Color(0xFFF59E0B);
                                if (status == 'Half-Day')
                                  statusColor = const Color(0xFF8B5CF6);
                                if (status == 'Absent')
                                  statusColor = Colors.redAccent;

                                final isEven = entry.key % 2 == 0;
                                final rowBg = isEven
                                    ? (isDark
                                          ? Colors.white.withValues(
                                              alpha: 0.015,
                                            )
                                          : Colors.white)
                                    : (isDark
                                          ? Colors.white.withValues(
                                              alpha: 0.035,
                                            )
                                          : const Color(0xFFFFFFFF));

                                return TableRow(
                                  decoration: BoxDecoration(color: rowBg),
                                  children: [
                                    // #
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 10,
                                      ),
                                      child: Text(
                                        '$idx',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: textSub,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    // Date
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 10,
                                      ),
                                      child: Text(
                                        rawDate,
                                        style: TextStyle(
                                          color: textTitle,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    // Day
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 10,
                                      ),
                                      child: Text(
                                        dayName,
                                        style: TextStyle(
                                          color: textSub,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ),
                                    // In Time
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 10,
                                      ),
                                      child: Text(
                                        inTime,
                                        style: TextStyle(
                                          color: textTitle,
                                          fontSize: 12,
                                          fontFamily: 'monospace',
                                        ),
                                      ),
                                    ),
                                    // Out Time
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 10,
                                      ),
                                      child: Text(
                                        outTime,
                                        style: TextStyle(
                                          color: textTitle,
                                          fontSize: 12,
                                          fontFamily: 'monospace',
                                        ),
                                      ),
                                    ),
                                    // Duration
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 10,
                                      ),
                                      child: Text(
                                        duration,
                                        style: TextStyle(
                                          color: textTitle,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    // Overtime
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 10,
                                      ),
                                      child: Text(
                                        overtime,
                                        style: TextStyle(
                                          color: overtime != '--'
                                              ? const Color(0xFF059669)
                                              : textSub,
                                          fontSize: 11.5,
                                          fontWeight: overtime != '--'
                                              ? FontWeight.bold
                                              : FontWeight.normal,
                                        ),
                                      ),
                                    ),
                                    // Status Badge
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 6,
                                      ),
                                      child: Center(
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: statusColor.withValues(
                                              alpha: 0.12,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                            border: Border.all(
                                              color: statusColor.withValues(
                                                alpha: 0.3,
                                              ),
                                            ),
                                          ),
                                          child: Text(
                                            status,
                                            style: TextStyle(
                                              color: statusColor,
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    // Action Override
                                    Center(
                                      child: _canOverrideAttendance
                                          ? IconButton(
                                              icon: const Icon(
                                                Icons.edit_outlined,
                                                size: 15,
                                              ),
                                              color: const Color(0xFF059669),
                                              tooltip: 'Override Attendance',
                                              padding: EdgeInsets.zero,
                                              constraints: const BoxConstraints(
                                                minWidth: 28,
                                                minHeight: 28,
                                              ),
                                              onPressed: () =>
                                                  _openEditAttendanceDialog(a),
                                            )
                                          : const SizedBox.shrink(),
                                    ),
                                  ],
                                );
                              }),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
        const SizedBox(height: 16),

        // Recent Leaves Card
        _buildFrostedSectionCard(
          title: 'Leave Applications History',
          icon: Icons.event_note_rounded,
          cardBg: cardBg,
          cardBorder: cardBorder,
          textTitle: textTitle,
          children: [
            leavesList.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: Text(
                        'No leave applications recorded.',
                        style: TextStyle(color: textSub, fontSize: 12),
                      ),
                    ),
                  )
                : Column(
                    children: leavesList.map((l) {
                      final type = l['leave_type'] ?? 'Leave';
                      final days = l['total_days'] ?? 1;
                      final status = (l['status'] ?? 'PENDING')
                          .toString()
                          .toUpperCase();
                      final reason = l['reason'] ?? 'Personal Reason';

                      Color stColor = const Color(0xFFD97706);
                      if (status == 'APPROVED')
                        stColor = const Color(0xFF059669);
                      if (status == 'REJECTED') stColor = Colors.redAccent;

                      return Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              color: cardBorder.withValues(alpha: 0.5),
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(7),
                              decoration: BoxDecoration(
                                color: stColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                Icons.event_note,
                                color: stColor,
                                size: 18,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '$type ($days Day) • $reason',
                                    style: TextStyle(
                                      color: textTitle,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    'Submitted Request',
                                    style: TextStyle(
                                      color: textSub,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: stColor.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                status,
                                style: TextStyle(
                                  color: stColor,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
          ],
        ),
      ],
    );
  }

  // ================= 💰 TAB 5: SALARY & DYNAMIC ATTENDANCE PAYROLL =================
  // Widget _buildTab5Payroll(
  //   Color cardBg,
  //   Color cardBorder,
  //   Color textTitle,
  //   Color textSub,
  //   bool isDark,
  // ) {
  //   final emp = _data['employee'] ?? {};
  //   final perf = _data['performance'] ?? {};
  //
  //   final double baseSalary =
  //       double.tryParse(emp['salary_base']?.toString() ?? '0') ?? 0.0;
  //   final customDeduction = double.tryParse(
  //     emp['unpaid_leave_per_day_deduction']?.toString() ?? '',
  //   );
  //   final double perDayDeduction =
  //       (customDeduction != null && customDeduction > 0)
  //       ? customDeduction
  //       : (baseSalary > 0 ? (baseSalary / 30.0) : 0.0);
  //
  //   final double hourlyRate = perDayDeduction > 0
  //       ? (perDayDeduction / 8.0)
  //       : 0.0;
  //
  //   final int totalShifts =
  //       int.tryParse(perf['total_shifts']?.toString() ?? '0') ?? 0;
  //   final int presentShifts =
  //       int.tryParse(perf['present_shifts']?.toString() ?? '0') ?? 0;
  //   final int onTimeShifts =
  //       int.tryParse(perf['on_time_shifts']?.toString() ?? '0') ?? 0;
  //   final double totalOvertime = (perf['total_overtime'] is num
  //       ? (perf['total_overtime'] as num).toDouble()
  //       : double.tryParse(perf['total_overtime']?.toString() ?? '0') ?? 0.0);
  //   final int approvedLeaves =
  //       int.tryParse(perf['approved_leave_days']?.toString() ?? '0') ?? 0;
  //
  //   final int absentDays = (totalShifts > presentShifts)
  //       ? (totalShifts - presentShifts)
  //       : 0;
  //   final double totalDeduction = absentDays * perDayDeduction;
  //   final double overtimeEarning = totalOvertime * hourlyRate;
  //   final double grossEarning = baseSalary + overtimeEarning;
  //   final double netPayable = (grossEarning - totalDeduction).clamp(
  //     0.0,
  //     double.infinity,
  //   );
  //
  //   return ListView(
  //     padding: const EdgeInsets.only(top: 14, bottom: 24),
  //     children: [
  //       // 4 KPI Summary Cards
  //       LayoutBuilder(
  //         builder: (context, constraints) {
  //           final isMobile = constraints.maxWidth < 650;
  //
  //           final card1 = _buildMetricCard(
  //             title: 'Monthly Base Pay',
  //             value: baseSalary > 0
  //                 ? '₹${baseSalary.toStringAsFixed(0)}'
  //                 : 'Not Configured',
  //             subtitle: 'Fixed monthly base',
  //             icon: Icons.payments_outlined,
  //             color: const Color(0xFF059669),
  //             cardBg: cardBg,
  //             cardBorder: cardBorder,
  //             textTitle: textTitle,
  //             textSub: textSub,
  //           );
  //
  //           final card2 = _buildMetricCard(
  //             title: 'Shifts & Presence',
  //             value: '$presentShifts / ${totalShifts > 0 ? totalShifts : 30}',
  //             subtitle: '${perf['attendance_rate'] ?? 100}% Shift Presence',
  //             icon: Icons.event_available_rounded,
  //             color: const Color(0xFF0284C7),
  //             cardBg: cardBg,
  //             cardBorder: cardBorder,
  //             textTitle: textTitle,
  //             textSub: textSub,
  //           );
  //
  //           final card3 = _buildMetricCard(
  //             title: 'Absence Cut (LWP)',
  //             value: '-₹${totalDeduction.toStringAsFixed(2)}',
  //             subtitle: '$absentDays Days Unpaid',
  //             icon: Icons.money_off_csred_rounded,
  //             color: const Color(0xFFDC2626),
  //             cardBg: cardBg,
  //             cardBorder: cardBorder,
  //             textTitle: textTitle,
  //             textSub: textSub,
  //           );
  //
  //           final card4 = _buildMetricCard(
  //             title: 'Net In-Hand Payable',
  //             value: '₹${netPayable.toStringAsFixed(2)}',
  //             subtitle: 'Disbursable Payout',
  //             icon: Icons.account_balance_wallet_rounded,
  //             color: const Color(0xFF10B981),
  //             cardBg: cardBg,
  //             cardBorder: cardBorder,
  //             textTitle: textTitle,
  //             textSub: textSub,
  //           );
  //
  //           if (isMobile) {
  //             return Column(
  //               children: [
  //                 Row(children: [card1, const SizedBox(width: 10), card2]),
  //                 const SizedBox(height: 10),
  //                 Row(children: [card3, const SizedBox(width: 10), card4]),
  //               ],
  //             );
  //           }
  //
  //           return Row(
  //             children: [
  //               card1,
  //               const SizedBox(width: 12),
  //               card2,
  //               const SizedBox(width: 12),
  //               card3,
  //               const SizedBox(width: 12),
  //               card4,
  //             ],
  //           );
  //         },
  //       ),
  //       const SizedBox(height: 16),
  //
  //       // 2 Side-by-Side Breakdown Cards (Desktop) or Stacked (Mobile)
  //       LayoutBuilder(
  //         builder: (context, constraints) {
  //           final isMobile = constraints.maxWidth < 750;
  //
  //           final cardStructure = _buildFrostedSectionCard(
  //             title: 'Salary Structure & Earning Policy',
  //             icon: Icons.receipt_long_outlined,
  //             cardBg: cardBg,
  //             cardBorder: cardBorder,
  //             textTitle: textTitle,
  //             trailing: _canManageStaff
  //                 ? IconButton(
  //                     icon: const Icon(
  //                       Icons.edit_outlined,
  //                       size: 18,
  //                       color: Color(0xFF059669),
  //                     ),
  //                     tooltip: 'Edit Base Salary',
  //                     padding: EdgeInsets.zero,
  //                     constraints: const BoxConstraints(
  //                       minWidth: 32,
  //                       minHeight: 32,
  //                     ),
  //                     onPressed: _openEditDetailsDialog,
  //                   )
  //                 : null,
  //             children: [
  //               _buildDetailRow(
  //                 'Base Monthly Salary',
  //                 baseSalary > 0
  //                     ? '₹${baseSalary.toStringAsFixed(2)} / month'
  //                     : 'Not Set',
  //                 textTitle,
  //                 textSub,
  //               ),
  //               _buildDetailRow(
  //                 'Standard Payroll Cycle',
  //                 '30 Days (Monthly Calendar)',
  //                 textTitle,
  //                 textSub,
  //               ),
  //               _buildDetailRow(
  //                 'Per-Day Earning Rate',
  //                 '₹${perDayDeduction.toStringAsFixed(2)} / day',
  //                 textTitle,
  //                 textSub,
  //               ),
  //               _buildDetailRow(
  //                 'Overtime Rate (1.0x)',
  //                 '₹${hourlyRate.toStringAsFixed(2)} / hour',
  //                 textTitle,
  //                 textSub,
  //               ),
  //               _buildDetailRow(
  //                 'Overtime Incentive Logged',
  //                 '+₹${overtimeEarning.toStringAsFixed(2)} (${totalOvertime}h logged)',
  //                 textTitle,
  //                 textSub,
  //               ),
  //               _buildDetailRow(
  //                 'Estimated Annual CTC',
  //                 '₹${(baseSalary * 12).toStringAsFixed(2)} / year',
  //                 textTitle,
  //                 textSub,
  //               ),
  //               _buildDetailRow(
  //                 'Payment Disbursement Mode',
  //                 'Direct Bank Transfer (NEFT/RTGS)',
  //                 textTitle,
  //                 textSub,
  //               ),
  //             ],
  //           );
  //
  //           final cardDeductions = _buildFrostedSectionCard(
  //             title: 'Attendance & Leave Linked Deductions',
  //             icon: Icons.rule_folder_outlined,
  //             cardBg: cardBg,
  //             cardBorder: cardBorder,
  //             textTitle: textTitle,
  //             children: [
  //               _buildDetailRow(
  //                 'Total Shift Records',
  //                 '$totalShifts machine check-ins',
  //                 textTitle,
  //                 textSub,
  //               ),
  //               _buildDetailRow(
  //                 'Present On Duty',
  //                 '$presentShifts shifts logged',
  //                 textTitle,
  //                 textSub,
  //               ),
  //               _buildDetailRow(
  //                 'On-Time Punctuality',
  //                 '$onTimeShifts / $totalShifts shifts (${perf['punctuality_rate'] ?? 100}%)',
  //                 textTitle,
  //                 textSub,
  //               ),
  //               _buildDetailRow(
  //                 'Approved Paid Leaves',
  //                 '$approvedLeaves Days (₹0.00 Cut - Company Paid)',
  //                 textTitle,
  //                 textSub,
  //               ),
  //               _buildDetailRow(
  //                 'Unpaid Absences (LWP)',
  //                 '$absentDays Days',
  //                 textTitle,
  //                 textSub,
  //               ),
  //               _buildDetailRow(
  //                 'Daily Deduction Rate Applied',
  //                 '₹${perDayDeduction.toStringAsFixed(2)} / day',
  //                 textTitle,
  //                 textSub,
  //               ),
  //               _buildDetailRow(
  //                 'Total Loss of Pay Deduction',
  //                 '-₹${totalDeduction.toStringAsFixed(2)}',
  //                 const Color(0xFFDC2626),
  //                 textSub,
  //               ),
  //             ],
  //           );
  //
  //           if (isMobile) {
  //             return Column(
  //               children: [
  //                 cardStructure,
  //                 const SizedBox(height: 16),
  //                 cardDeductions,
  //               ],
  //             );
  //           }
  //
  //           return IntrinsicHeight(
  //             child: Row(
  //               crossAxisAlignment: CrossAxisAlignment.stretch,
  //               children: [
  //                 Expanded(child: cardStructure),
  //                 const SizedBox(width: 16),
  //                 Expanded(child: cardDeductions),
  //               ],
  //             ),
  //           );
  //         },
  //       ),
  //       const SizedBox(height: 16),
  //
  //       // Payslip Payout Summary Box
  //       ClipRRect(
  //         borderRadius: BorderRadius.circular(16),
  //         child: BackdropFilter(
  //           filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
  //           child: Container(
  //             padding: const EdgeInsets.all(20),
  //             decoration: BoxDecoration(
  //               color: isDark
  //                   ? const Color(0xFF0F172A).withValues(alpha: 0.8)
  //                   : Colors.white.withValues(alpha: 0.9),
  //               borderRadius: BorderRadius.circular(16),
  //               border: Border.all(
  //                 color: isDark
  //                     ? const Color(0xFF059669).withValues(alpha: 0.4)
  //                     : const Color(0xFF059669).withValues(alpha: 0.25),
  //               ),
  //             ),
  //             child: Column(
  //               crossAxisAlignment: CrossAxisAlignment.start,
  //               children: [
  //                 Wrap(
  //                   alignment: WrapAlignment.spaceBetween,
  //                   crossAxisAlignment: WrapCrossAlignment.center,
  //                   spacing: 10,
  //                   runSpacing: 10,
  //                   children: [
  //                     Row(
  //                       children: [
  //                         Container(
  //                           padding: const EdgeInsets.all(8),
  //                           decoration: BoxDecoration(
  //                             color: const Color(0xFF059669)
  //                                 .withValues(alpha: 0.15),
  //                             borderRadius: BorderRadius.circular(10),
  //                           ),
  //                           child: const Icon(
  //                             Icons.fact_check_outlined,
  //                             color: Color(0xFF059669),
  //                             size: 20,
  //                           ),
  //                         ),
  //                         const SizedBox(width: 12),
  //                         Expanded(
  //                           child: Column(
  //                             crossAxisAlignment: CrossAxisAlignment.start,
  //                             children: [
  //                               Text(
  //                                 'Monthly Payroll Calculation Statement',
  //                                 style: TextStyle(
  //                                   color: textTitle,
  //                                   fontSize: 14.5,
  //                                   fontWeight: FontWeight.bold,
  //                                 ),
  //                               ),
  //                               const SizedBox(height: 2),
  //                               Text(
  //                                 'Dynamically computed based on real machine punches & leave records',
  //                                 style: TextStyle(
  //                                   color: textSub,
  //                                   fontSize: 11.5,
  //                                 ),
  //                               ),
  //                             ],
  //                           ),
  //                         ),
  //                       ],
  //                     ),
  //                     Container(
  //                       padding: const EdgeInsets.symmetric(
  //                         horizontal: 10,
  //                         vertical: 5,
  //                       ),
  //                       decoration: BoxDecoration(
  //                         color: const Color(0xFF059669)
  //                             .withValues(alpha: 0.15),
  //                         borderRadius: BorderRadius.circular(8),
  //                         border: Border.all(
  //                           color: const Color(0xFF059669)
  //                               .withValues(alpha: 0.3),
  //                         ),
  //                       ),
  //                       child: const Row(
  //                         mainAxisSize: MainAxisSize.min,
  //                         children: [
  //                           Icon(
  //                             Icons.check_circle_outline,
  //                             size: 13,
  //                             color: Color(0xFF059669),
  //                           ),
  //                           SizedBox(width: 5),
  //                           Text(
  //                             'Auto-Computed Payout',
  //                             style: TextStyle(
  //                               color: Color(0xFF059669),
  //                               fontSize: 11,
  //                               fontWeight: FontWeight.bold,
  //                             ),
  //                           ),
  //                         ],
  //                       ),
  //                     ),
  //                   ],
  //                 ),
  //                 const SizedBox(height: 18),
  //                 Container(
  //                   padding: const EdgeInsets.all(14),
  //                   decoration: BoxDecoration(
  //                     color: isDark
  //                         ? Colors.white.withValues(alpha: 0.03)
  //                         : const Color(0xFFFFFFFF),
  //                     borderRadius: BorderRadius.circular(12),
  //                     border: Border.all(color: cardBorder),
  //                   ),
  //                   child: Column(
  //                     children: [
  //                       _buildDetailRow(
  //                         'Gross Base Pay (Monthly)',
  //                         '₹${baseSalary.toStringAsFixed(2)}',
  //                         textTitle,
  //                         textSub,
  //                       ),
  //                       _buildDetailRow(
  //                         '(+) Overtime Earnings',
  //                         '+₹${overtimeEarning.toStringAsFixed(2)}',
  //                         const Color(0xFF059669),
  //                         textSub,
  //                       ),
  //                       _buildDetailRow(
  //                         '(-) Loss of Pay / Absence Deductions',
  //                         '-₹${totalDeduction.toStringAsFixed(2)}',
  //                         const Color(0xFFDC2626),
  //                         textSub,
  //                       ),
  //                       Padding(
  //                         padding: const EdgeInsets.symmetric(vertical: 8),
  //                         child: Divider(color: cardBorder, height: 1),
  //                       ),
  //                       Row(
  //                         mainAxisAlignment: MainAxisAlignment.spaceBetween,
  //                         children: [
  //                           Expanded(
  //                             child: Text(
  //                               'Net In-Hand Payable Salary',
  //                               style: TextStyle(
  //                                 color: textTitle,
  //                                 fontSize: 13.5,
  //                                 fontWeight: FontWeight.bold,
  //                               ),
  //                               overflow: TextOverflow.ellipsis,
  //                             ),
  //                           ),
  //                           const SizedBox(width: 8),
  //                           Text(
  //                             '₹${netPayable.toStringAsFixed(2)}',
  //                             style: const TextStyle(
  //                               color: Color(0xFF059669),
  //                               fontSize: 17,
  //                               fontWeight: FontWeight.w800,
  //                             ),
  //                           ),
  //                         ],
  //                       ),
  //                     ],
  //                   ),
  //                 ),
  //               ],
  //             ),
  //           ),
  //         ),
  //       ),
  //     ],
  //   );
  // }

  // ================= 🎨 UI HELPER BUILDERS =================
  Widget _buildMetricCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
    required Color cardBg,
    required Color cardBorder,
    required Color textTitle,
    required Color textSub,
    bool showIcon = true,
    double? progressValue,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(showIcon ? 16 : 12),
          border: Border.all(color: cardBorder),
          boxShadow: showIcon
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.03),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: textSub,
                      fontSize: showIcon ? 11 : 12,
                      fontWeight: showIcon ? FontWeight.w600 : FontWeight.w500,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (showIcon)
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icon, color: color, size: 15),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              value,
              style: TextStyle(
                color: textTitle,
                fontSize: showIcon ? 18 : 20,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 3),
            Text(
              subtitle,
              style: TextStyle(
                color: textSub,
                fontSize: showIcon ? 10.5 : 11.5,
                fontWeight: FontWeight.w400,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (progressValue != null) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: progressValue,
                  minHeight: 4,
                  backgroundColor: cardBorder.withValues(alpha: 0.7),
                  valueColor: AlwaysStoppedAnimation<Color>(color),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFrostedSectionCard({
    required String title,
    required IconData icon,
    required Color cardBg,
    required Color cardBorder,
    required Color textTitle,
    required List<Widget> children,
    Widget? trailing,
    bool cleanHeader = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(cleanHeader ? 14 : 18),
        border: Border.all(color: cardBorder),
        boxShadow: cleanHeader
            ? null
            : [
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
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    if (!cleanHeader) ...[
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: const Color(0xFF059669).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          icon,
                          color: const Color(0xFF059669),
                          size: 16,
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Text(
                        cleanHeader ? title : title.toUpperCase(),
                        style: TextStyle(
                          color: textTitle,
                          fontSize: cleanHeader ? 15 : 12.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: cleanHeader ? -0.2 : 0.5,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 6), trailing],
            ],
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }

  Widget _buildDetailRow(
    String label,
    String value,
    Color textTitle,
    Color textSub, {
    Widget? customValue,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 7.0),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: textSub.withValues(alpha: 0.08),
            width: 0.8,
          ),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: textSub,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 10),
          if (customValue != null)
            customValue
          else
            Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                color: textTitle,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildLeaveQuotaProgressBar({
    required String title,
    required int current,
    required int total,
    required Color color,
    required Color textTitle,
    required Color textSub,
  }) {
    final double pct = total > 0 ? (current / total).clamp(0.0, 1.0) : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: textSub,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
              RichText(
                text: TextSpan(
                  children: [
                    TextSpan(
                      text: '$current / $total ',
                      style: TextStyle(
                        color: textTitle,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    TextSpan(
                      text: 'days left',
                      style: TextStyle(color: textSub, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: pct,
              minHeight: 6,
              backgroundColor: color.withValues(alpha: 0.12),
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroMeta(IconData icon, String label, Color textSub) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: textSub),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(color: textSub, fontSize: 11.5)),
      ],
    );
  }

  Widget _buildPermissionCategory(String title, Color textTitle) {
    return Padding(
      padding: const EdgeInsets.only(top: 8.0, bottom: 6.0),
      child: Text(
        title,
        style: TextStyle(
          color: textTitle,
          fontSize: 13,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildPermissionSwitch(
      String key,
      String title,
      String subtitle,
      Color textTitle,
      Color textSub, {
        List<String>? syncedKeys,
        bool defaultValue = true,
      }) {
    final keysToToggle = syncedKeys ?? [key];
    final isAllowed = syncedKeys != null
        ? keysToToggle.any((k) => _permissions[k] ?? false)
        : (_permissions[key] ?? defaultValue);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: textTitle,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(color: textSub, fontSize: 10.5),
                ),
              ],
            ),
          ),
          Switch(
            value: isAllowed,
            activeThumbColor: Colors.white,
            activeTrackColor: const Color(0xFF059669),
            onChanged: _isSuperAdmin
                ? (val) {
                    setState(() {
                      for (final k in keysToToggle) {
                        _permissions[k] = val;
                      }
                    });
                  }
                : null,
          ),
        ],
      ),
    );
  }

  Widget _buildMobileMonthlyStatTile(
    String label,
    String value,
    String subtitle,
    IconData icon,
    Color color,
    Color textTitle,
    Color textSub,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark
            ? color.withValues(alpha: 0.08)
            : color.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: TextStyle(
                  color: textTitle,
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                'Days',
                style: TextStyle(
                  color: textSub,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: TextStyle(
              color: textSub.withValues(alpha: 0.8),
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileMonthlyAttendanceView({
    required BuildContext context,
    required int totalLogs,
    required int totalPresent,
    required int totalHalfDay,
    required int totalLate,
    required int totalAbsent,
    required String totalWorkHoursFormatted,
    required bool isDark,
    required Color cardBg,
    required Color cardBorder,
    required Color textTitle,
    required Color textSub,
  }) {
    final periodName = _attCustomRange != null
        ? '${_attCustomRange!.start.day}/${_attCustomRange!.start.month} - ${_attCustomRange!.end.day}/${_attCustomRange!.end.month} $_attYear'
        : (_attMonth == 0
              ? 'Full Year $_attYear'
              : '${_attMonthNames[_attMonth - 1]} $_attYear');

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF0F172A).withValues(alpha: 0.6)
            : const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cardBorder.withValues(alpha: 0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: const Color(0xFF059669).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.event_available_rounded,
                  size: 16,
                  color: Color(0xFF059669),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$periodName Summary',
                      style: TextStyle(
                        color: textTitle,
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      'Monthly Attendance Breakdown',
                      style: TextStyle(color: textSub, fontSize: 11),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF059669).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: const Color(0xFF059669).withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  '$totalPresent Days In',
                  style: const TextStyle(
                    color: Color(0xFF059669),
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          Row(
            children: [
              Expanded(
                child: _buildMobileMonthlyStatTile(
                  'Present Days',
                  '$totalPresent',
                  'Pura Din Aaye',
                  Icons.check_circle_rounded,
                  const Color(0xFF059669),
                  textTitle,
                  textSub,
                  isDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMobileMonthlyStatTile(
                  'Half-Day Leaves',
                  '$totalHalfDay',
                  'Aadhe Din Leave',
                  Icons.hourglass_bottom_rounded,
                  const Color(0xFF8B5CF6),
                  textTitle,
                  textSub,
                  isDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildMobileMonthlyStatTile(
                  'Late Arrivals',
                  '$totalLate',
                  'Der Se Aaye',
                  Icons.access_time_filled_rounded,
                  const Color(0xFFF59E0B),
                  textTitle,
                  textSub,
                  isDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMobileMonthlyStatTile(
                  'Absent Days',
                  '$totalAbsent',
                  'Gair-hazir Din',
                  Icons.cancel_rounded,
                  Colors.redAccent,
                  textTitle,
                  textSub,
                  isDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.black.withValues(alpha: 0.25)
                  : Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: cardBorder.withValues(alpha: 0.55)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.timer_outlined,
                  size: 16,
                  color: Color(0xFF2563EB),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      style: TextStyle(color: textSub, fontSize: 12),
                      children: [
                        const TextSpan(text: 'Total Working Hours: '),
                        TextSpan(
                          text: totalWorkHoursFormatted,
                          style: TextStyle(
                            color: textTitle,
                            fontSize: 12.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '$totalLogs Logs',
                  style: TextStyle(
                    color: textSub,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF059669),
                side: BorderSide(
                  color: const Color(0xFF059669).withValues(alpha: 0.45),
                ),
                padding: const EdgeInsets.symmetric(vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              icon: const Icon(Icons.receipt_long_rounded, size: 16),
              label: Text(
                'View Daily Punch History ($totalLogs Records)',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: () => _openMobileAttendanceBottomSheet(
                context,
                isDark,
                cardBg,
                cardBorder,
                textTitle,
                textSub,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openMobileAttendanceBottomSheet(
    BuildContext context,
    bool isDark,
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.75,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          builder: (_, scrollController) {
            return Container(
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF0F172A) : Colors.white,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(20),
                ),
                border: Border.all(color: cardBorder),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: cardBorder,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.history_rounded,
                          size: 18,
                          color: Color(0xFF059669),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Daily Punch Logs (${_employeeAttendanceList.length})',
                          style: TextStyle(
                            color: textTitle,
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, size: 20),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: cardBorder.withValues(alpha: 0.5)),
                  Expanded(
                    child: ListView.separated(
                      controller: scrollController,
                      padding: const EdgeInsets.all(14),
                      itemCount: _employeeAttendanceList.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (c, index) {
                        final a = _employeeAttendanceList[index];
                        final rawDate =
                            a['work_date']?.toString().split('T')[0] ?? '';
                        String dayName = '--';
                        if (rawDate.isNotEmpty) {
                          try {
                            final parsedDate = DateTime.parse(rawDate);
                            const weekdays = [
                              'Monday',
                              'Tuesday',
                              'Wednesday',
                              'Thursday',
                              'Friday',
                              'Saturday',
                              'Sunday',
                            ];
                            dayName = weekdays[parsedDate.weekday - 1];
                          } catch (_) {}
                        }

                        final inTime =
                            a['check_in_time'] ??
                            (a['check_in'] != null
                                ? a['check_in']
                                      .toString()
                                      .split('T')
                                      .last
                                      .substring(0, 8)
                                : '--:--');

                        final outTime =
                            a['check_out_time'] ??
                            (a['check_out'] != null
                                ? a['check_out']
                                      .toString()
                                      .split('T')
                                      .last
                                      .substring(0, 8)
                                : '--:--');

                        final duration = _formatWorkDuration(
                          a['work_minutes'] ?? a['work_duration_minutes'],
                          inTime,
                          outTime,
                        );

                        final status = a['status'] ?? 'Present';
                        final overtime =
                            (a['overtime_hours'] != null &&
                                double.tryParse(
                                      a['overtime_hours'].toString(),
                                    ) !=
                                    null &&
                                double.parse(a['overtime_hours'].toString()) >
                                    0)
                            ? '+${a['overtime_hours']}h'
                            : null;

                        Color statusColor = const Color(0xFF059669);
                        if (status == 'Late')
                          statusColor = const Color(0xFFF59E0B);
                        if (status == 'Half-Day')
                          statusColor = const Color(0xFF8B5CF6);
                        if (status == 'Absent') statusColor = Colors.redAccent;

                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.035)
                                : const Color(0xFFFFFFFF),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: cardBorder.withValues(alpha: 0.7),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(
                                    Icons.calendar_today_rounded,
                                    size: 14,
                                    color: Color(0xFF059669),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    rawDate,
                                    style: TextStyle(
                                      color: textTitle,
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '($dayName)',
                                    style: TextStyle(
                                      color: textSub,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                  const Spacer(),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: statusColor.withValues(
                                        alpha: 0.12,
                                      ),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: statusColor.withValues(
                                          alpha: 0.3,
                                        ),
                                      ),
                                    ),
                                    child: Text(
                                      status,
                                      style: TextStyle(
                                        color: statusColor,
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  if (_canOverrideAttendance) ...[
                                    const SizedBox(width: 4),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.edit_outlined,
                                        size: 16,
                                      ),
                                      color: const Color(0xFF059669),
                                      tooltip: 'Override Attendance',
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 26,
                                        minHeight: 26,
                                      ),
                                      onPressed: () {
                                        Navigator.pop(ctx);
                                        _openEditAttendanceDialog(a);
                                      },
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.black.withValues(alpha: 0.25)
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: cardBorder.withValues(alpha: 0.45),
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceAround,
                                  children: [
                                    _buildMobileAttMetric(
                                      'In Time',
                                      inTime,
                                      Icons.login_rounded,
                                      const Color(0xFF059669),
                                      textTitle,
                                      textSub,
                                    ),
                                    Container(
                                      width: 1,
                                      height: 24,
                                      color: cardBorder.withValues(alpha: 0.35),
                                    ),
                                    _buildMobileAttMetric(
                                      'Out Time',
                                      outTime,
                                      Icons.logout_rounded,
                                      const Color(0xFFD97706),
                                      textTitle,
                                      textSub,
                                    ),
                                    Container(
                                      width: 1,
                                      height: 24,
                                      color: cardBorder.withValues(alpha: 0.35),
                                    ),
                                    _buildMobileAttMetric(
                                      'Duration',
                                      duration,
                                      Icons.timer_outlined,
                                      const Color(0xFF2563EB),
                                      textTitle,
                                      textSub,
                                    ),
                                    if (overtime != null) ...[
                                      Container(
                                        width: 1,
                                        height: 24,
                                        color: cardBorder.withValues(
                                          alpha: 0.35,
                                        ),
                                      ),
                                      _buildMobileAttMetric(
                                        'Overtime',
                                        overtime,
                                        Icons.add_circle_outline_rounded,
                                        const Color(0xFF10B981),
                                        textTitle,
                                        textSub,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildMobileAttMetric(
    String label,
    String value,
    IconData icon,
    Color iconColor,
    Color textTitle,
    Color textSub,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 11, color: iconColor),
            const SizedBox(width: 3),
            Text(
              label,
              style: TextStyle(
                color: textSub,
                fontSize: 10,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: TextStyle(
            color: textTitle,
            fontSize: 12,
            fontWeight: FontWeight.bold,
            fontFamily: 'monospace',
          ),
        ),
      ],
    );
  }

  Widget _buildLeaveQuotaCard(
    String type,
    String quota,
    Color color,
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
  ) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cardBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              type,
              style: TextStyle(
                color: textSub,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 6),
            Text(
              quota,
              style: TextStyle(
                color: color,
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
// 
//   Widget _buildFormSectionTitle(String title, Color color) {
//     return Text(
//       title,
//       style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.bold),
//     );
//   }

  Widget _buildTextField(
    String label,
    TextEditingController ctrl,
    IconData icon,
    bool isDark, {
    bool required = false,
    bool readOnly = false,
    String? hint,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$label${required ? " *" : ""}',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            color: isDark ? Colors.white70 : const Color(0xFF475569),
          ),
        ),
        const SizedBox(height: 4),
        TextFormField(
          controller: ctrl,
          readOnly: readOnly,
          validator: required
              ? (v) => v!.trim().isEmpty ? '$label is required' : null
              : null,
          style: TextStyle(
            color: readOnly
                ? (isDark ? Colors.white54 : const Color(0xFF64748B))
                : (isDark ? Colors.white : const Color(0xFF0F172A)),
            fontSize: 12.5,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(
              color: isDark ? Colors.white30 : Colors.black38,
              fontSize: 11.5,
            ),
            prefixIcon: Icon(
              icon,
              color: isDark ? Colors.white54 : Colors.black45,
              size: 16,
            ),
            suffixIcon: readOnly
                ? Icon(
                    Icons.lock_outline_rounded,
                    size: 16,
                    color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
                  )
                : null,
            filled: true,
            fillColor: isDark
                ? Colors.white.withValues(alpha: 0.05)
                : const Color(0xFFF1F5F9),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 10,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(
                color: isDark ? Colors.white12 : Colors.black12,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDropdownField<T>({
    required String label,
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
    required IconData icon,
    required bool isDark,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            color: isDark ? Colors.white70 : const Color(0xFF475569),
          ),
        ),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.05)
                : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              value: value,
              isExpanded: true,
              dropdownColor: isDark ? const Color(0xFF0F172A) : Colors.white,
              icon: Icon(
                Icons.arrow_drop_down,
                color: isDark ? Colors.white54 : Colors.black45,
              ),
              style: TextStyle(
                color: isDark ? Colors.white : const Color(0xFF0F172A),
                fontSize: 12.5,
              ),
              items: items,
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }
}

Widget _buildTableHeaderCell(
  String text,
  bool isDark, {
  TextAlign align = TextAlign.start,
}) {
  return Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
    child: Text(
      text,
      textAlign: align,
      style: TextStyle(
        color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
        fontSize: 11.5,
        fontWeight: FontWeight.bold,
        letterSpacing: 0.3,
      ),
    ),
  );
}

// 📌 Helper Delegate for Smooth Sticky Header in NestedScrollView
class _SliverTabBarDelegate extends SliverPersistentHeaderDelegate {
  final Widget child;
  final double height;
  final Color backgroundColor;

  _SliverTabBarDelegate(
    this.child, {
    required this.height,
    required this.backgroundColor,
  });

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(
      color: backgroundColor,
      alignment: Alignment.center,
      child: child,
    );
  }

  @override
  bool shouldRebuild(_SliverTabBarDelegate oldDelegate) {
    return oldDelegate.child != child || oldDelegate.height != height;
  }
}
