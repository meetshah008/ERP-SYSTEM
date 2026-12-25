import 'dart:convert';
import 'dart:ui';
import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/theme_controller.dart';
import '../../core/widgets/botanical_background.dart';
import '../../core/network/session_manager.dart';
// import '../../core/widgets/searchable_employee_dropdown.dart'; // replaced with AppDropdown
import '../../core/widgets/app_dropdown.dart';
import '../../core/network/api_client.dart';

String _dateOnly(DateTime date) =>
    "${date.year.toString().padLeft(4, '0')}-"
    "${date.month.toString().padLeft(2, '0')}-"
    "${date.day.toString().padLeft(2, '0')}";

/// Query params for the Leave Management list.
///
/// `all` (default) keeps the old behaviour. Period filters are sent to the
/// backend so large leave lists do not have to be downloaded in full.
List<String> buildLeaveQueryParams({
  Object? userId,
  String period = 'all',
  DateTimeRange? customRange,
  DateTime? now,
}) {
  final params = <String>[];
  if (userId != null) params.add('user_id=$userId');

  final today = now ?? DateTime.now();
  switch (period) {
    case 'current_month':
      params.add('month=${today.month}');
      params.add('year=${today.year}');
      break;
    case 'last_30_days':
      params.add('start_date=${_dateOnly(today.subtract(const Duration(days: 29)))}');
      params.add('end_date=${_dateOnly(today)}');
      break;
    case 'custom':
      if (customRange != null) {
        params.add('start_date=${_dateOnly(customRange.start)}');
        params.add('end_date=${_dateOnly(customRange.end)}');
      }
      break;
  }
  return params;
}

DateTime? _parseLeaveDate(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  final text = value.toString().trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text) ??
      DateTime.tryParse(text.replaceFirst(' ', 'T'));
}

/// Local mirror of the backend filter. The screen stays correct even before
/// the backend is restarted, and double-filtering is harmless.
List<dynamic> filterLeavesByPeriod(
  List<dynamic> leaves,
  String period, {
  DateTimeRange? customRange,
  DateTime? now,
}) {
  if (period == 'all') return leaves;

  final today = now ?? DateTime.now();
  int? month;
  int? year;
  DateTime? start;
  DateTime? end;

  switch (period) {
    case 'current_month':
      month = today.month;
      year = today.year;
      break;
    case 'last_30_days':
      start = today.subtract(const Duration(days: 29));
      end = today;
      break;
    case 'custom':
      start = customRange?.start;
      end = customRange?.end;
      break;
  }

  if (month == null && start == null) return leaves;

  return leaves.where((leave) {
    final raw = leave is Map
        ? (leave['start_date'] ?? leave['created_at'])
        : null;
    final parsed = _parseLeaveDate(raw);
    if (parsed == null) return false;
    if (month != null && year != null) {
      return parsed.year == year && parsed.month == month;
    }
    final date = DateTime(parsed.year, parsed.month, parsed.day);
    final from = DateTime(start!.year, start.month, start.day);
    final to = DateTime(end!.year, end.month, end.day);
    return !date.isBefore(from) && !date.isAfter(to);
  }).toList();
}

class LeaveManagementScreen extends StatefulWidget {
  const LeaveManagementScreen({super.key});

  @override
  State<LeaveManagementScreen> createState() => _LeaveManagementScreenState();
}

class _LeaveManagementScreenState extends State<LeaveManagementScreen> {
  List<dynamic> _leaves = [];
  List<dynamic> _employees = [];
  bool _isLoading = true;
  bool _canApplyLeave = false;
  bool _canApproveLeave = false;
  int? _currentUserId;
  int? _currentEmployeeId;
  String _currentUserRole = '';
  String _leaveScope = 'all'; // all | my_team

  // Default to current month view; user can switch to all time or custom range.
  String _leavePeriod = 'current_month'; // all | current_month | last_30_days | custom
  DateTimeRange? _leaveCustomRange;

  @override
  void initState() {
    super.initState();
    _loadPermissions(); // 👈 Call permission loader
    _fetchLeaves();
    _fetchEmployees();
  }

  Future<void> _loadPermissions() async {
    final session = await SessionManager.getUserSession();
    final canApply = await SessionManager.hasPermission('leaves_apply');
    final canApprove = await SessionManager.hasPermission('leaves_approve');
    if (mounted) {
      setState(() {
        _currentUserId = session['userId'];
        _currentEmployeeId = int.tryParse(session['employeeId']?.toString() ?? '');
        _currentUserRole = session['role'] ?? '';
        _canApplyLeave = canApply;
        _canApproveLeave = canApprove;
        if (!canApprove && session['role'] != 'Super Admin' && _leaveScope == 'all') {
          _leaveScope = 'my_leaves';
        }
      });
    }
  }

  // 1. Backend se Leaves mangwana (Role-Based Filtered)
  Future<void> _fetchLeaves() async {
    try {
      final session = await SessionManager.getUserSession();
      final currentUserId = session['userId'];
      final currentEmpId = int.tryParse(session['employeeId']?.toString() ?? '');
      final role = session['role'] ?? '';
      final canApprove = await SessionManager.hasPermission('leaves_approve');
      final isApproverOrAdmin = role == 'Super Admin' || canApprove;

      final queryParams = buildLeaveQueryParams(
        userId: ((!isApproverOrAdmin || _leaveScope == 'my_leaves') && currentUserId != null)
            ? currentUserId
            : null,
        period: _leavePeriod,
        customRange: _leaveCustomRange,
      );
      if (_leaveScope == 'my_team' && currentEmpId != null) {
        queryParams.add('scope=my_team');
        queryParams.add('manager_employee_id=$currentEmpId');
      } else if (!isApproverOrAdmin && _leaveScope != 'my_leaves' && currentEmpId != null) {
        queryParams.add('manager_employee_id=$currentEmpId');
      }
      final url = queryParams.isEmpty
          ? '${ApiClient.apiHost}/api/hr/leaves'
          : '${ApiClient.apiHost}/api/hr/leaves?${queryParams.join('&')}';

      final res = await ApiClient.get(Uri.parse(url));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && mounted) {
          setState(() {
            _leaves = data['data'] ?? [];
          });
        }
      } else {
        debugPrint('Fetch leaves failed with code: ${res.statusCode}');
      }
    } catch (e) {
      debugPrint('Error fetching leaves: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  bool _canApproveThisLeave(dynamic leave) {
    if (_canApproveLeave || _currentUserRole == 'Super Admin') return true;
    if (_currentEmployeeId == null) return false;
    final mgrId = int.tryParse(leave['reporting_manager_id']?.toString() ?? '');
    return mgrId == _currentEmployeeId;
  }

  bool get _hasDirectReports {
    if (_currentEmployeeId == null) return false;
    return _employees.any((e) => int.tryParse(e['reporting_manager_id']?.toString() ?? '') == _currentEmployeeId) ||
        _leaves.any((l) => int.tryParse(l['reporting_manager_id']?.toString() ?? '') == _currentEmployeeId);
  }

  // Helper: Display leaves list (Approver gets all, Manager gets own + team, Employee gets only own leaves)
  List<dynamic> get _displayLeaves {
    final isApproverOrAdmin = _currentUserRole == 'Super Admin' || _canApproveLeave;
    var visible = isApproverOrAdmin
        ? _leaves
        : _leaves.where((l) {
            final isOwn = _currentUserId != null && l['user_id'] == _currentUserId;
            final isTeam = _currentEmployeeId != null &&
                int.tryParse(l['reporting_manager_id']?.toString() ?? '') == _currentEmployeeId;
            return isOwn || isTeam;
          }).toList();
    if (_leaveScope == 'my_leaves') {
      visible = visible.where((l) {
        final isOwnUser = _currentUserId != null && l['user_id'] == _currentUserId;
        final isOwnEmp = _currentEmployeeId != null &&
            int.tryParse(l['employee_id']?.toString() ?? '') == _currentEmployeeId;
        return isOwnUser || isOwnEmp;
      }).toList();
    } else if (_leaveScope == 'my_team' && _currentEmployeeId != null) {
      visible = visible
          .where((l) => int.tryParse(l['reporting_manager_id']?.toString() ?? '') == _currentEmployeeId)
          .toList();
    }
    return filterLeavesByPeriod(
      visible,
      _leavePeriod,
      customRange: _leaveCustomRange,
    );
  }

  // 2. Employees mangwana (Apply leave ke dropdown ke liye)
  Future<void> _fetchEmployees() async {
    try {
      final res = await ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/hr/employees'));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && mounted) {
          setState(() {
            _employees = data['data'] ?? [];
          });
        }
      }
    } catch (_) {}
  }

  // 3. Leave Approve ya Reject karna
  Future<void> _updateStatus(int leaveId, String status) async {
    try {
      final session = await SessionManager.getUserSession();
      final currentUserId = session['userId'] ?? 1;

      final res = await ApiClient.put(
        Uri.parse('${ApiClient.apiHost}/api/hr/leaves/$leaveId/status'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'status': status, 'approved_by': currentUserId}),
      );

      final data = jsonDecode(res.body);
      if (data['success'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(data['message'] ?? 'Status updated'),
            backgroundColor: status == 'APPROVED' ? const Color(0xFF059669) : AppColors.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
        _fetchLeaves(); // Refresh list
        _fetchEmployees(); // Sync updated leave balances
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error),
      );
    }
  }

  // 3.1 Leave Deactivate / Reactivate karna (replaces permanent delete)
  void _confirmDeleteLeave(int leaveId) {
    final isDark = ThemeController.isDarkMode.value;
    final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? Colors.white70 : const Color(0xFF64748B);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: dialogBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            const Icon(Icons.delete_outline, color: Colors.redAccent, size: 22),
            const SizedBox(width: 8),
            Text('Delete Leave Application', style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Text(
          'Are you sure you want to delete this leave application? If it was approved, the deducted balance will be restored.',
          style: TextStyle(color: textSub, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancel', style: TextStyle(color: textSub)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              await _deleteLeave(leaveId);
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteLeave(int leaveId) async {
    try {
      final res = await ApiClient.delete(Uri.parse('${ApiClient.apiHost}/api/hr/leaves/$leaveId'));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(data['message'] ?? 'Leave application status updated.'),
              backgroundColor: const Color(0xFFD97706),
              behavior: SnackBarBehavior.floating,
            ),
          );
          _fetchLeaves(); // List refresh
          _fetchEmployees(); // Sync restored leave balances
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Server Error (${res.statusCode}): Please restart backend server.'),
            backgroundColor: Colors.redAccent,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e'), backgroundColor: Colors.redAccent),
      );
    }
  }

  // 4. Nayi Leave Apply karne ka Popup Form (With Start Date, End Date & Total Days)
  void _showApplyLeaveDialog() {
    final isApproverOrAdmin = _currentUserRole == 'Super Admin' || _canApproveLeave;
    dynamic myEmp;
    try {
      myEmp = _employees.firstWhere((e) => e['user_id'] == _currentUserId, orElse: () => null);
    } catch (_) {}

    int? selectedEmpId = (!isApproverOrAdmin && myEmp != null)
        ? myEmp['employee_id']
        : (_employees.isNotEmpty ? _employees[0]['employee_id'] : null);
    String selectedType = 'Casual Leave';
    final reasonCtrl = TextEditingController();
    DateTime startDate = DateTime.now();
    DateTime endDate = DateTime.now();
    bool isSubmitting = false;
    String? reasonError;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final isDark = ThemeController.isDarkMode.value;
          final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
          final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
          final textSub = isDark ? Colors.white70 : const Color(0xFF64748B);
          final inputBg = isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC);
          final inputBorder = isDark ? Colors.white24 : const Color(0xFFCBD5E1);
          final totalDays = endDate.difference(startDate).inDays + 1;

          return AlertDialog(
            backgroundColor: dialogBg,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: const Color(0xFF059669).withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
                  child: const Icon(Icons.event_available_rounded, color: Color(0xFF10B981), size: 20),
                ),
                const SizedBox(width: 10),
                Text('Apply Employee Leave', style: TextStyle(color: textTitle, fontSize: 17, fontWeight: FontWeight.bold)),
              ],
            ),
            content: SingleChildScrollView(
              child: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Employee Selection (Admin/Manager chooses staff, Regular Employee applies for self)
                    if (isApproverOrAdmin) ...[
                      AppDropdown<dynamic>(
                        label: 'Select Employee',
                        hint: 'Select Employee',
                        searchHint: 'Search employee by name or ID...',
                        icon: Icons.person_outline_rounded,
                        value: selectedEmpId,
                        showSearch: true,
                        isDark: isDark,
                        items: _employees.map((e) {
                          final id = e['employee_id'];
                          final name = e['full_name']?.toString() ?? 'Unknown';
                          final code = e['employee_code']?.toString() ?? '';
                          return AppDropdownItem<dynamic>(
                            value: id,
                            label: code.isNotEmpty ? '$name ($code)' : name,
                            searchText: '$name $code $id',
                          );
                        }).toList(),
                        onChanged: (val) {
                          setModalState(() {
                            selectedEmpId = val;
                          });
                        },
                      ),
                      const SizedBox(height: 14),
                    ] else ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.3)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.person_rounded, size: 16, color: Color(0xFF10B981)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                myEmp != null ? '${myEmp['full_name']} (${myEmp['emp_code'] ?? 'EMP'})' : 'Applying for Self',
                                style: TextStyle(color: textTitle, fontSize: 13, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    // Leave Type Dropdown
                    AppDropdown<String>(
                      label: 'Leave Type',
                      icon: Icons.event_note_rounded,
                      value: selectedType,
                      showSearch: false,
                      isDark: isDark,
                      items: ['Casual Leave', 'Sick Leave', 'Paid Leave', 'Unpaid Leave']
                          .map((t) => AppDropdownItem<String>(value: t, label: t))
                          .toList(),
                      onChanged: (val) => setModalState(() => selectedType = val ?? selectedType),
                    ),
                    const SizedBox(height: 14),

                    // 📅 START DATE & END DATE PICKERS
                    Row(
                      children: [
                        // Start Date
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Start Date', style: TextStyle(color: textSub, fontSize: 12, fontWeight: FontWeight.w600)),
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: () async {
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: startDate,
                                    firstDate: DateTime(2024),
                                    lastDate: DateTime(2030),
                                  );
                                  if (picked != null) {
                                    setModalState(() {
                                      startDate = picked;
                                      if (endDate.isBefore(startDate)) endDate = picked;
                                    });
                                  }
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: inputBg,
                                    border: Border.all(color: inputBorder),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.calendar_today_rounded, size: 14, color: Color(0xFF10B981)),
                                      const SizedBox(width: 8),
                                      Text(
                                        startDate.toIso8601String().split('T')[0],
                                        style: TextStyle(color: textTitle, fontSize: 12.5),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),

                        // End Date
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('End Date', style: TextStyle(color: textSub, fontSize: 12, fontWeight: FontWeight.w600)),
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: () async {
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: endDate.isBefore(startDate) ? startDate : endDate,
                                    firstDate: startDate,
                                    lastDate: DateTime(2030),
                                  );
                                  if (picked != null) {
                                    setModalState(() => endDate = picked);
                                  }
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: inputBg,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: inputBorder),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.event_repeat_rounded, size: 14, color: Color(0xFF10B981)),
                                      const SizedBox(width: 8),
                                      Text(
                                        endDate.toIso8601String().split('T')[0],
                                        style: TextStyle(color: textTitle, fontSize: 12.5),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Total Days Badge
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0284C7).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFF0284C7).withValues(alpha: 0.25)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.timer_outlined,
                            size: 14,
                            color: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Duration: $totalDays ${totalDays == 1 ? "Day" : "Days"}',
                            style: TextStyle(
                              color: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Live Connected Paid vs Unpaid Calculation Preview
                    Builder(
                      builder: (context) {
                        final dynamic selectedEmp = _employees.firstWhere(
                          (e) => e['employee_id'] == selectedEmpId,
                          orElse: () => null,
                        );

                        final casual = selectedEmp != null ? (selectedEmp['leave_balance_casual'] ?? 0) : 0;
                        final sick = selectedEmp != null ? (selectedEmp['leave_balance_sick'] ?? 0) : 0;
                        final paid = selectedEmp != null ? (selectedEmp['leave_balance_paid'] ?? 18) : 18;
                        final totalPaidLeft = (casual is int ? casual : int.tryParse(casual.toString()) ?? 0) +
                                              (sick is int ? sick : int.tryParse(sick.toString()) ?? 0) +
                                              (paid is int ? paid : int.tryParse(paid.toString()) ?? 18);

                        double rate = 1166.67;
                        if (selectedEmp != null && selectedEmp['unpaid_leave_per_day_deduction'] != null) {
                          rate = double.tryParse(selectedEmp['unpaid_leave_per_day_deduction'].toString()) ?? 1166.67;
                        }

                        final isUnpaidType = selectedType.toLowerCase().contains('unpaid');
                        final paidDaysCovered = isUnpaidType ? 0 : (totalDays <= totalPaidLeft ? totalDays : totalPaidLeft);
                        final unpaidDaysCount = totalDays - paidDaysCovered;
                        final totalDeduction = unpaidDaysCount * rate;

                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: unpaidDaysCount == 0
                                ? const Color(0xFF10B981).withValues(alpha: 0.1)
                                : const Color(0xFFF59E0B).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: unpaidDaysCount == 0
                                  ? const Color(0xFF10B981).withValues(alpha: 0.3)
                                  : const Color(0xFFF59E0B).withValues(alpha: 0.35),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    unpaidDaysCount == 0 ? Icons.check_circle_outline : Icons.warning_amber_rounded,
                                    size: 16,
                                    color: unpaidDaysCount == 0 ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Connected Quota Status',
                                    style: TextStyle(
                                      color: textTitle,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Remaining Paid Quotas: Casual: $casual | Sick: $sick | Annual: $paid (Total: $totalPaidLeft Days)',
                                style: TextStyle(color: textSub, fontSize: 11),
                              ),
                              const SizedBox(height: 6),
                              if (unpaidDaysCount == 0)
                                Text(
                                  '✅ 100% Paid Leave: All $totalDays day(s) will be deducted from Paid Leave balance. ₹0.00 salary deduction.',
                                  style: const TextStyle(color: Color(0xFF059669), fontSize: 11.5, fontWeight: FontWeight.bold),
                                )
                              else if (paidDaysCovered > 0)
                                Text(
                                  '⚠️ Split Deduction: $paidDaysCovered day(s) covered by Paid Leaves. Remaining $unpaidDaysCount day(s) will become Unpaid Leave (LWP) with ₹${totalDeduction.toStringAsFixed(2)} salary deduction.',
                                  style: const TextStyle(color: Color(0xFFD97706), fontSize: 11.5, fontWeight: FontWeight.bold),
                                )
                              else
                                Text(
                                  '🔴 Unpaid Leave (LWP): Paid balance exhausted. All $totalDays day(s) are Unpaid with ₹${totalDeduction.toStringAsFixed(2)} salary deduction.',
                                  style: const TextStyle(color: Colors.redAccent, fontSize: 11.5, fontWeight: FontWeight.bold),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 14),

                    // Reason Text
                    Text('Reason *', style: TextStyle(color: textSub, fontSize: 12, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: reasonCtrl,
                      maxLines: 2,
                      style: TextStyle(color: textTitle, fontSize: 13),
                      onChanged: (_) {
                        if (reasonError != null) {
                          setModalState(() => reasonError = null);
                        }
                      },
                      decoration: InputDecoration(
                        hintText: 'e.g. Urgent family matter / Fever',
                        hintStyle: TextStyle(color: textSub.withValues(alpha: 0.6), fontSize: 12),
                        errorText: reasonError,
                        filled: true,
                        fillColor: inputBg,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: inputBorder)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: inputBorder)),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF10B981))),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('Cancel', style: TextStyle(color: textSub, fontWeight: FontWeight.w600)),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF059669),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                ),
                icon: isSubmitting
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : const Icon(Icons.send_rounded, size: 16),
                label: Text(isSubmitting ? 'Submitting...' : 'Submit Application'),
                onPressed: (selectedEmpId == null || isSubmitting)
                    ? null
                    : () async {
                  if (reasonCtrl.text.trim().isEmpty) {
                    setModalState(() => reasonError = 'Please enter a reason for leave');
                    return;
                  }
                  setModalState(() => isSubmitting = true);
                  final payload = {
                    'company_id': 1,
                    'employee_id': selectedEmpId,
                    'leave_type': selectedType,
                    'start_date': startDate.toIso8601String().split('T')[0],
                    'end_date': endDate.toIso8601String().split('T')[0],
                    'total_days': totalDays,
                    'reason': reasonCtrl.text.trim(),
                  };

                  try {
                    final res = await ApiClient.post(
                      Uri.parse('${ApiClient.apiHost}/api/hr/leaves'),
                      headers: {'Content-Type': 'application/json'},
                      body: jsonEncode(payload),
                    );

                    if (res.statusCode == 201) {
                      Navigator.pop(ctx);
                      _fetchLeaves();
                      _fetchEmployees();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Leave application submitted & notified to Admin!'),
                            backgroundColor: Color(0xFF059669),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    } else {
                      setModalState(() => isSubmitting = false);
                      String errorMsg = 'Failed to apply leave (${res.statusCode})';
                      try {
                        final errData = jsonDecode(res.body);
                        if (errData is Map && errData['message'] != null) {
                          errorMsg = errData['message'].toString();
                          if (errData['error'] != null) {
                            errorMsg += ': ${errData['error']}';
                          }
                        }
                      } catch (_) {}
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(errorMsg),
                            backgroundColor: Colors.redAccent,
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    }
                  } catch (e) {
                    setModalState(() => isSubmitting = false);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Error: $e'),
                          backgroundColor: Colors.redAccent,
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                  }
                },
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeController.isDarkMode.value;
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? Colors.white.withValues(alpha: 0.6) : const Color(0xFF475569);
    final cardBg = isDark ? const Color(0xFF030D08).withValues(alpha: 0.55) : Colors.white;
    final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);
    final isDesktop = MediaQuery.sizeOf(context).width >= 650;

    final Widget mobileHeader = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Row(
        children: [
          if (Navigator.canPop(context)) ...[
            IconButton(
              icon: Icon(Icons.arrow_back_rounded, size: 21, color: textTitle),
              onPressed: () {
                if (Navigator.canPop(context)) Navigator.pop(context);
              },
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            ),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Text(
              'Leave Management',
              style: TextStyle(color: textTitle, fontSize: 17, fontWeight: FontWeight.bold),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (_canApplyLeave) ...[
            const SizedBox(width: 8),
            ElevatedButton.icon(
              icon: const Icon(Icons.add_rounded, size: 15),
              label: const Text('Apply Leave', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF059669),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                minimumSize: const Size(0, 34),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: _showApplyLeaveDialog,
            ),
          ],
        ],
      ),
    );

    final Widget emptyState = Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.event_available_outlined, size: 64, color: textSub.withValues(alpha: 0.3)),
            const SizedBox(height: 14),
            Text(
              _leavePeriod == 'all'
                  ? 'No leave applications found'
                  : 'No leave applications in this period',
              style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              _leavePeriod == 'all'
                  ? 'Click "+ Apply Leave" to create a new leave request.'
                  : 'Showing: $_activePeriodLabel',
              style: TextStyle(color: textSub, fontSize: 12),
              textAlign: TextAlign.center,
            ),
            if (_leavePeriod != 'all') ...[
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: _resetLeavePeriod,
                icon: const Icon(Icons.restore_rounded, size: 16),
                label: const Text('Show all leaves'),
              ),
            ],
          ],
        ),
      ),
    );

    final mainBody = SafeArea(
      child: !isDesktop
          ? CustomScrollView(
              slivers: [
                SliverToBoxAdapter(child: mobileHeader),
                SliverToBoxAdapter(
                  child: _buildLeaveFilterBar(isDark, textTitle, textSub, cardBg, cardBorder),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 6)),
                if (_isLoading)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: CircularProgressIndicator(color: Color(0xFF10B981))),
                  )
                else if (_displayLeaves.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: emptyState,
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => _buildLeaveCard(
                          _displayLeaves[index],
                          cardBg,
                          cardBorder,
                          textTitle,
                          textSub,
                          isDark,
                        ),
                        childCount: _displayLeaves.length,
                      ),
                    ),
                  ),
              ],
            )
          : Column(
              children: [
                // 1. TOP HEADER BANNER (Desktop)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Leave Management & Approvals', style: TextStyle(color: textTitle, fontSize: 18, fontWeight: FontWeight.bold)),
                            Text('Approve, reject, and review factory staff leave requests', style: TextStyle(color: textSub, fontSize: 11.5)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                if (_hasDirectReports || _canApproveLeave || _currentUserRole == 'Super Admin')
                  Container(
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: cardBorder)),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        if (_canApproveLeave || _currentUserRole == 'Super Admin')
                          Expanded(
                            child: _scopeTabButton(
                              label: 'All Leaves',
                              selected: _leaveScope == 'all',
                              isDark: isDark,
                              onTap: () {
                                setState(() => _leaveScope = 'all');
                                _fetchLeaves();
                              },
                            ),
                          ),
                        Expanded(
                          child: _scopeTabButton(
                            label: 'My Leaves',
                            selected: _leaveScope == 'my_leaves' ||
                                (!_canApproveLeave && _currentUserRole != 'Super Admin' && _leaveScope == 'all'),
                            isDark: isDark,
                            onTap: () {
                              setState(() => _leaveScope = 'my_leaves');
                              _fetchLeaves();
                            },
                          ),
                        ),
                        if (_hasDirectReports)
                          Expanded(
                            child: _scopeTabButton(
                              label: 'My Team',
                              selected: _leaveScope == 'my_team',
                              isDark: isDark,
                              onTap: () {
                                setState(() => _leaveScope = 'my_team');
                                _fetchLeaves();
                              },
                            ),
                          ),
                      ],
                    ),
                  ),

                const SizedBox(height: 10),
                _buildLeaveFilterBar(isDark, textTitle, textSub, cardBg, cardBorder),
                if (_leaveScope == 'my_team')
                  _buildMyTeamSummaryCards(isDark, cardBg, cardBorder, textTitle, textSub),

                // 2. CONTENT BODY
                Expanded(
                  child: _isLoading
                      ? const Center(child: CircularProgressIndicator(color: Color(0xFF10B981)))
                      : _displayLeaves.isEmpty
                          ? emptyState
                          : SingleChildScrollView(
                              padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
                              child: _buildDesktopLeaveTable(cardBg, cardBorder, textTitle, textSub, isDark),
                            ),
                ),
              ],
            ),
    );

    return Scaffold(
      backgroundColor: isDark ? null :Colors.white,
      body: isDark
          ? BotanicalBackground(
              cleanDesktop: MediaQuery.sizeOf(context).width >= 900,
              showThemeToggle: false,
              child: mainBody,
            )
          : mainBody,
    );
  }

  String get _activePeriodLabel {
    switch (_leavePeriod) {
      case 'current_month':
        return 'This month';
      case 'last_30_days':
        return 'Last 30 days';
      case 'custom':
        return _leaveCustomRange == null
            ? 'Custom range'
            : '${_dateOnly(_leaveCustomRange!.start)} → ${_dateOnly(_leaveCustomRange!.end)}';
      default:
        return 'All time';
    }
  }

  Future<void> _pickCustomRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      initialDateRange: _leaveCustomRange,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _leaveCustomRange = picked;
      _leavePeriod = 'custom';
    });
    _fetchLeaves();
  }

  void _resetLeavePeriod() {
    setState(() {
      _leavePeriod = 'all';
      _leaveCustomRange = null;
    });
    _fetchLeaves();
  }

  Widget _scopeTabButton({
    required String label,
    required bool selected,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    const activeColor = Color(0xFF059669);
    final inactiveColor = isDark ? Colors.white60 : const Color(0xFF64748B);
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? activeColor : Colors.transparent,
              width: 2.5,
            ),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
            color: selected ? activeColor : inactiveColor,
          ),
        ),
      ),
    );
  }

  Widget _buildMyTeamSummaryCards(
    bool isDark,
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
  ) {
    final teamCount = _currentEmployeeId == null
        ? 0
        : _employees
            .where((e) => int.tryParse(e['reporting_manager_id']?.toString() ?? '') == _currentEmployeeId)
            .length;
    final todayStr = _dateOnly(DateTime.now());
    final teamLeaves = _currentEmployeeId == null
        ? <dynamic>[]
        : _leaves
            .where((l) => int.tryParse(l['reporting_manager_id']?.toString() ?? '') == _currentEmployeeId)
            .toList();
    final onLeaveTodayEmpIds = <int>{};
    int pendingCount = 0;
    for (final l in teamLeaves) {
      final st = (l['status'] ?? '').toString().toUpperCase();
      if (st == 'PENDING') pendingCount++;
      if (st == 'APPROVED') {
        final s = (l['start_date'] ?? '').toString().split('T')[0];
        final e = (l['end_date'] ?? '').toString().split('T')[0];
        if (s.isNotEmpty && e.isNotEmpty && todayStr.compareTo(s) >= 0 && todayStr.compareTo(e) <= 0) {
          final empId = int.tryParse(l['employee_id']?.toString() ?? '');
          if (empId != null) onLeaveTodayEmpIds.add(empId);
        }
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        children: [
          _teamStatCard(
            'Employees Under Me',
            '$teamCount',
            Icons.groups_outlined,
            const Color(0xFF3B6EF5),
            cardBg,
            cardBorder,
            textTitle,
            textSub,
          ),
          _teamStatCard(
            'Team On Leave Today',
            '${onLeaveTodayEmpIds.length}',
            Icons.event_busy_outlined,
            onLeaveTodayEmpIds.isNotEmpty ? const Color(0xFFF0A021) : const Color(0xFF059669),
            cardBg,
            cardBorder,
            textTitle,
            textSub,
          ),
          _teamStatCard(
            'Pending Team Leaves',
            '$pendingCount',
            Icons.pending_actions_outlined,
            pendingCount > 0 ? const Color(0xFFE5483B) : const Color(0xFF059669),
            cardBg,
            cardBorder,
            textTitle,
            textSub,
          ),
        ],
      ),
    );
  }

  Widget _teamStatCard(
    String label,
    String value,
    IconData icon,
    Color accent,
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
  ) {
    return Container(
      width: 220,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cardBorder),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: accent, size: 19),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: textTitle)),
                Text(label, style: TextStyle(fontSize: 11.5, color: textSub)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLeaveFilterBar(
    bool isDark,
    Color textTitle,
    Color textSub,
    Color cardBg,
    Color cardBorder,
  ) {
    final isFiltered = _leavePeriod != 'all';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cardBorder, width: 1),
        ),
        child: Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.filter_list_rounded, size: 16, color: textSub),
                      const SizedBox(width: 6),
                      Text(
                        'Period:',
                        style: TextStyle(color: textSub, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  SizedBox(
                    width: 175,
                    child: AppDropdown<String>(
                      icon: Icons.date_range_rounded,
                      height: 36,
                      minPanelWidth: 195,
                      value: _leavePeriod,
                      showSearch: false,
                      isDark: isDark,
                      items: const [
                        AppDropdownItem(value: 'all', label: 'All time'),
                        AppDropdownItem(value: 'current_month', label: 'This month'),
                        AppDropdownItem(value: 'last_30_days', label: 'Last 30 days'),
                        AppDropdownItem(value: 'custom', label: 'Custom range...'),
                      ],
                      onChanged: (value) async {
                        if (value == null) return;
                        if (value == 'custom') {
                          await _pickCustomRange();
                          return;
                        }
                        setState(() {
                          _leavePeriod = value;
                          _leaveCustomRange = null;
                        });
                        _fetchLeaves();
                      },
                    ),
                  ),
                  if (_leavePeriod == 'custom' && _leaveCustomRange != null)
                    TextButton.icon(
                      onPressed: _pickCustomRange,
                      icon: const Icon(Icons.date_range_rounded, size: 15),
                      label: Text(
                        '${_dateOnly(_leaveCustomRange!.start)} → ${_dateOnly(_leaveCustomRange!.end)}',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  if (isFiltered)
                    IconButton(
                      tooltip: 'Show all leaves',
                      onPressed: _resetLeavePeriod,
                      icon: Icon(Icons.close_rounded, size: 16, color: textSub),
                    ),
                  if (isFiltered)
                    Text(
                      _activePeriodLabel,
                      style: TextStyle(color: textSub, fontSize: 11),
                    ),
                ],
              ),
            ),
            if (MediaQuery.sizeOf(context).width >= 650 && _canApplyLeave) ...[
              const SizedBox(width: 12),
              ElevatedButton.icon(
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('Apply Leave', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF059669),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                ),
                onPressed: _showApplyLeaveDialog,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopLeaveTable(
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
    bool isDark,
  ) {
    final headerBg = isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF1F5F9);
    final dividerColor = isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFCBD5E1);

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
            decoration: BoxDecoration(
              color: headerBg,
              border: Border(bottom: BorderSide(color: dividerColor)),
            ),
            child: Row(
              children: [
                Expanded(flex: 3, child: Text('Employee', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: textSub))),
                Expanded(flex: 2, child: Text('Leave Type', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: textSub))),
                Expanded(flex: 3, child: Text('Dates & Days', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: textSub))),
                Expanded(flex: 2, child: Text('Payroll Impact', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: textSub))),
                Expanded(flex: 2, child: Text('Status', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: textSub))),
                SizedBox(
                  width: 140,
                  child: Text('Actions', textAlign: TextAlign.right, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: textSub)),
                ),
              ],
            ),
          ),
          ..._displayLeaves.asMap().entries.map((entry) {
            final idx = entry.key;
            final leave = entry.value;
            final status = (leave['status'] ?? 'PENDING').toString().toUpperCase();
            final isPending = status == 'PENDING';
            final isOwnLeave = _currentUserId != null && leave['user_id'] == _currentUserId;
            final canDeleteThis = _canApproveLeave || _currentUserRole == 'Super Admin' || isOwnLeave;

            Color statusColor = Colors.orangeAccent;
            if (status == 'APPROVED') statusColor = const Color(0xFF059669);
            if (status == 'REJECTED') statusColor = Colors.redAccent;

            final unpaidDays = leave['unpaid_days'] ?? 0;
            final paidDays = leave['paid_days'] ?? leave['total_days'];
            final deduction = double.tryParse((leave['deduction_amount'] ?? 0).toString()) ?? 0.0;
            final fullName = (leave['full_name'] ?? 'Staff').toString();
            final empCode = (leave['emp_code'] ?? '').toString();
            final reason = (leave['reason'] ?? '').toString().trim();
            final startDate = leave['start_date']?.toString().split('T')[0] ?? '';
            final endDate = leave['end_date']?.toString().split('T')[0] ?? '';
            final teamOnLeave = int.tryParse(leave['team_on_leave_count']?.toString() ?? '0') ?? 0;
            final canApproveThis = _canApproveThisLeave(leave);

            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
              decoration: BoxDecoration(
                border: idx < _displayLeaves.length - 1 ? Border(bottom: BorderSide(color: dividerColor)) : null,
              ),
              child: Row(
                children: [
                  // Employee + Reason
                  Expanded(
                    flex: 3,
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 17,
                          backgroundColor: statusColor.withValues(alpha: 0.12),
                          child: Text(
                            fullName.isNotEmpty ? fullName[0].toUpperCase() : 'E',
                            style: TextStyle(color: statusColor, fontWeight: FontWeight.w700, fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                empCode.isNotEmpty ? '$fullName ($empCode)' : fullName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: textTitle, fontSize: 13.5, fontWeight: FontWeight.w600),
                              ),
                              if (reason.isNotEmpty)
                                Text(
                                  reason,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: textSub, fontSize: 11.5),
                                ),
                              if (teamOnLeave > 0)
                                Text(
                                  '$teamOnLeave team member(s) also on leave',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Color(0xFFD97706), fontSize: 11, fontWeight: FontWeight.w600),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Leave Type
                  Expanded(
                    flex: 2,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${leave['leave_type']}',
                          style: const TextStyle(color: Color(0xFF059669), fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
                  // Dates & Days
                  Expanded(
                    flex: 3,
                    child: Text(
                      '${leave['total_days']} Days ($startDate → $endDate)',
                      style: TextStyle(color: textTitle, fontSize: 12.5),
                    ),
                  ),
                  // Payroll Impact
                  Expanded(
                    flex: 2,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: (unpaidDays == 0
                                  ? const Color(0xFF10B981)
                                  : (paidDays > 0 ? const Color(0xFFF59E0B) : Colors.redAccent))
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          unpaidDays == 0
                              ? 'Paid (₹0 Cut)'
                              : 'LWP (₹${deduction.toStringAsFixed(0)} Cut)',
                          style: TextStyle(
                            color: unpaidDays == 0
                                ? const Color(0xFF059669)
                                : (paidDays > 0 ? const Color(0xFFD97706) : Colors.redAccent),
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Status
                  Expanded(
                    flex: 2,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: statusColor.withValues(alpha: 0.35)),
                        ),
                        child: Text(
                          status,
                          style: TextStyle(color: statusColor, fontSize: 10.5, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ),
                  // Actions
                  SizedBox(
                    width: 140,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (canApproveThis && isPending) ...[
                          IconButton(
                            tooltip: 'Approve',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.check_circle_outline, color: Color(0xFF059669), size: 19),
                            onPressed: () => _updateStatus(leave['leave_id'], 'APPROVED'),
                          ),
                          IconButton(
                            tooltip: 'Reject',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.cancel_outlined, color: Colors.redAccent, size: 19),
                            onPressed: () => _updateStatus(leave['leave_id'], 'REJECTED'),
                          ),
                        ],
                        if (canApproveThis && !isPending)
                          PopupMenuButton<String>(
                            tooltip: 'Change Decision',
                            icon: Icon(Icons.more_vert_rounded, color: textSub, size: 18),
                            color: isDark ? const Color(0xFF1E293B) : Colors.white,
                            onSelected: (newStatus) => _updateStatus(leave['leave_id'], newStatus),
                            itemBuilder: (ctx) => [
                              if (status != 'APPROVED')
                                const PopupMenuItem(
                                  value: 'APPROVED',
                                  child: Row(
                                    children: [
                                      Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 16),
                                      SizedBox(width: 8),
                                      Text('Approve', style: TextStyle(fontSize: 12.5)),
                                    ],
                                  ),
                                ),
                              if (status != 'REJECTED')
                                const PopupMenuItem(
                                  value: 'REJECTED',
                                  child: Row(
                                    children: [
                                      Icon(Icons.cancel_rounded, color: Colors.redAccent, size: 16),
                                      SizedBox(width: 8),
                                      Text('Reject', style: TextStyle(fontSize: 12.5)),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        if (canDeleteThis)
                          IconButton(
                            tooltip: 'Delete Application',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 18),
                            onPressed: () => _confirmDeleteLeave(leave['leave_id']),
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
    );
  }

  Widget _buildLeaveCard(dynamic leave, Color cardBg, Color cardBorder, Color textTitle, Color textSub, bool isDark) {
    final status = (leave['status'] ?? 'PENDING').toString().toUpperCase();
    final isPending = status == 'PENDING';
    final isOwnLeave = _currentUserId != null && leave['user_id'] == _currentUserId;
    final canDeleteThis = _canApproveLeave || _currentUserRole == 'Super Admin' || isOwnLeave;

    Color statusColor;
    if (status == 'APPROVED') {
      statusColor = const Color(0xFF10B981);
    } else if (status == 'REJECTED') {
      statusColor = Colors.redAccent;
    } else {
      statusColor = const Color(0xFFF59E0B);
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: cardBorder, width: 1.2),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.04),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Row: Avatar + Name & Code + Status Badge + Delete icon
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: const Color(0xFF059669).withValues(alpha: 0.15),
                      child: const Icon(Icons.person_outline_rounded, color: Color(0xFF10B981), size: 18),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Text(leave['full_name'] ?? 'Staff', style: TextStyle(color: textTitle, fontSize: 14.5, fontWeight: FontWeight.bold)),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0284C7).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(leave['emp_code'] ?? 'EMP', style: const TextStyle(color: Color(0xFF0284C7), fontSize: 10.5, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: statusColor.withValues(alpha: 0.4)),
                      ),
                      child: Text(
                        status,
                        style: TextStyle(color: statusColor, fontSize: 10.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                    if (_canApproveLeave && !isPending) ...[
                      const SizedBox(width: 4),
                      PopupMenuButton<String>(
                        tooltip: 'Change Decision',
                        icon: Icon(Icons.more_vert_rounded, color: textSub, size: 18),
                        color: isDark ? const Color(0xFF1E293B) : Colors.white,
                        onSelected: (newStatus) => _updateStatus(leave['leave_id'], newStatus),
                        itemBuilder: (ctx) => [
                          if (status != 'APPROVED')
                            const PopupMenuItem(
                              value: 'APPROVED',
                              child: Row(
                                children: [
                                  Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 16),
                                  SizedBox(width: 8),
                                  Text('Approve', style: TextStyle(fontSize: 12.5)),
                                ],
                              ),
                            ),
                          if (status != 'REJECTED')
                            const PopupMenuItem(
                              value: 'REJECTED',
                              child: Row(
                                children: [
                                  Icon(Icons.cancel_rounded, color: Colors.redAccent, size: 16),
                                  SizedBox(width: 8),
                                  Text('Reject', style: TextStyle(fontSize: 12.5)),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ],
                    if (canDeleteThis) ...[
                      IconButton(
                        icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 18),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                        tooltip: 'Delete Application',
                        onPressed: () => _confirmDeleteLeave(leave['leave_id']),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),

                // Middle Info: Leave Type & Dates
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        '${leave['leave_type']}',
                        style: const TextStyle(color: Color(0xFF059669), fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      '${leave['total_days']} Days (${leave['start_date']?.toString().split('T')[0]} → ${leave['end_date']?.toString().split('T')[0]})',
                      style: TextStyle(color: textSub, fontSize: 11.5),
                    ),
                    // Connected Paid vs Unpaid status badge
                    Builder(
                      builder: (context) {
                        final unpaidDays = leave['unpaid_days'] ?? 0;
                        final paidDays = leave['paid_days'] ?? leave['total_days'];
                        final deduction = double.tryParse((leave['deduction_amount'] ?? 0).toString()) ?? 0.0;

                        if (unpaidDays == 0) {
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.3)),
                            ),
                            child: const Text('🟢 Paid Leave (₹0 Cut)', style: TextStyle(color: Color(0xFF059669), fontSize: 10.5, fontWeight: FontWeight.bold)),
                          );
                        } else if (paidDays > 0) {
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF59E0B).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.35)),
                            ),
                            child: Text('🟡 $paidDays Paid + $unpaidDays Unpaid (₹${deduction.toStringAsFixed(0)} Cut)', style: const TextStyle(color: Color(0xFFD97706), fontSize: 10.5, fontWeight: FontWeight.bold)),
                          );
                        } else {
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.redAccent.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(color: Colors.redAccent.withValues(alpha: 0.35)),
                            ),
                            child: Text('🔴 Unpaid LWP (₹${deduction.toStringAsFixed(0)} Cut)', style: const TextStyle(color: Colors.redAccent, fontSize: 10.5, fontWeight: FontWeight.bold)),
                          );
                        }
                      },
                    ),
                  ],
                ),
                if (leave['reason'] != null && leave['reason'].toString().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Reason: "${leave['reason']}"',
                    style: TextStyle(color: textSub, fontSize: 11.5, fontStyle: FontStyle.italic),
                  ),
                ],

                // Action Buttons for PENDING leaves (Mobile Responsive Row)
                if (_canApproveThisLeave(leave) && isPending) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF059669),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            elevation: 0,
                          ),
                          icon: const Icon(Icons.check_rounded, size: 15),
                          label: const Text('Approve', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                          onPressed: () => _updateStatus(leave['leave_id'], 'APPROVED'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.redAccent,
                            side: const BorderSide(color: Colors.redAccent),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          icon: const Icon(Icons.close_rounded, size: 15),
                          label: const Text('Reject', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                          onPressed: () => _updateStatus(leave['leave_id'], 'REJECTED'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
