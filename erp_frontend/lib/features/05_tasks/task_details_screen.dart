import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../core/theme/theme_controller.dart';
import '../../core/network/api_client.dart';
import '../../core/widgets/botanical_background.dart';
import '../../core/network/session_manager.dart';
import 'task_form_screen.dart';
import 'package:file_picker/file_picker.dart';
import '../../core/utils/web_open_helper.dart';
import '../../core/utils/task_status_flow.dart';

class TaskDetailsScreen extends StatefulWidget {
  final dynamic taskId;
  final dynamic initialTask;
  final dynamic projectId;
  final List<dynamic>? employees;
  final VoidCallback? onTaskUpdated;
  final bool? canEdit;
  final bool? canDelete;

  const TaskDetailsScreen({
    super.key,
    required this.taskId,
    this.initialTask,
    this.projectId,
    this.employees,
    this.onTaskUpdated,
    this.canEdit,
    this.canDelete,
  });

  @override
  State<TaskDetailsScreen> createState() => _TaskDetailsScreenState();
}

class _TaskDetailsScreenState extends State<TaskDetailsScreen> {
  static String get _apiHost => ApiClient.apiHost;

  Map<String, dynamic>? _task;
  List<dynamic> _employees = [];
  List<dynamic> _projects = [];
  bool _isLoading = true;
  bool _hasChanges = false;
  bool _canEditTask = false;
  bool _canDeleteTask = false;
  bool _canLogTimesheet = false;

  // Edit Form Controllers
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _newSubtaskCtrl = TextEditingController();
  String _selectedPriority = 'MEDIUM';
  String _selectedStatus = 'TODO';
  int? _selectedAssigneeId;
  DateTime? _selectedDueDate;
  int? _currentEmployeeId;
  bool _isSuperAdmin = false;

  // Log Hours Form Controllers (Inline - NO POPUP)
  final _logHoursCtrl = TextEditingController();
  final _logDescCtrl = TextEditingController();
  int? _logWorkerId;
  bool _isLoggingHours = false;
  bool _isUploadingFile = false;

  bool get _isAssignee {
    if (_currentEmployeeId == null || _task == null) return false;
    final assignedTo = _task!['assigned_to'];
    if (assignedTo != null && assignedTo.toString() == _currentEmployeeId.toString()) {
      return true;
    }
    final assignees = _task!['assignees'];
    if (assignees is List) {
      for (final a in assignees) {
        if (a is Map && a['employee_id']?.toString() == _currentEmployeeId.toString()) {
          return true;
        } else if (a.toString() == _currentEmployeeId.toString()) {
          return true;
        }
      }
    }
    return false;
  }

  bool get _canManageTask => _isAssignee || _isSuperAdmin;

  List<dynamic> get _reviewers {
    final value = _task?['reviewers'];
    return value is List ? value : const <dynamic>[];
  }

  bool get _hasReviewers => _reviewers.isNotEmpty;

  bool get _canDirectDone => _isSuperAdmin || (_task != null && canAssigneeMarkDone(_task));

  bool get _isReviewer {
    if (_currentEmployeeId == null) return false;
    for (final r in _reviewers) {
      final id = r is Map ? r['employee_id'] : r;
      if (id?.toString() == _currentEmployeeId.toString()) return true;
    }
    return false;
  }

  bool get _isAssignedBy =>
      _currentEmployeeId != null &&
      _task?['assigned_by']?.toString() == _currentEmployeeId.toString();

  bool get _isProjectLeadOrManager {
    if (_currentEmployeeId == null || _task?['project_id'] == null) return false;
    final idStr = _currentEmployeeId.toString();
    return _task?['project_leader_id']?.toString() == idStr ||
        _task?['head_user_id']?.toString() == idStr;
  }

  bool get _isInReview => (_task?['status'] ?? _selectedStatus).toString().toUpperCase() == 'REVIEW';

  bool get _canApproveTask =>
      _isInReview && (_isReviewer || _isAssignedBy || _isProjectLeadOrManager || _isSuperAdmin);

  @override
  void initState() {
    super.initState();
    _canEditTask = widget.canEdit ?? false;
    _canDeleteTask = widget.canDelete ?? false;
    _loadPermissions();
    if (widget.initialTask != null && widget.initialTask is Map) {
      _task = Map<String, dynamic>.from(widget.initialTask as Map);
      _initFormValues();
    }
    if (widget.employees != null && widget.employees!.isNotEmpty) {
      _employees = List<dynamic>.from(widget.employees!);
      final empId = _task?['assigned_to'] != null ? int.tryParse(_task!['assigned_to'].toString()) : null;
      _logWorkerId = empId ?? (_employees.isNotEmpty ? int.tryParse(_employees.first['employee_id'].toString()) : null);
    }
    _fetchTaskDetails();
    _fetchProjects();
    if (_employees.isEmpty) {
      _fetchEmployees();
    }
  }

  Future<void> _loadPermissions() async {
    final session = await SessionManager.getUserSession();
    final role = session['role'] as String? ?? '';
    final isSuper = role == 'Super Admin' || role == 'admin';
    final canEdit = isSuper || await SessionManager.hasPermission('tasks_edit');
    final canDelete = isSuper || await SessionManager.hasPermission('tasks_delete');
    final canTimesheet = isSuper || await SessionManager.hasPermission('tasks_log_timesheet');

    int? empId = session['employeeId'] as int?;
    final userId = session['userId'] as int?;
    if (empId == null && userId != null) {
      try {
        final res = await ApiClient.get(Uri.parse('$_apiHost/api/hr/employees'));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          if (data['success'] == true && data['data'] is List) {
            final empList = data['data'] as List;
            final userEmail = (session['email'] as String? ?? '').toLowerCase();
            final match = empList.firstWhere(
              (e) => (e['user_id'] == userId) || (userEmail.isNotEmpty && (e['email']?.toString().toLowerCase() == userEmail)),
              orElse: () => null,
            );
            if (match != null && match['employee_id'] != null) {
              empId = int.tryParse(match['employee_id'].toString());
            }
          }
        }
      } catch (_) {}
    }

    if (mounted) {
      setState(() {
        _isSuperAdmin = isSuper;
        _currentEmployeeId = empId;
        _canEditTask = canEdit;
        _canDeleteTask = canDelete;
        _canLogTimesheet = canTimesheet;
      });
    }
  }

  Future<void> _fetchProjects() async {
    try {
      final res = await ApiClient.get(Uri.parse('$_apiHost/api/projects'));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (mounted && data['success'] == true && data['data'] != null) {
          setState(() {
            _projects = (data['data'] is List) ? List<dynamic>.from(data['data']) : [];
          });
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _newSubtaskCtrl.dispose();
    _logHoursCtrl.dispose();
    _logDescCtrl.dispose();
    super.dispose();
  }

  void _initFormValues() {
    if (_task == null) return;
    _titleCtrl.text = _task!['title']?.toString() ?? '';
    _descCtrl.text = _task!['description']?.toString() ?? '';
    _selectedPriority = (_task!['priority'] ?? 'MEDIUM').toString().toUpperCase();
    _selectedStatus = (_task!['status'] ?? 'TODO').toString().toUpperCase();
    if (_task!['assigned_to'] != null) {
      _selectedAssigneeId = int.tryParse(_task!['assigned_to'].toString());
    }
    if (_task!['due_date'] != null) {
      _selectedDueDate = DateTime.tryParse(_task!['due_date'].toString().split('T')[0]);
    }
    _logWorkerId = _selectedAssigneeId ?? (_employees.isNotEmpty ? int.tryParse(_employees.first['employee_id'].toString()) : null);
  }

  Future<void> _fetchTaskDetails() async {
    try {
      final res = await ApiClient.get(Uri.parse('$_apiHost/api/tasks/${widget.taskId}'));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['data'] != null && data['data'] is Map) {
          if (mounted) {
            setState(() {
              _task = Map<String, dynamic>.from(data['data'] as Map);
              _initFormValues();
              _isLoading = false;
            });
          }
          return;
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _fetchEmployees() async {
    try {
      final res = await ApiClient.get(Uri.parse('$_apiHost/api/hr/employees'));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (mounted) {
          setState(() {
            _employees = (data['data'] is List) ? List<dynamic>.from(data['data']) : [];
            if (_logWorkerId == null && _employees.isNotEmpty) {
              _logWorkerId = int.tryParse(_employees.first['employee_id'].toString());
            }
          });
        }
      }
    } catch (_) {}
  }

  // 1. UPDATE TASK STATUS LIVE (Only assigned employee or admin is allowed!)
  Future<void> _updateStatus(String newStatus) async {
    if (!_canManageTask) {
      _showSnackbar('Access Denied: Only the assigned employee or admin can change task status!', isSuccess: false);
      return;
    }

    if (newStatus.toUpperCase() == 'DONE' && !_canDirectDone) {
      _showSnackbar('Review approval required: send this task for review so the assigner, reviewer, or admin can approve it.', isSuccess: false);
      return;
    }

    final prevStatus = _selectedStatus;
    setState(() {
      _selectedStatus = newStatus;
      if (_task != null) _task!['status'] = newStatus;
      _hasChanges = true;
    });

    try {
      final res = await ApiClient.put(
        Uri.parse('$_apiHost/api/tasks/${widget.taskId}/status'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'status': newStatus}),
      );
      if (res.statusCode == 200) {
        widget.onTaskUpdated?.call();
        _showSnackbar('Task status changed to $newStatus', isSuccess: true);
      } else if (res.statusCode == 403) {
        final err = jsonDecode(res.body);
        setState(() {
          _selectedStatus = prevStatus;
          if (_task != null) _task!['status'] = prevStatus;
        });
        _showSnackbar(err['message'] ?? 'Access Denied: Only assigned employee or admin can change status!', isSuccess: false);
      } else {
        setState(() {
          _selectedStatus = prevStatus;
          if (_task != null) _task!['status'] = prevStatus;
        });
        _showSnackbar('Error updating status (${res.statusCode})', isSuccess: false);
      }
    } catch (e) {
      setState(() {
        _selectedStatus = prevStatus;
        if (_task != null) _task!['status'] = prevStatus;
      });
      _showSnackbar('Error updating status: $e', isSuccess: false);
    }
  }

  // 1B. UPDATE TASK PRIORITY LIVE (Only assigned employee or admin is allowed!)
  Future<void> _updatePriority(String newPriority) async {
    if (!_canManageTask) {
      _showSnackbar('Access Denied: Only the assigned employee or admin can change task priority!', isSuccess: false);
      return;
    }

    final prevPriority = _selectedPriority;
    setState(() {
      _selectedPriority = newPriority;
      if (_task != null) _task!['priority'] = newPriority;
      _hasChanges = true;
    });

    try {
      final res = await ApiClient.put(
        Uri.parse('$_apiHost/api/tasks/${widget.taskId}/priority'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'priority': newPriority}),
      );
      if (res.statusCode == 200) {
        widget.onTaskUpdated?.call();
        _showSnackbar('Task priority changed to $newPriority', isSuccess: true);
      } else {
        setState(() {
          _selectedPriority = prevPriority;
          if (_task != null) _task!['priority'] = prevPriority;
        });
        String msg = 'Error updating priority (${res.statusCode})';
        try {
          final err = jsonDecode(res.body);
          if (err is Map && err['message'] != null) msg = err['message'].toString();
        } catch (_) {}
        _showSnackbar(msg, isSuccess: false);
      }
    } catch (e) {
      setState(() {
        _selectedPriority = prevPriority;
        if (_task != null) _task!['priority'] = prevPriority;
      });
      _showSnackbar('Error updating priority: $e', isSuccess: false);
    }
  }

  // 1C. UPDATE TASK ASSIGNEES OR REVIEWERS LIVE
  Future<void> _updatePeopleAssignment({List<int>? newAssigneeIds, List<int>? newReviewerIds}) async {
    if (!_canManageTask) {
      _showSnackbar('Access Denied: Only the assigned employee or admin can update people on this task!', isSuccess: false);
      return;
    }

    final currentAssignees = <int>[];
    if (_task?['assignees'] is List) {
      for (final a in (_task!['assignees'] as List)) {
        final id = a is Map ? int.tryParse('${a['employee_id']}') : int.tryParse('$a');
        if (id != null && !currentAssignees.contains(id)) currentAssignees.add(id);
      }
    }
    if (currentAssignees.isEmpty && _task?['assigned_to'] != null) {
      final id = int.tryParse('${_task!['assigned_to']}');
      if (id != null) currentAssignees.add(id);
    }

    final currentReviewers = <int>[];
    for (final r in _reviewers) {
      final id = r is Map ? int.tryParse('${r['employee_id']}') : int.tryParse('$r');
      if (id != null && !currentReviewers.contains(id)) currentReviewers.add(id);
    }

    final assigneesToSend = newAssigneeIds ?? currentAssignees;
    if (assigneesToSend.isEmpty) {
      _showSnackbar('At least 1 assignee is required.', isSuccess: false);
      return;
    }
    final reviewersToSend = newReviewerIds ?? currentReviewers;

    final body = {
      'title': (_task?['title'] ?? '').toString(),
      'description': (_task?['description'] ?? '').toString(),
      'project_id': _task?['project_id'],
      'priority': (_task?['priority'] ?? _selectedPriority).toString(),
      'status': (_task?['status'] ?? _selectedStatus).toString(),
      'due_date': _task?['due_date'] != null ? _task!['due_date'].toString().split('T')[0] : null,
      'estimated_hours': _task?['estimated_hours'] ?? 0,
      'assigned_to': assigneesToSend.first,
      'assignees': assigneesToSend,
      'reviewers': reviewersToSend,
    };

    try {
      final res = await ApiClient.put(
        Uri.parse('$_apiHost/api/tasks/${widget.taskId}'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );
      if (res.statusCode == 200) {
        _hasChanges = true;
        await _fetchTaskDetails();
        widget.onTaskUpdated?.call();
        if (newAssigneeIds != null) {
          _showSnackbar('Task reassigned successfully', isSuccess: true);
        } else {
          _showSnackbar('Reviewers updated', isSuccess: true);
        }
      } else {
        String msg = 'Failed to update (${res.statusCode})';
        try {
          final err = jsonDecode(res.body);
          if (err is Map && err['message'] != null) msg = err['message'].toString();
        } catch (_) {}
        _showSnackbar(msg, isSuccess: false);
      }
    } catch (e) {
      _showSnackbar('Error updating task: $e', isSuccess: false);
    }
  }

  void _showMobileEditTaskSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);
    final inputBg = isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC);

    final titleCtrl = TextEditingController(text: (_task?['title'] ?? '').toString());
    final descCtrl = TextEditingController(text: (_task?['description'] ?? '').toString());
    DateTime? selectedDue = _task?['due_date'] != null
        ? DateTime.tryParse(_task!['due_date'].toString().split('T')[0])
        : null;
    bool isSaving = false;

    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final dueStr = selectedDue != null
              ? '${selectedDue!.year.toString().padLeft(4, '0')}-${selectedDue!.month.toString().padLeft(2, '0')}-${selectedDue!.day.toString().padLeft(2, '0')}'
              : '';

          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Container(
              decoration: BoxDecoration(
                color: sheetBg,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                border: Border(top: BorderSide(color: cardBorder)),
              ),
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Edit Task #${widget.taskId}', style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.bold)),
                          IconButton(
                            icon: Icon(Icons.close_rounded, color: textSub),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text('Task Title', style: TextStyle(color: textSub, fontSize: 11, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 5),
                      TextField(
                        controller: titleCtrl,
                        style: TextStyle(color: textTitle, fontSize: 13),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: inputBg,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: cardBorder)),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: cardBorder)),
                          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF009A66))),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text('Due Date', style: TextStyle(color: textSub, fontSize: 11, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 5),
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () async {
                          final picked = await showDatePicker(
                            context: ctx,
                            initialDate: selectedDue ?? DateTime.now(),
                            firstDate: DateTime(2020),
                            lastDate: DateTime(2035),
                          );
                          if (picked != null) {
                            setSheetState(() => selectedDue = picked);
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: inputBg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: cardBorder),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.calendar_today_rounded, size: 15, color: selectedDue != null ? const Color(0xFFF59E0B) : textSub),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  dueStr.isNotEmpty ? dueStr : 'Select due date (optional)',
                                  style: TextStyle(
                                    color: dueStr.isNotEmpty ? textTitle : textSub,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              if (selectedDue != null)
                                GestureDetector(
                                  onTap: () => setSheetState(() => selectedDue = null),
                                  child: Icon(Icons.close_rounded, size: 16, color: textSub),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text('Description & Work Brief', style: TextStyle(color: textSub, fontSize: 11, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 5),
                      TextField(
                        controller: descCtrl,
                        maxLines: 3,
                        style: TextStyle(color: textTitle, fontSize: 13),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: inputBg,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: cardBorder)),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: cardBorder)),
                          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF009A66))),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: textSub,
                                side: BorderSide(color: cardBorder),
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                              onPressed: isSaving ? null : () => Navigator.pop(ctx),
                              child: const Text('Cancel', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF009A66),
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                              onPressed: isSaving
                                  ? null
                                  : () async {
                                      final newTitle = titleCtrl.text.trim();
                                      if (newTitle.isEmpty) {
                                        _showSnackbar('Task title cannot be empty.', isSuccess: false);
                                        return;
                                      }
                                      setSheetState(() => isSaving = true);
                                      final currentAssignees = <int>[];
                                      if (_task?['assignees'] is List) {
                                        for (final a in (_task!['assignees'] as List)) {
                                          final id = a is Map ? int.tryParse('${a['employee_id']}') : int.tryParse('$a');
                                          if (id != null && !currentAssignees.contains(id)) currentAssignees.add(id);
                                        }
                                      }
                                      if (currentAssignees.isEmpty && _task?['assigned_to'] != null) {
                                        final id = int.tryParse('${_task!['assigned_to']}');
                                        if (id != null) currentAssignees.add(id);
                                      }
                                      final currentReviewers = <int>[];
                                      for (final r in _reviewers) {
                                        final id = r is Map ? int.tryParse('${r['employee_id']}') : int.tryParse('$r');
                                        if (id != null && !currentReviewers.contains(id)) currentReviewers.add(id);
                                      }

                                      try {
                                        final res = await ApiClient.put(
                                          Uri.parse('$_apiHost/api/tasks/${widget.taskId}'),
                                          headers: {'Content-Type': 'application/json'},
                                          body: jsonEncode({
                                            'title': newTitle,
                                            'description': descCtrl.text.trim(),
                                            'project_id': _task?['project_id'],
                                            'priority': (_task?['priority'] ?? _selectedPriority).toString(),
                                            'status': (_task?['status'] ?? _selectedStatus).toString(),
                                            'due_date': dueStr.isNotEmpty ? dueStr : null,
                                            'estimated_hours': _task?['estimated_hours'] ?? 0,
                                            'assigned_to': currentAssignees.isNotEmpty ? currentAssignees.first : null,
                                            'assignees': currentAssignees,
                                            'reviewers': currentReviewers,
                                          }),
                                        );
                                        if (res.statusCode == 200) {
                                          _hasChanges = true;
                                          if (ctx.mounted) Navigator.pop(ctx);
                                          await _fetchTaskDetails();
                                          widget.onTaskUpdated?.call();
                                          _showSnackbar('Task details updated', isSuccess: true);
                                        } else {
                                          setSheetState(() => isSaving = false);
                                          String msg = 'Failed to update (${res.statusCode})';
                                          try {
                                            final err = jsonDecode(res.body);
                                            if (err is Map && err['message'] != null) msg = err['message'].toString();
                                          } catch (_) {}
                                          _showSnackbar(msg, isSuccess: false);
                                        }
                                      } catch (e) {
                                        setSheetState(() => isSaving = false);
                                        _showSnackbar('Error updating task: $e', isSuccess: false);
                                      }
                                    },
                              child: isSaving
                                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  : const Text('Save Changes', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _showReassignSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);
    final currentAssigneeId = int.tryParse('${_task?['assigned_to'] ?? ''}');

    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: sheetBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(top: BorderSide(color: cardBorder)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Reassign Task', style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 2),
                      Text('Choose a staff member for this task', style: TextStyle(color: textSub, fontSize: 12)),
                    ],
                  ),
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: textSub),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.45),
                child: _employees.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Center(child: Text('No staff members found', style: TextStyle(color: textSub, fontSize: 13))),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: _employees.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, idx) {
                          final emp = _employees[idx];
                          final empId = int.tryParse('${emp['employee_id']}');
                          final name = (emp['full_name'] ?? 'Unknown').toString();
                          final code = (emp['emp_code'] ?? empId ?? '').toString();
                          final desig = (emp['designation'] ?? emp['department'] ?? 'Staff').toString();
                          final isCurrent = empId != null && empId == currentAssigneeId;

                          return InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: empId == null
                                ? null
                                : () {
                                    Navigator.pop(ctx);
                                    _updatePeopleAssignment(newAssigneeIds: [empId]);
                                  },
                            child: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: isCurrent
                                    ? const Color(0xFF009A66).withValues(alpha: isDark ? 0.18 : 0.08)
                                    : (isDark ? const Color(0xFF1E293B).withValues(alpha: 0.7) : const Color(0xFFF8FAFC)),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: isCurrent ? const Color(0xFF009A66) : cardBorder),
                              ),
                              child: Row(
                                children: [
                                  CircleAvatar(
                                    radius: 16,
                                    backgroundColor: const Color(0xFF009A66).withValues(alpha: 0.15),
                                    child: Text(
                                      name.isNotEmpty ? name[0].toUpperCase() : '?',
                                      style: const TextStyle(color: Color(0xFF009A66), fontSize: 12, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(name, style: TextStyle(color: textTitle, fontSize: 12.5, fontWeight: FontWeight.bold)),
                                        Text('ID: $code · $desig', style: TextStyle(color: textSub, fontSize: 10.5)),
                                      ],
                                    ),
                                  ),
                                  if (isCurrent)
                                    const Text('Assigned', style: TextStyle(color: Color(0xFF009A66), fontSize: 11, fontWeight: FontWeight.bold)),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showReviewersSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);
    final selectedIds = <int>{};
    for (final r in _reviewers) {
      final id = r is Map ? int.tryParse('${r['employee_id']}') : int.tryParse('$r');
      if (id != null) selectedIds.add(id);
    }

    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border(top: BorderSide(color: cardBorder)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Select Reviewers', style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 2),
                        Text('Tap to add or remove approvers', style: TextStyle(color: textSub, fontSize: 12)),
                      ],
                    ),
                    IconButton(
                      icon: Icon(Icons.close_rounded, color: textSub),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.42),
                  child: _employees.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: Center(child: Text('No staff members found', style: TextStyle(color: textSub, fontSize: 13))),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          itemCount: _employees.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final emp = _employees[idx];
                            final empId = int.tryParse('${emp['employee_id']}');
                            final name = (emp['full_name'] ?? 'Unknown').toString();
                            final isSelected = empId != null && selectedIds.contains(empId);

                            return InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: empId == null
                                  ? null
                                  : () {
                                      setSheetState(() {
                                        if (isSelected) {
                                          selectedIds.remove(empId);
                                        } else {
                                          selectedIds.add(empId);
                                        }
                                      });
                                    },
                              child: Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? const Color(0xFF8B5CF6).withValues(alpha: isDark ? 0.18 : 0.08)
                                      : (isDark ? const Color(0xFF1E293B).withValues(alpha: 0.7) : const Color(0xFFF8FAFC)),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: isSelected ? const Color(0xFF8B5CF6) : cardBorder),
                                ),
                                child: Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 16,
                                      backgroundColor: const Color(0xFF8B5CF6).withValues(alpha: 0.15),
                                      child: Text(
                                        name.isNotEmpty ? name[0].toUpperCase() : '?',
                                        style: const TextStyle(color: Color(0xFF8B5CF6), fontSize: 12, fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(name, style: TextStyle(color: textTitle, fontSize: 12.5, fontWeight: FontWeight.bold)),
                                    ),
                                    Container(
                                      width: 20,
                                      height: 20,
                                      decoration: BoxDecoration(
                                        color: isSelected ? const Color(0xFF7C3AED) : Colors.transparent,
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: isSelected ? const Color(0xFF7C3AED) : (isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1)),
                                        ),
                                      ),
                                      child: isSelected
                                          ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
                                          : null,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF7C3AED),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () {
                      Navigator.pop(ctx);
                      _updatePeopleAssignment(newReviewerIds: selectedIds.toList());
                    },
                    child: const Text('Done', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // 2B. APPROVE REVIEW (Only a chosen reviewer or admin)
  Future<void> _approveTask() async {
    if (!_canApproveTask) {
      _showSnackbar('Only a chosen reviewer or admin can approve this task.', isSuccess: false);
      return;
    }
    try {
      final res = await ApiClient.post(
        Uri.parse('$_apiHost/api/tasks/${widget.taskId}/approve'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({}),
      );
      final data = jsonDecode(res.body);
      if (res.statusCode == 200) {
        widget.onTaskUpdated?.call();
        await _fetchTaskDetails();
        _showSnackbar('Task approved — marked as Completed!', isSuccess: true);
      } else {
        _showSnackbar(data['message'] ?? 'Could not approve task.', isSuccess: false);
      }
    } catch (e) {
      _showSnackbar('Error approving task: $e', isSuccess: false);
    }
  }

  Future<void> _uploadAttachment() async {
    final result = await FilePicker.platform.pickFiles(withData: true);
    if (result == null || result.files.isEmpty) return;
    final file = result.files.first;
    if (file.bytes == null) return;

    setState(() => _isUploadingFile = true);
    try {
      final uri = Uri.parse('$_apiHost/api/tasks/${widget.taskId}/attachments');
      final req = http.MultipartRequest('POST', uri);
      req.headers.addAll(await ApiClient.getMultipartHeaders());
      req.files.add(http.MultipartFile.fromBytes('file', file.bytes!, filename: file.name));

      final res = await req.send();
      if (res.statusCode == 201) {
        _showSnackbar('File "${file.name}" uploaded!', isSuccess: true);
        await _fetchTaskDetails();
      } else {
        _showSnackbar('Upload failed (${res.statusCode})', isSuccess: false);
      }
    } catch (e) {
      _showSnackbar('Upload error: $e', isSuccess: false);
    }
    if (mounted) setState(() => _isUploadingFile = false);
  }

  Future<void> _downloadAttachment(Map<String, dynamic> att) async {
    final url = '$_apiHost/api/tasks/${widget.taskId}/attachments/${att['attachment_id']}/download';
    final name = (att['file_name'] ?? 'file').toString();
    final mime = (att['mime_type'] ?? '').toString();

    if (mime.startsWith('image/')) {
      try {
        final res = await ApiClient.get(Uri.parse(url));
        if (res.statusCode == 200 && mounted) {
          showDialog(
            context: context,
            builder: (_) => AlertDialog(
              title: Text(name, style: const TextStyle(fontSize: 14)),
              content: Image.memory(res.bodyBytes, fit: BoxFit.contain),
              actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
            ),
          );
          return;
        }
      } catch (_) {}
    }
    if (kIsWeb) {
      openUrlInNewTab(url);
    }
  }

  Future<void> _deleteAttachment(dynamic attachmentId) async {
    try {
      final res = await ApiClient.delete(
        Uri.parse('$_apiHost/api/tasks/${widget.taskId}/attachments/$attachmentId'),
      );
      if (res.statusCode == 200) {
        _showSnackbar('File removed.', isSuccess: true);
        await _fetchTaskDetails();
      }
    } catch (_) {}
  }

  // 2C. RETURN FOR REVISION
  Future<void> _returnForRevision() async {
    if (!_canApproveTask) {
      _showSnackbar('Only a chosen reviewer or admin can return this task.', isSuccess: false);
      return;
    }
    try {
      final res = await ApiClient.post(
        Uri.parse('$_apiHost/api/tasks/${widget.taskId}/reject-review'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({}),
      );
      final data = jsonDecode(res.body);
      if (res.statusCode == 200) {
        widget.onTaskUpdated?.call();
        await _fetchTaskDetails();
        _showSnackbar('Task returned for revision.', isSuccess: true);
      } else {
        _showSnackbar(data['message'] ?? 'Could not return task.', isSuccess: false);
      }
    } catch (e) {
      _showSnackbar('Error returning task: $e', isSuccess: false);
    }
  }

  // 3. TOGGLE SUBTASK (Checklist item - Only assigned employee or admin allowed)
  Future<void> _toggleSubtask(dynamic subtaskId, bool isCompleted) async {
    if (!_canManageTask) {
      _showSnackbar('Access Denied: Only the assigned employee or admin can complete checklist items!', isSuccess: false);
      return;
    }

    setState(() {
      final rawSubtasks = _task?['subtasks'];
      if (rawSubtasks is List) {
        for (final st in rawSubtasks) {
          if (st['subtask_id'] == subtaskId) {
            st['is_completed'] = isCompleted ? 1 : 0;
            break;
          }
        }
      }
      _hasChanges = true;
    });

    try {
      final res = await ApiClient.put(
        Uri.parse('$_apiHost/api/projects/subtasks/$subtaskId'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'is_completed': isCompleted}),
      );
      if (res.statusCode == 200) {
        widget.onTaskUpdated?.call();
      } else if (res.statusCode == 403) {
        final err = jsonDecode(res.body);
        _fetchTaskDetails();
        _showSnackbar(err['message'] ?? 'Access Denied: Only assigned employee or admin can update checklist items!', isSuccess: false);
      }
    } catch (_) {}
  }

  // 4. ADD NEW SUBTASK (Inline input - NO POPUP)
  Future<void> _addNewSubtask() async {
    if (!_canManageTask) {
      _showSnackbar('Access Denied: Only assigned employee or admin can add checklist items!', isSuccess: false);
      return;
    }

    final title = _newSubtaskCtrl.text.trim();
    if (title.isEmpty) return;

    _newSubtaskCtrl.clear();
    try {
      final res = await ApiClient.post(
        Uri.parse('$_apiHost/api/projects/tasks/${widget.taskId}/subtasks'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'title': title}),
      );

      if (res.statusCode == 201) {
        _hasChanges = true;
        _fetchTaskDetails();
        widget.onTaskUpdated?.call();
      }
    } catch (_) {}
  }

  // 5. DELETE SUBTASK
  Future<void> _deleteSubtask(dynamic subtaskId) async {
    if (!_canManageTask) {
      _showSnackbar('Access Denied: Only assigned employee or admin can remove checklist items!', isSuccess: false);
      return;
    }

    setState(() {
      if (_task?['subtasks'] != null && _task!['subtasks'] is List) {
        (_task!['subtasks'] as List<dynamic>).removeWhere((s) => s['subtask_id'] == subtaskId);
      }
      _hasChanges = true;
    });

    try {
      await ApiClient.delete(Uri.parse('$_apiHost/api/projects/subtasks/$subtaskId'));
      widget.onTaskUpdated?.call();
    } catch (_) {}
  }

  // 6. LOG WORK HOURS (Inline input - STRICTLY only assigned employee or admin allowed)
  Future<void> _logWorkHours() async {
    if (!_canManageTask) {
      _showSnackbar('Access Denied: Only the assigned employee or admin can log time on this task!', isSuccess: false);
      return;
    }

    final hours = double.tryParse(_logHoursCtrl.text.trim());
    if (hours == null || hours <= 0) {
      _showSnackbar('Please enter valid hours spent', isSuccess: false);
      return;
    }
    if (_logWorkerId == null) {
      _showSnackbar('Please select worker', isSuccess: false);
      return;
    }

    setState(() => _isLoggingHours = true);
    try {
      final projectId = _task?['project_id'] ?? widget.projectId ?? 1;
      final res = await ApiClient.post(
        Uri.parse('$_apiHost/api/projects/$projectId/timesheets'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'task_id': widget.taskId,
          'employee_id': _logWorkerId,
          'hours_spent': hours,
          'description': _logDescCtrl.text.trim(),
          'log_date': DateTime.now().toIso8601String().split('T')[0],
        }),
      );

      if (res.statusCode == 201) {
        _logHoursCtrl.clear();
        _logDescCtrl.clear();
        _hasChanges = true;
        _fetchTaskDetails();
        widget.onTaskUpdated?.call();
        _showSnackbar('Logged $hours hours successfully!', isSuccess: true);
      } else if (res.statusCode == 403) {
        final err = jsonDecode(res.body);
        _showSnackbar(err['message'] ?? 'Access Denied: Only assigned employee or admin can log time!', isSuccess: false);
      } else {
        _showSnackbar('Failed to log hours (${res.statusCode})', isSuccess: false);
      }
    } catch (e) {
      _showSnackbar('Error logging hours: $e', isSuccess: false);
    } finally {
      if (mounted) setState(() => _isLoggingHours = false);
    }
  }

  // 7. DELETE WHOLE TASK
  Future<void> _deleteTask() async {
    final isMobile = MediaQuery.of(context).size.width < 700;
    final confirm = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) {
        final isDark = ThemeController.isDarkMode.value;
        if (isMobile) {
          final cardBg = isDark ? const Color(0xFF0F172A) : Colors.white;
          final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
          final textSub = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
          final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);
          return Dialog(
            backgroundColor: cardBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: cardBorder),
            ),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF43F5E).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.delete_outline_rounded, color: Color(0xFFF43F5E), size: 22),
                  ),
                  const SizedBox(height: 12),
                  Text('Delete Task #${widget.taskId}?', style: TextStyle(color: textTitle, fontSize: 15, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  Text(
                    'Are you sure you want to permanently delete this task, its checklist, and attachments?',
                    style: TextStyle(color: textSub, fontSize: 12.5, height: 1.45),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: textSub,
                            side: BorderSide(color: cardBorder),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Cancel', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFE11D48),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Delete', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }
        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Delete Task', style: TextStyle(fontWeight: FontWeight.bold)),
          content: Text(
            (_task?['is_active'] == null || _task?['is_active'] == 1 || _task?['is_active'] == true)
                ? 'Deactivate "${_task?['title'] ?? 'this task'}"? Records and subtasks will be preserved and can be reactivated anytime.'
                : 'Reactivate "${_task?['title'] ?? 'this task'}"?',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: (_task?['is_active'] == null || _task?['is_active'] == 1 || _task?['is_active'] == true)
                    ? const Color(0xFFD97706)
                    : const Color(0xFF059669),
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                (_task?['is_active'] == null || _task?['is_active'] == 1 || _task?['is_active'] == true)
                    ? 'Deactivate'
                    : 'Reactivate',
              ),
            ),
          ],
        );
      },
    );

    if (confirm != true) return;

    try {
      final res = await ApiClient.delete(Uri.parse('$_apiHost/api/tasks/${widget.taskId}'));
      if (res.statusCode == 200) {
        widget.onTaskUpdated?.call();
        if (mounted) {
          Navigator.pop(context, true);
        }
      }
    } catch (_) {}
  }

  void _showSnackbar(String msg, {required bool isSuccess}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isSuccess ? const Color(0xFF059669) : Colors.redAccent,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Color _getPriorityColor(String priority) {
    switch (priority.toUpperCase()) {
      case 'URGENT':
        return const Color(0xFFEF4444);
      case 'HIGH':
        return const Color(0xFFF97316);
      case 'MEDIUM':
        return const Color(0xFFF59E0B);
      case 'LOW':
      default:
        return const Color(0xFF10B981);
    }
  }

  Color _getStatusColor(String status) {
    switch (status.toUpperCase()) {
      case 'DONE':
        return const Color(0xFF10B981);
      case 'IN_PROGRESS':
        return const Color(0xFF2563EB);
      case 'REVIEW':
        return const Color(0xFF8B5CF6);
      case 'TODO':
      default:
        return const Color(0xFF64748B);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeController.isDarkMode.value;
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? Colors.white60 : const Color(0xFF64748B);
    final cardBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);
    final inputBg = isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC);

    final rawSubtasks = _task?['subtasks'];
    final subtasks = rawSubtasks is List ? rawSubtasks : [];
    final rawTimesheets = _task?['timesheets'];
    final timesheets = rawTimesheets is List ? rawTimesheets : [];

    final doneSubtasks = subtasks.where((s) {
      final comp = s['is_completed'];
      return comp == 1 || comp == true || comp == '1';
    }).length;
    final totalSubtasks = subtasks.length;
    final subtaskProgress = totalSubtasks > 0 ? (doneSubtasks / totalSubtasks) : 0.0;

    final priority = (_task?['priority'] ?? _selectedPriority).toString().toUpperCase();
    final status = (_task?['status'] ?? _selectedStatus).toString().toUpperCase();
    final isDone = status == 'DONE';
    final priColor = _getPriorityColor(priority);
    final statColor = _getStatusColor(status);

    final isMobile = MediaQuery.sizeOf(context).width < 700;
    final mobileCanvasBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);

    Widget mobileSectionCard(Widget child) {
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cardBorder),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF0F172A).withValues(alpha: isDark ? 0.2 : 0.03),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: child,
      );
    }

    return Scaffold(
      backgroundColor: isMobile ? mobileCanvasBg : (isDark ? const Color(0xFF030D08) : const Color(0xFFF1F5F9)),
      body: SafeArea(
          child: Column(
            children: [
              // 1. TOP APP BAR
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: cardBg.withValues(alpha: 0.9),
                  border: Border(bottom: BorderSide(color: cardBorder)),
                ),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back_rounded),
                      color: textTitle,
                      tooltip: 'Back to Tasks',
                      onPressed: () => Navigator.pop(context, _hasChanges),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                'Task Details',
                                style: TextStyle(color: textTitle, fontSize: 17, fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0284C7).withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '#${widget.taskId}',
                                  style: const TextStyle(color: Color(0xFF0284C7), fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                          if (_task?['project_name'] != null)
                            Text(
                              'Project: ${_task!['project_name']} (${_task!['project_code'] ?? 'PRJ'})',
                              style: TextStyle(color: textSub, fontSize: 11.5),
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),

                    // Edit Task Button (Desktop only; mobile uses inline card Edit)
                    if (_canEditTask && !isMobile)
                      IconButton(
                        icon: const Icon(Icons.edit_note_rounded, color: Color(0xFF2563EB)),
                        tooltip: 'Edit Task Details',
                        onPressed: () async {
                          final rootNav = Navigator.of(context, rootNavigator: true);
                          final hostContext = rootNav.context;
                          final onUpdated = widget.onTaskUpdated;
                          final taskData = _task;
                          final projectsList = _projects;
                          final employeesList = _employees;

                          if (Navigator.canPop(context)) {
                            Navigator.pop(context);
                          }

                          final formWidget = TaskFormScreen(
                            task: taskData,
                            projects: projectsList,
                            employees: employeesList,
                            isDrawer: true,
                            onTaskSaved: () {
                              onUpdated?.call();
                            },
                          );
                          final isDesktop = MediaQuery.sizeOf(hostContext).width >= 900;
                          final res = isDesktop
                              ? await showGeneralDialog<bool>(
                                  context: hostContext,
                                  barrierDismissible: true,
                                  barrierLabel: 'Close drawer',
                                  barrierColor: const Color(0x59101714),
                                  transitionDuration: const Duration(milliseconds: 220),
                                  pageBuilder: (ctx, _, __) => Align(
                                    alignment: Alignment.centerRight,
                                    child: Material(
                                      color: Colors.transparent,
                                      child: Container(
                                        width: 440,
                                        height: double.infinity,
                                        decoration: const BoxDecoration(
                                          color: Colors.white,
                                          border: Border(
                                            left: BorderSide(color: Color(0xFFCBD5E1), width: 1.0),
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: Color(0x24101714),
                                              blurRadius: 36,
                                              offset: Offset(-10, 0),
                                            ),
                                          ],
                                        ),
                                        child: formWidget,
                                      ),
                                    ),
                                  ),
                                  transitionBuilder: (ctx, anim, _, page) {
                                    final offset = Tween<Offset>(
                                      begin: const Offset(1, 0),
                                      end: Offset.zero,
                                    ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic));
                                    return SlideTransition(position: offset, child: page);
                                  },
                                )
                              : await Navigator.push<bool>(
                                  hostContext,
                                  MaterialPageRoute(builder: (_) => formWidget),
                                );
                          if (res == true) {
                            onUpdated?.call();
                          }
                        },
                      ),

                    // Delete Task Button (Permission Controlled)
                    if (_canDeleteTask)
                      isMobile
                          ? InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: _deleteTask,
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Icon(
                                  Icons.delete_outline_rounded,
                                  size: 20,
                                  color: isDark ? const Color(0xFFFB7185) : const Color(0xFFF43F5E),
                                ),
                              ),
                            )
                          : IconButton(
                              icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                              tooltip: 'Delete Task',
                              onPressed: _deleteTask,
                            ),
                  ],
                ),
              ),

              // 2. MAIN BODY (Scrollable Screen)
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator(color: Color(0xFF10B981)))
                    : isMobile
                        ? SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 96),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                mobileSectionCard(
                                  _buildHeroTaskCard(cardBg, cardBorder, textTitle, textSub, priColor, statColor, isDone, priority, status),
                                ),
                                mobileSectionCard(
                                  _buildMobilePeopleAndApprovalCard(cardBg, cardBorder, textTitle, textSub, isDark),
                                ),
                                mobileSectionCard(
                                  _buildMobileDescriptionCard(cardBg, cardBorder, textTitle, textSub, isDark),
                                ),
                                mobileSectionCard(
                                  _buildMobileChecklistCard(cardBg, cardBorder, textTitle, textSub, inputBg, subtasks, doneSubtasks, totalSubtasks, subtaskProgress, isDark),
                                ),
                                mobileSectionCard(
                                  _buildMobileAttachmentsCard(cardBg, cardBorder, textTitle, textSub, isDark),
                                ),
                              ],
                            ),
                          )
                        : SingleChildScrollView(
                            padding: const EdgeInsets.all(16),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 900),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(22),
                                  decoration: BoxDecoration(
                                    color: cardBg,
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: cardBorder),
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
                                      // B. HERO TASK STATUS
                                      _buildHeroTaskCard(cardBg, cardBorder, textTitle, textSub, priColor, statColor, isDone, priority, status),
                                      Divider(height: 28, color: cardBorder),

                                      // C. WORKER & ESTIMATES ROW
                                      _buildWorkerAndEstimatesRow(cardBg, cardBorder, textTitle, textSub, isDark),
                                      Divider(height: 28, color: cardBorder),

                                      // D. DESCRIPTION
                                      _buildDescriptionCard(cardBg, cardBorder, textTitle, textSub),
                                      Divider(height: 28, color: cardBorder),

                                      // E. SUBTASKS CHECKLIST (Interactive checklist + inline add)
                                      _buildChecklistCard(cardBg, cardBorder, textTitle, textSub, inputBg, subtasks, doneSubtasks, totalSubtasks, subtaskProgress, isDark),
                                      Divider(height: 28, color: cardBorder),

                                      // E2. WORK FILES & ATTACHMENTS
                                      _buildAttachmentsCard(cardBg, cardBorder, textTitle, textSub, isDark),
                                      Divider(height: 28, color: cardBorder),

                                      // F. TIME TRACKING & LOGGED HOURS (Interactive timesheet + inline log)
                                      _buildTimeTrackingCard(cardBg, cardBorder, textTitle, textSub, inputBg, timesheets, isDark),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 30),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
    );
  }

  // ================= SUB-COMPONENTS (ALL FULL SCREEN - ZERO POPUPS) =================

  // 1. HERO TASK CARD
  Widget _buildHeroTaskCard(
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
    Color priColor,
    Color statColor,
    bool isDone,
    String priority,
    String status,
  ) {
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Row 1: Priority & Status Badges (Slim compact pills)
          Row(
            children: [
              // Priority Chip (clickable to change priority when permitted)
              if (_canManageTask)
                PopupMenuButton<String>(
                  tooltip: 'Change Priority',
                  onSelected: _updatePriority,
                  itemBuilder: (ctx) => ['LOW', 'MEDIUM', 'HIGH', 'URGENT'].map((p) {
                    final pColor = _getPriorityColor(p);
                    return PopupMenuItem<String>(
                      value: p,
                      child: Row(
                        children: [
                          Icon(Icons.flag_rounded, size: 15, color: pColor),
                          const SizedBox(width: 8),
                          Text(
                            p,
                            style: TextStyle(
                              fontWeight: p == priority ? FontWeight.w700 : FontWeight.w500,
                              color: p == priority ? pColor : null,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(
                      color: priColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: priColor.withValues(alpha: 0.28)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.flag_rounded, size: 12.5, color: priColor),
                        const SizedBox(width: 4),
                        Text(priority, style: TextStyle(color: priColor, fontSize: 10.5, fontWeight: FontWeight.w700)),
                        const SizedBox(width: 3),
                        Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: priColor),
                      ],
                    ),
                  ),
                )
              else
                Container(
                  height: 28,
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  decoration: BoxDecoration(
                    color: priColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: priColor.withValues(alpha: 0.28)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.flag_rounded, size: 12.5, color: priColor),
                      const SizedBox(width: 4),
                      Text(priority, style: TextStyle(color: priColor, fontSize: 10.5, fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
              const SizedBox(width: 8),

              // Status controls: assignees can send to REVIEW, reviewers approve to DONE
              if (_canManageTask)
                PopupMenuButton<String>(
                  tooltip: 'Change Status',
                  onSelected: _updateStatus,
                  itemBuilder: (ctx) => [
                    const PopupMenuItem(value: 'TODO', child: Text('TO DO')),
                    const PopupMenuItem(value: 'IN_PROGRESS', child: Text('IN PROGRESS')),
                    const PopupMenuItem(value: 'REVIEW', child: Text('FOR REVIEW')),
                    if (_canDirectDone)
                      const PopupMenuItem(value: 'DONE', child: Text('DONE')),
                  ],
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF059669), width: 1.2),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          status.replaceAll('_', ' '),
                          style: TextStyle(color: textTitle, fontSize: 10.5, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(width: 4),
                        Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: textSub),
                      ],
                    ),
                  ),
                )
              else if (_canApproveTask)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: statColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: statColor.withValues(alpha: 0.4)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.fact_check_rounded, size: 14, color: statColor),
                      const SizedBox(width: 4),
                      Text(status, style: TextStyle(color: statColor, fontSize: 11, fontWeight: FontWeight.bold)),
                      const SizedBox(width: 4),
                      Text('Reviewer', style: TextStyle(color: statColor, fontSize: 9.5)),
                    ],
                  ),
                )
              else ...[
                // Read-Only Status Indicator for other members
                Tooltip(
                  message: 'Status: $status (Only assigned employee or admin can update)',
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: statColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: statColor.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.lock_outline_rounded, size: 12, color: statColor),
                        const SizedBox(width: 5),
                        Text(status, style: TextStyle(color: statColor, fontSize: 11, fontWeight: FontWeight.bold)),
                        const SizedBox(width: 5),
                        Text('(Assigned User Only)', style: TextStyle(color: statColor.withValues(alpha: 0.75), fontSize: 9.5)),
                      ],
                    ),
                  ),
                ),
              ],
              const Spacer(),
              if (_canApproveTask) ...[
                IconButton(
                  icon: const Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 26),
                  tooltip: 'Approve & Complete',
                  onPressed: _approveTask,
                ),
                IconButton(
                  icon: const Icon(Icons.undo_rounded, color: Color(0xFFF59E0B), size: 24),
                  tooltip: 'Return for Revision',
                  onPressed: _returnForRevision,
                ),
              ]else if (_canManageTask)
                IconButton(
                  icon: Icon(
                    isDone ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                    color: isDone ? const Color(0xFF10B981) : textSub,
                    size: 26,
                  ),
                  tooltip: isDone
                      ? 'Mark as Not Done'
                      : (_canDirectDone ? 'Mark as Done' : 'Send for Review'),
                  onPressed: () {
                    if (isDone) {
                      _updateStatus('TODO');
                    } else if (_canDirectDone) {
                      _updateStatus('DONE');
                    } else {
                      _updateStatus('REVIEW');
                    }
                  },
                ),
            ],
          ),
          const SizedBox(height: 14),

          // Row 2: Task Title
          Text(
            _task?['title'] ?? 'Task',
            style: TextStyle(
              color: isDone ? textSub : textTitle,
              fontSize: 22,
              fontWeight: FontWeight.bold,
              decoration: isDone ? TextDecoration.lineThrough : null,
            ),
          ),

          // Row 3: Linked Project & Due Date
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_task?['project_name'] != null)
                Container(
                  height: 26,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF6366F1).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: const Color(0xFF6366F1).withValues(alpha: 0.25)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.folder_open_rounded, size: 12.5, color: Color(0xFF6366F1)),
                      const SizedBox(width: 4),
                      Text(
                        'Project: ${_task!['project_name']}',
                        style: const TextStyle(color: Color(0xFF6366F1), fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              if (_task?['due_date'] != null)
                Container(
                  height: 26,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.25)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.calendar_today_rounded, size: 11.5, color: Color(0xFFF59E0B)),
                      const SizedBox(width: 4),
                      Text(
                        'Due: ${_task!['due_date'].toString().split('T')[0]}',
                        style: const TextStyle(color: Color(0xFFF59E0B), fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  // 2A. MOBILE PEOPLE & APPROVAL CARD (HTML-matched consolidated layout)
  Widget _buildMobilePeopleAndApprovalCard(Color cardBg, Color cardBorder, Color textTitle, Color textSub, bool isDark) {
    final worker = (_task?['assigned_worker'] ?? 'Unassigned').toString();
    final empCode = (_task?['emp_code'] ?? '').toString();
    final desig = (_task?['worker_designation'] ?? 'Operator').toString();
    final assignedBy = (_task?['assigned_by_name'] ?? '').toString();
    final reviewedById = _task?['reviewed_by'];

    final reviewerList = _reviewers
        .map((r) => r is Map ? (r['full_name'] ?? '').toString() : r.toString())
        .where((name) => name.isNotEmpty)
        .toList();

    final metaText = empCode.isNotEmpty && empCode != 'N/A' ? 'ID: $empCode · $desig' : desig;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.people_outline_rounded, size: 16, color: Color(0xFF8B5CF6)),
            const SizedBox(width: 8),
            Text('People & Approval', style: TextStyle(color: textTitle, fontSize: 13.5, fontWeight: FontWeight.bold)),
          ],
        ),
        const SizedBox(height: 12),

        // Row 1: Assigned To + Reassign
        Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFF009A66).withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      worker.isNotEmpty ? worker[0].toUpperCase() : 'W',
                      style: TextStyle(
                        color: isDark ? const Color(0xFF34D399) : const Color(0xFF009A66),
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Assigned To', style: TextStyle(color: textSub, fontSize: 10.5, fontWeight: FontWeight.w500)),
                        Text(
                          worker,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textTitle, fontSize: 13.5, fontWeight: FontWeight.bold),
                        ),
                        Text(
                          metaText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textSub, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (_canManageTask)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _showReassignSheet,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Reassign',
                    style: TextStyle(
                      color: isDark ? const Color(0xFFE2E8F0) : const Color(0xFF334155),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ),

        const SizedBox(height: 12),
        Divider(height: 1, color: cardBorder),
        const SizedBox(height: 12),

        // Row 2: 2-Column Grid (Assigned By | Reviewer(s))
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Assigned By', style: TextStyle(color: textSub, fontSize: 10.5, fontWeight: FontWeight.w500)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: const Color(0xFF6366F1).withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          assignedBy.isNotEmpty ? assignedBy[0].toUpperCase() : '—',
                          style: TextStyle(
                            color: isDark ? const Color(0xFF818CF8) : const Color(0xFF4F46E5),
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          assignedBy.isNotEmpty ? assignedBy : '—',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textTitle, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Reviewer(s)', style: TextStyle(color: textSub, fontSize: 10.5, fontWeight: FontWeight.w500)),
                      if (_canManageTask)
                        InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: _showReviewersSheet,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF8B5CF6).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '+ Add',
                              style: TextStyle(
                                color: isDark ? const Color(0xFFA78BFA) : const Color(0xFF7C3AED),
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (reviewerList.isEmpty)
                    Text('None', style: TextStyle(color: textSub, fontSize: 12, fontWeight: FontWeight.w500))
                  else
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: reviewerList.map((name) {
                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF8B5CF6).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFF8B5CF6).withValues(alpha: 0.2)),
                          ),
                          child: Text(
                            name,
                            style: TextStyle(
                              color: isDark ? const Color(0xFFC4B5FD) : const Color(0xFF6D28D9),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (reviewedById != null) ...[
          const SizedBox(height: 8),
          Text('Approved by reviewer #$reviewedById', style: const TextStyle(color: Color(0xFF10B981), fontSize: 11, fontWeight: FontWeight.w600)),
        ],
      ],
    );
  }

  // 2. WORKER & REVIEW ROW
  Widget _buildWorkerAndEstimatesRow(Color cardBg, Color cardBorder, Color textTitle, Color textSub, bool isDark) {
    final worker = _task?['assigned_worker'] ?? 'Unassigned';
    final empCode = _task?['emp_code'] ?? 'N/A';
    final desig = _task?['worker_designation'] ?? 'Operator';
    final assignedBy = (_task?['assigned_by_name'] ?? '').toString();
    final reviewerNames = _reviewers
        .map((r) => r is Map ? (r['full_name'] ?? '').toString() : r.toString())
        .where((name) => name.isNotEmpty)
        .join(', ');
    final reviewedById = _task?['reviewed_by'];

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 600;
        final children = [
          // Assignee Block
          Expanded(
            flex: isNarrow ? 0 : 1,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: cardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.person_outline_rounded, size: 16, color: Color(0xFF10B981)),
                      const SizedBox(width: 6),
                      Text('Assigned To', style: TextStyle(color: textTitle, fontSize: 13, fontWeight: FontWeight.bold)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      CircleAvatar(
                        radius: 22,
                        backgroundColor: const Color(0xFF10B981).withValues(alpha: 0.15),
                        child: Text(
                          worker.toString().isNotEmpty ? worker.toString()[0].toUpperCase() : 'W',
                          style: const TextStyle(color: Color(0xFF10B981), fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              worker.toString(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: textTitle, fontSize: 15, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '$empCode • $desig',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: textSub, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          SizedBox(width: isNarrow ? 0 : 14, height: isNarrow ? 12 : 0),

          // Review & Approval Block
          Expanded(
            flex: isNarrow ? 0 : 1,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: cardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.fact_check_rounded, size: 16, color: Color(0xFF8B5CF6)),
                      const SizedBox(width: 6),
                      Text('Review & Approval', style: TextStyle(color: textTitle, fontSize: 13, fontWeight: FontWeight.bold)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text('Assigned By', style: TextStyle(color: textSub, fontSize: 11)),
                  Text(
                    assignedBy.isNotEmpty ? assignedBy : '—',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textTitle, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Text('Reviewer(s)', style: TextStyle(color: textSub, fontSize: 11)),
                  Text(
                    reviewerNames.isNotEmpty ? reviewerNames : 'No reviewer selected',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: reviewerNames.isNotEmpty ? const Color(0xFF8B5CF6) : textSub,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (reviewedById != null) ...[
                    const SizedBox(height: 6),
                    Text('Approved by reviewer #$reviewedById', style: TextStyle(color: const Color(0xFF10B981), fontSize: 11)),
                  ],
                ],
              ),
            ),
          ),
        ];

        if (isNarrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        );
      },
    );
  }

  // 3A. MOBILE DESCRIPTION CARD (HTML-matched with inline Edit button + sheet)
  Widget _buildMobileDescriptionCard(Color cardBg, Color cardBorder, Color textTitle, Color textSub, bool isDark) {
    final desc = (_task?['description'] ?? '').toString().trim();

    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.notes_rounded, size: 16, color: Color(0xFF009A66)),
                  const SizedBox(width: 8),
                  Text('Description & Work Brief', style: TextStyle(color: textTitle, fontSize: 13.5, fontWeight: FontWeight.bold)),
                ],
              ),
              if (_canEditTask || _canManageTask)
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _showMobileEditTaskSheet,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Text('Edit', style: TextStyle(color: textSub, fontSize: 11, fontWeight: FontWeight.w600)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            desc.isNotEmpty ? desc : 'No description provided.',
            style: TextStyle(
              color: desc.isNotEmpty ? (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569)) : textSub,
              fontSize: 13,
              height: 1.5,
              fontStyle: desc.isEmpty ? FontStyle.italic : FontStyle.normal,
            ),
          ),
        ],
      ),
    );
  }

  // 4A. MOBILE CHECKLIST & SUBTASKS CARD (HTML-matched)
  Widget _buildMobileChecklistCard(
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
    Color inputBg,
    List<dynamic> subtasks,
    int doneCount,
    int totalCount,
    double progress,
    bool isDark,
  ) {
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.checklist_rtl_rounded, size: 16, color: Color(0xFF009A66)),
                  const SizedBox(width: 8),
                  Text('Checklist & Subtasks', style: TextStyle(color: textTitle, fontSize: 13.5, fontWeight: FontWeight.bold)),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '$doneCount of $totalCount completed',
                  style: TextStyle(color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569), fontSize: 10.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              backgroundColor: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
              valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF009A66)),
            ),
          ),
          const SizedBox(height: 12),
          if (subtasks.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                'No checklist items yet. Add steps below to track progress.',
                style: TextStyle(color: textSub, fontSize: 12, fontStyle: FontStyle.italic),
              ),
            )
          else
            ...subtasks.map((st) {
              final comp = st['is_completed'];
              final isComp = comp == 1 || comp == true || comp == '1';
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1E293B).withValues(alpha: 0.7) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cardBorder),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: Checkbox(
                        value: isComp,
                        activeColor: const Color(0xFF009A66),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                        onChanged: _canManageTask ? (val) => _toggleSubtask(st['subtask_id'], val ?? false) : null,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        st['title']?.toString() ?? '',
                        style: TextStyle(
                          color: isComp ? textSub : textTitle,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          decoration: isComp ? TextDecoration.lineThrough : null,
                        ),
                      ),
                    ),
                    if (_canDeleteTask && _canManageTask)
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => _deleteSubtask(st['subtask_id']),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(Icons.close_rounded, size: 15, color: textSub),
                        ),
                      ),
                  ],
                ),
              );
            }),
          if (_canEditTask && _canManageTask) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _newSubtaskCtrl,
                    style: TextStyle(color: textTitle, fontSize: 12),
                    decoration: InputDecoration(
                      hintText: 'Add a new step...',
                      hintStyle: TextStyle(color: textSub, fontSize: 12),
                      filled: true,
                      fillColor: isDark ? const Color(0xFF1E293B).withValues(alpha: 0.8) : const Color(0xFFF8FAFC),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF009A66))),
                    ),
                    onSubmitted: (_) => _addNewSubtask(),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF009A66),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 15),
                  label: const Text('Add', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                  onPressed: _addNewSubtask,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // 5A. MOBILE ATTACHMENTS CARD (HTML-matched)
  Widget _buildMobileAttachmentsCard(Color cardBg, Color cardBorder, Color textTitle, Color textSub, bool isDark) {
    final attachments = (_task?['attachments'] as List?) ?? [];
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.attach_file_rounded, size: 16, color: Color(0xFF0EA5E9)),
                  const SizedBox(width: 8),
                  RichText(
                    text: TextSpan(
                      style: TextStyle(color: textTitle, fontSize: 13.5, fontWeight: FontWeight.bold),
                      children: [
                        const TextSpan(text: 'Attachments '),
                        TextSpan(
                          text: '(${attachments.length})',
                          style: TextStyle(color: textSub, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_canManageTask)
                ElevatedButton.icon(
                  onPressed: _isUploadingFile ? null : _uploadAttachment,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0EA5E9),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    minimumSize: const Size(0, 30),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: _isUploadingFile
                      ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.add_rounded, size: 14),
                  label: const Text('Attach', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (attachments.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1E293B).withValues(alpha: 0.3) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: cardBorder),
              ),
              child: Text(
                'No work files attached yet. Upload deliverables before sending for review.',
                textAlign: TextAlign.center,
                style: TextStyle(color: textSub, fontSize: 11.5, height: 1.4),
              ),
            )
          else
            ...attachments.map((att) {
              final kb = ((int.tryParse('${att['file_size'] ?? 0}') ?? 0) / 1024).toStringAsFixed(1);
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1E293B).withValues(alpha: 0.7) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cardBorder),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: const Color(0xFF0EA5E9).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.description_outlined, size: 17, color: Color(0xFF0EA5E9)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: InkWell(
                        onTap: () => _downloadAttachment(Map<String, dynamic>.from(att)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${att['file_name']}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: textTitle, fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                            Text(
                              '$kb KB · ${att['uploader_name'] ?? 'Staff'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: textSub, fontSize: 10.5),
                            ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.download_rounded, size: 18, color: Color(0xFF009A66)),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      tooltip: 'View / Download',
                      onPressed: () => _downloadAttachment(Map<String, dynamic>.from(att)),
                    ),
                    if (_canManageTask &&
                        (_task?['status'] ?? '').toString().toUpperCase() != 'DONE')
                      IconButton(
                        icon: Icon(Icons.delete_outline_rounded, size: 18, color: textSub),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                        tooltip: 'Remove File',
                        onPressed: () => _deleteAttachment(att['attachment_id']),
                      ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  // 3. DESCRIPTION CARD
  Widget _buildDescriptionCard(Color cardBg, Color cardBorder, Color textTitle, Color textSub) {
    final desc = (_task?['description'] ?? '').toString().trim();

    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.notes_rounded, size: 18, color: Color(0xFF10B981)),
              const SizedBox(width: 8),
              Text('Description & Work Brief', style: TextStyle(color: textTitle, fontSize: 15, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            desc.isNotEmpty ? desc : 'No detailed description provided for this task.',
            style: TextStyle(
              color: desc.isNotEmpty ? textTitle.withValues(alpha: 0.9) : textSub,
              fontSize: 13.5,
              height: 1.5,
              fontStyle: desc.isEmpty ? FontStyle.italic : FontStyle.normal,
            ),
          ),
        ],
      ),
    );
  }

  // 4. CHECKLIST / SUBTASKS CARD (Inline interactive - NO POPUP)
  Widget _buildChecklistCard(
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
    Color inputBg,
    List<dynamic> subtasks,
    int doneCount,
    int totalCount,
    double progress,
    bool isDark,
  ) {
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.checklist_rtl_rounded, size: 18, color: Color(0xFF10B981)),
                  const SizedBox(width: 8),
                  Text('Checklist & Subtasks', style: TextStyle(color: textTitle, fontSize: 15, fontWeight: FontWeight.bold)),
                ],
              ),
              Text('$doneCount of $totalCount completed', style: TextStyle(color: textSub, fontSize: 12, fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              backgroundColor: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
              valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF10B981)),
            ),
          ),
          const SizedBox(height: 14),

          // Subtasks List
          if (subtasks.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('No checklist items yet. Add steps below to track progress.', style: TextStyle(color: textSub, fontSize: 12.5, fontStyle: FontStyle.italic)),
            )
          else
            ...subtasks.map((st) {
              final comp = st['is_completed'];
              final isComp = comp == 1 || comp == true || comp == '1';
              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: cardBorder),
                ),
                child: Row(
                  children: [
                    Tooltip(
                      message: _canManageTask
                          ? 'Toggle checklist item'
                          : 'Only assigned employee or admin can complete checklist items',
                      child: Checkbox(
                        value: isComp,
                        activeColor: const Color(0xFF10B981),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                        onChanged: _canManageTask ? (val) => _toggleSubtask(st['subtask_id'], val ?? false) : null,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        st['title']?.toString() ?? '',
                        style: TextStyle(
                          color: isComp ? textSub : textTitle,
                          fontSize: 13,
                          decoration: isComp ? TextDecoration.lineThrough : null,
                        ),
                      ),
                    ),
                    if (_canDeleteTask && _canManageTask)
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 16, color: Colors.redAccent),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                        tooltip: 'Remove',
                        onPressed: () => _deleteSubtask(st['subtask_id']),
                      ),
                  ],
                ),
              );
            }),

          if (_canEditTask && _canManageTask) ...[
            const SizedBox(height: 10),

            // INLINE ADD SUBTASK FIELD (NO POPUP!)
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _newSubtaskCtrl,
                    style: TextStyle(color: textTitle, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'Add a new checklist step...',
                      hintStyle: TextStyle(color: textSub, fontSize: 12.5),
                      filled: true,
                      fillColor: inputBg,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF10B981))),
                    ),
                    onSubmitted: (_) => _addNewSubtask(),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('Add Step', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  onPressed: _addNewSubtask,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // 5. TIME TRACKING & LOGGED HOURS CARD (Inline interactive - NO POPUP)
  Widget _buildTimeTrackingCard(
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
    Color inputBg,
    List<dynamic> timesheets,
    bool isDark,
  ) {
    final validLogWorkers = _employees.where((e) => e['employee_id'] != null).toList();
    final hasWorker = validLogWorkers.any((e) => int.tryParse(e['employee_id'].toString()) == _logWorkerId);
    final safeLogWorkerValue = hasWorker ? _logWorkerId : (validLogWorkers.isNotEmpty ? int.tryParse(validLogWorkers.first['employee_id'].toString()) : null);
    final isMobileLog = MediaQuery.sizeOf(context).width < 700;

    final workerDropdown = DropdownButtonFormField<int>(
      value: safeLogWorkerValue,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: 'Worker',
        labelStyle: TextStyle(color: textSub, fontSize: 12),
        filled: true,
        fillColor: inputBg,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
      ),
      dropdownColor: cardBg,
      style: TextStyle(color: textTitle, fontSize: 12.5),
      items: validLogWorkers.map<DropdownMenuItem<int>>((e) {
        final empId = int.tryParse(e['employee_id'].toString()) ?? 0;
        return DropdownMenuItem<int>(
          value: empId,
          child: Text(e['full_name']?.toString() ?? 'Staff', overflow: TextOverflow.ellipsis),
        );
      }).toList(),
      onChanged: (val) => setState(() => _logWorkerId = val),
    );

    final hoursField = TextField(
      controller: _logHoursCtrl,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: TextStyle(color: textTitle, fontSize: 13),
      decoration: InputDecoration(
        labelText: 'Hours',
        hintText: '0.0',
        suffixText: 'hrs',
        labelStyle: TextStyle(color: textSub, fontSize: 12),
        filled: true,
        fillColor: inputBg,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
      ),
    );

    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.access_time_filled_rounded, size: 18, color: Color(0xFF2563EB)),
              const SizedBox(width: 8),
              Text('Work Timesheets & Logged Hours', style: TextStyle(color: textTitle, fontSize: 15, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 12),

          // Logged timesheets list
          if (timesheets.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text('No hours logged on this task yet.', style: TextStyle(color: textSub, fontSize: 12.5, fontStyle: FontStyle.italic)),
            )
          else
            ...timesheets.map((ts) {
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: cardBorder),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2563EB).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(Icons.timer_rounded, size: 16, color: Color(0xFF2563EB)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(ts['worker_name']?.toString() ?? 'Worker', style: TextStyle(color: textTitle, fontSize: 13, fontWeight: FontWeight.bold)),
                          if (ts['description'] != null && ts['description'].toString().isNotEmpty)
                            Text(ts['description'].toString(), style: TextStyle(color: textSub, fontSize: 11.5)),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('${ts['hours_spent']} hrs', style: const TextStyle(color: Color(0xFF10B981), fontSize: 13, fontWeight: FontWeight.bold)),
                        Text(ts['log_date']?.toString().split('T')[0] ?? '', style: TextStyle(color: textSub, fontSize: 10.5)),
                      ],
                    ),
                  ],
                ),
              );
            }),

          if (_canLogTimesheet && _canManageTask) ...[
            const SizedBox(height: 14),
            const Divider(),
            const SizedBox(height: 10),

            // INLINE LOG HOURS FORM (NO POPUP!)
            Text('Log Time on this Task', style: TextStyle(color: textTitle, fontSize: 13, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),

            if (isMobileLog) ...[
              Row(
                children: [
                  if (validLogWorkers.isNotEmpty) ...[
                    Expanded(flex: 65, child: workerDropdown),
                    const SizedBox(width: 8),
                  ],
                  Expanded(flex: 35, child: hoursField),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _logDescCtrl,
                style: TextStyle(color: textTitle, fontSize: 13),
                decoration: InputDecoration(
                  labelText: 'Work Done Note',
                  hintText: 'What was worked on?',
                  labelStyle: TextStyle(color: textSub, fontSize: 12),
                  filled: true,
                  fillColor: inputBg,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    elevation: 0,
                  ),
                  icon: _isLoggingHours
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.access_time_rounded, size: 17),
                  label: const Text('Log Time', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  onPressed: _isLoggingHours ? null : _logWorkHours,
                ),
              ),
            ] else
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  if (validLogWorkers.isNotEmpty)
                    SizedBox(width: 220, child: workerDropdown),
                  SizedBox(width: 120, child: hoursField),
                  SizedBox(
                    width: 260,
                    child: TextField(
                      controller: _logDescCtrl,
                      style: TextStyle(color: textTitle, fontSize: 13),
                      decoration: InputDecoration(
                        labelText: 'Work Done Note',
                        hintText: 'What was worked on?',
                        labelStyle: TextStyle(color: textSub, fontSize: 12),
                        filled: true,
                        fillColor: inputBg,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: cardBorder)),
                      ),
                    ),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    icon: _isLoggingHours
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : const Icon(Icons.add_task_rounded, size: 16),
                    label: const Text('Log Time', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    onPressed: _isLoggingHours ? null : _logWorkHours,
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildAttachmentsCard(Color cardBg, Color cardBorder, Color textTitle, Color textSub, bool isDark) {
    final attachments = (_task?['attachments'] as List?) ?? [];
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.attach_file_rounded, size: 18, color: Color(0xFF0EA5E9)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Work Files & Attachments (${attachments.length})',
                  style: TextStyle(color: textTitle, fontSize: 14.5, fontWeight: FontWeight.bold),
                ),
              ),
              if (_canManageTask)
                ElevatedButton.icon(
                  onPressed: _isUploadingFile ? null : _uploadAttachment,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0EA5E9),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  icon: _isUploadingFile
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.upload_file_rounded, size: 16),
                  label: const Text('Attach File', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (attachments.isEmpty)
            Text(
              'No work files attached yet. Upload deliverables before sending for review.',
              style: TextStyle(color: textSub, fontSize: 12.5),
            )
          else
            ...attachments.map((att) {
              final kb = ((int.tryParse('${att['file_size'] ?? 0}') ?? 0) / 1024).toStringAsFixed(1);
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.insert_drive_file_rounded, color: Color(0xFF0EA5E9)),
                title: Text(
                  '${att['file_name']}',
                  style: TextStyle(color: textTitle, fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  '$kb KB • Uploaded by ${att['uploader_name'] ?? 'Staff'}',
                  style: TextStyle(color: textSub, fontSize: 11.5),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.download_rounded, color: Color(0xFF10B981)),
                      tooltip: 'View / Download',
                      onPressed: () => _downloadAttachment(Map<String, dynamic>.from(att)),
                    ),
                    if (_canManageTask &&
                        (_task?['status'] ?? '').toString().toUpperCase() != 'DONE')
                      IconButton(
                        icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                        tooltip: 'Remove File',
                        onPressed: () => _deleteAttachment(att['attachment_id']),
                      ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}
