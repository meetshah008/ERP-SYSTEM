import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../core/theme/theme_controller.dart';
import '../../core/network/api_client.dart';
import '../../core/network/session_manager.dart';
import '../../core/widgets/botanical_background.dart';

/// Full assign-worker list for the task form.
///
/// Project team members are kept first (so they remain easy to spot) but the
/// remaining active employees are always appended. The old code stopped at the
/// project member list, which left the picker with only one or two names.
List<dynamic> buildAssignableWorkers(
  List<dynamic> employees, {
  List<dynamic> priorityWorkers = const [],
}) {
  final seenIds = <int>{};
  final workers = <dynamic>[];

  for (final worker in [...priorityWorkers, ...employees]) {
    if (worker is! Map) continue;
    final empId = int.tryParse(worker['employee_id']?.toString() ?? '');
    if (empId == null || empId <= 0 || !seenIds.add(empId)) continue;
    workers.add(worker);
  }
  return workers;
}

class TaskFormScreen extends StatefulWidget {
  final Map<String, dynamic>? task;
  final int? preselectedProjectId;
  final Map<String, dynamic>? preselectedProject;
  final Map<String, dynamic>? projectDetails;
  final List<dynamic> projects;
  final List<dynamic> employees;
  final VoidCallback? onTaskSaved;
  final bool? forcePrivate;
  final bool isDrawer;

  const TaskFormScreen({
    super.key,
    this.task,
    this.preselectedProjectId,
    this.preselectedProject,
    this.projectDetails,
    this.projects = const [],
    this.employees = const [],
    this.onTaskSaved,
    this.forcePrivate,
    this.isDrawer = false,
  });

  @override
  State<TaskFormScreen> createState() => _TaskFormScreenState();
}

class _TaskFormScreenState extends State<TaskFormScreen> {
  static String get _apiHost => ApiClient.apiHost;

  final _formKey = GlobalKey<FormState>();

  late TextEditingController _titleCtrl;
  late TextEditingController _descCtrl;
  late TextEditingController _tagsCtrl;
  final List<TextEditingController> _subtaskCtrls = [];

  int? _selectedProjectId;
  final List<int> _selectedAssigneeIds = [];
  final List<int> _selectedReviewerIds = [];
  String _assignedByName = '';
  String _currentUserName = '';
  int? _selectedDeptId;
  String _selectedPriority = 'MEDIUM';
  String _selectedStatus = 'TODO';

  DateTime _startDate = DateTime.now();
  DateTime _dueDate = DateTime.now().add(const Duration(days: 3));

  bool _isSaving = false;
  List<dynamic> _departments = [];
  bool _isLoadingDepts = true;

  List<dynamic> _availableWorkers = [];
  List<dynamic> _allEmployees = [];
  List<dynamic> _projectWorkers = [];
  bool _isLoadingProjectMembers = false;
  bool _canAssignOthers = true;
  bool _isPrivateTask = false;
  int? _currentEmployeeId;
  bool _isSuperAdmin = false;

  bool get isEdit => widget.task != null;

  @override
  void initState() {
    super.initState();
    final t = widget.task;

    _titleCtrl = TextEditingController(text: t?['title'] ?? '');
    _descCtrl = TextEditingController(text: t?['description'] ?? '');
    _tagsCtrl = TextEditingController(text: t?['tags'] ?? '');

    _selectedProjectId = t != null
        ? (int.tryParse(t['project_id']?.toString() ?? '') ?? widget.preselectedProjectId)
        : widget.preselectedProjectId;

    // Multi-worker assignment initialization
    if (t != null) {
      if (t['assignees'] is List && (t['assignees'] as List).isNotEmpty) {
        for (final a in t['assignees']) {
          final id = int.tryParse(a['employee_id']?.toString() ?? '');
          if (id != null && !_selectedAssigneeIds.contains(id)) {
            _selectedAssigneeIds.add(id);
          }
        }
      }
      if (_selectedAssigneeIds.isEmpty && t['assigned_to'] != null) {
        final id = int.tryParse(t['assigned_to'].toString());
        if (id != null) _selectedAssigneeIds.add(id);
      }
      if (t['reviewers'] is List) {
        for (final r in t['reviewers']) {
          final id = int.tryParse(r is Map ? (r['employee_id']?.toString() ?? '') : r?.toString() ?? '');
          if (id != null && !_selectedReviewerIds.contains(id)) {
            _selectedReviewerIds.add(id);
          }
        }
      }
    }

    _allEmployees = List.from(widget.employees);
    _availableWorkers = buildAssignableWorkers(_allEmployees);

    if (t != null && t['priority'] != null) {
      final p = t['priority'].toString().toUpperCase();
      if (p.contains('LOW')) {
        _selectedPriority = 'LOW';
      } else if (p.contains('HIGH')) {
        _selectedPriority = 'HIGH';
      } else if (p.contains('URG')) {
        _selectedPriority = 'URGENT';
      } else {
        _selectedPriority = 'MEDIUM';
      }
    } else {
      _selectedPriority = 'MEDIUM';
    }

    _selectedStatus = t?['status'] ?? 'TODO';

    if (t != null && t['due_date'] != null) {
      try {
        final rawDue = t['due_date'].toString().trim();
        final parsed = rawDue.contains('T')
            ? DateTime.parse(rawDue).toLocal()
            : DateTime.parse(rawDue);
        _dueDate = DateTime(parsed.year, parsed.month, parsed.day);
      } catch (_) {}
    }

    if (t != null && t['subtasks'] != null && t['subtasks'] is List) {
      for (final st in t['subtasks']) {
        _subtaskCtrls.add(TextEditingController(text: st['title'] ?? ''));
      }
    }
    if (_subtaskCtrls.isEmpty) {
      _subtaskCtrls.add(TextEditingController());
    }

    _initFormContext();
  }

  Future<void> _initFormContext() async {
    try {
      final session = await SessionManager.getUserSession();
      _currentUserName = (session['fullName']?.toString() ?? '').trim();
      final isSuper = session['role'] == 'Super Admin' || session['role_name'] == 'Super Admin';
      _isSuperAdmin = isSuper;
      final hasAssign = isSuper || await SessionManager.hasPermission('tasks_create_assign');
      _canAssignOthers = hasAssign;

      final empIdStr = session['employee_id']?.toString() ?? session['employeeId']?.toString();
      if (empIdStr != null) {
        _currentEmployeeId = int.tryParse(empIdStr);
      }
      if (_currentEmployeeId == null && session['userId'] != null) {
        for (final e in widget.employees) {
          if (e['user_id'] == session['userId']) {
            _currentEmployeeId = int.tryParse(e['employee_id'].toString());
            break;
          }
        }
      }

      if (widget.forcePrivate != null && !isEdit) {
        _isPrivateTask = widget.forcePrivate!;
        if (_isPrivateTask) {
          _selectedProjectId = null;
          _canAssignOthers = false;
        }
      } else if (!_canAssignOthers) {
        _isPrivateTask = true;
      }
      if (!isEdit && _currentEmployeeId != null && _selectedAssigneeIds.isEmpty) {
        _selectedAssigneeIds.add(_currentEmployeeId!);
      }
    } catch (_) {}

    await _fetchDepartments();
    await _fetchEmployees();
    await _loadProjectContext(_selectedProjectId, isInitial: true);
    _refreshAssignedByName();
  }

  void _refreshAssignedByName() {
    final t = widget.task;
    final byId = int.tryParse((t?['assigned_by'] ?? '').toString());
    String? name;
    if (byId != null) {
      for (final e in _allEmployees) {
        if ((int.tryParse(e['employee_id']?.toString() ?? '') ?? 0) == byId) {
          name = e['full_name']?.toString();
          break;
        }
      }
    }
    name ??= t?['assigned_by_name']?.toString();
    if ((name ?? '').trim().isEmpty && isEdit == false) {
      name = _currentUserName;
    }
    _assignedByName = (name ?? '').trim();
  }

  Future<void> _fetchEmployees() async {
    try {
      final res = await ApiClient.get(Uri.parse('$_apiHost/api/hr/employees'));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['data'] is List) {
          final fetched = (data['data'] as List).cast<dynamic>();
          if (fetched.isNotEmpty) {
            _allEmployees = fetched;
            if (mounted) {
              setState(() {
                _availableWorkers = (_selectedProjectId != null && _projectWorkers.isNotEmpty)
                    ? List<dynamic>.from(_projectWorkers)
                    : buildAssignableWorkers(
                        _allEmployees,
                        priorityWorkers: _projectWorkers,
                      );
                _ensureValidAssignees();
                _refreshAssignedByName();
              });
            }
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _loadProjectContext(int? projectId, {bool isInitial = false}) async {
    if (projectId == null) {
      if (mounted) {
        setState(() {
          _projectWorkers = [];
          _availableWorkers = buildAssignableWorkers(_allEmployees.isNotEmpty ? _allEmployees : widget.employees);
          if (_departments.isNotEmpty && _selectedDeptId == null) {
            _selectedDeptId = _departments[0]['department_id'];
          }
          _ensureValidAssignees();
        });
      }
      return;
    }

    if (mounted) setState(() => _isLoadingProjectMembers = true);

    try {
      Map<String, dynamic>? prj;
      for (final p in widget.projects) {
        if ((int.tryParse(p['project_id']?.toString() ?? '') ?? 0) == projectId) {
          prj = p;
          break;
        }
      }
      prj ??= widget.preselectedProject;

      Map<String, dynamic>? details;
      if (widget.projectDetails != null && (int.tryParse(widget.projectDetails!['project_id']?.toString() ?? '') ?? 0) == projectId) {
        details = widget.projectDetails;
      } else {
        final res = await ApiClient.get(Uri.parse('$_apiHost/api/projects/$projectId'));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          if (data['success'] == true && data['data'] != null) {
            details = data['data'];
          }
        }
      }

      final prjDeptId = int.tryParse(details?['department_id']?.toString() ?? prj?['department_id']?.toString() ?? '');
      int? matchedDeptId;
      if (prjDeptId != null) {
        for (final d in _departments) {
          if ((int.tryParse(d['department_id']?.toString() ?? '') ?? 0) == prjDeptId) {
            matchedDeptId = prjDeptId;
            break;
          }
        }
      }

      final List<dynamic> projectWorkers = [];
      final Set<int> addedIds = {};

      final managerId = int.tryParse(details?['head_user_id']?.toString() ?? prj?['head_user_id']?.toString() ?? '');
      if (managerId != null && managerId > 0) {
        dynamic managerEmp;
        for (final e in widget.employees) {
          if ((int.tryParse(e['employee_id']?.toString() ?? '') ?? 0) == managerId) {
            managerEmp = e;
            break;
          }
        }
        managerEmp ??= {
          'employee_id': managerId,
          'full_name': details?['head_name'] ?? prj?['head_name'] ?? 'Project Manager',
          'emp_code': 'MGR',
        };
        final item = Map<String, dynamic>.from(managerEmp);
        item['role_in_project'] = 'Manager';
        projectWorkers.add(item);
        addedIds.add(managerId);
      }

      final leaderId = int.tryParse(details?['project_leader_id']?.toString() ?? prj?['project_leader_id']?.toString() ?? '');
      if (leaderId != null && leaderId > 0 && !addedIds.contains(leaderId)) {
        dynamic leaderEmp;
        for (final e in widget.employees) {
          if ((int.tryParse(e['employee_id']?.toString() ?? '') ?? 0) == leaderId) {
            leaderEmp = e;
            break;
          }
        }
        leaderEmp ??= {
          'employee_id': leaderId,
          'full_name': details?['leader_name'] ?? prj?['leader_name'] ?? 'Project Leader',
          'emp_code': 'LEAD',
        };
        final item = Map<String, dynamic>.from(leaderEmp);
        item['role_in_project'] = 'Lead';
        projectWorkers.add(item);
        addedIds.add(leaderId);
      }

      final membersList = (details?['members'] as List<dynamic>?) ?? [];
      for (final m in membersList) {
        final mId = int.tryParse(m['employee_id']?.toString() ?? '') ?? 0;
        if (mId > 0 && !addedIds.contains(mId)) {
          dynamic memberEmp;
          for (final e in widget.employees) {
            if ((int.tryParse(e['employee_id']?.toString() ?? '') ?? 0) == mId) {
              memberEmp = e;
              break;
            }
          }
          memberEmp ??= m;
          final item = Map<String, dynamic>.from(memberEmp);
          if (m['role_in_project'] != null) {
            item['role_in_project'] = m['role_in_project'];
          }
          projectWorkers.add(item);
          addedIds.add(mId);
        }
      }

      if (projectWorkers.isEmpty && prjDeptId != null) {
        final deptEmployees = widget.employees.where((e) {
          final dId = int.tryParse(e['department_id']?.toString() ?? '');
          return dId == prjDeptId;
        }).toList();
        projectWorkers.addAll(deptEmployees);
      }

      if (projectWorkers.isEmpty) {
        projectWorkers.addAll(widget.employees);
      }

      if (mounted) {
        setState(() {
          if (matchedDeptId != null) {
            _selectedDeptId = matchedDeptId;
          }
          _projectWorkers = projectWorkers;
          _availableWorkers = projectWorkers.isNotEmpty
              ? List<dynamic>.from(projectWorkers)
              : buildAssignableWorkers(_allEmployees.isNotEmpty ? _allEmployees : widget.employees);
          _isLoadingProjectMembers = false;
          _ensureValidAssignees();
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _availableWorkers = buildAssignableWorkers(_allEmployees.isNotEmpty ? _allEmployees : widget.employees);
          _isLoadingProjectMembers = false;
          _ensureValidAssignees();
        });
      }
    }
  }

  void _ensureValidAssignees() {
    if (!_canAssignOthers && _currentEmployeeId != null) {
      _selectedAssigneeIds.clear();
      _selectedAssigneeIds.add(_currentEmployeeId!);
      return;
    }

    if (isEdit) {
      if (_selectedAssigneeIds.isEmpty && _availableWorkers.isNotEmpty) {
        final firstId = int.tryParse(_availableWorkers.first['employee_id']?.toString() ?? '');
        if (firstId != null) _selectedAssigneeIds.add(firstId);
      }
      return;
    }

    final valid = _selectedAssigneeIds.where((id) {
      return _availableWorkers.any((w) => (int.tryParse(w['employee_id']?.toString() ?? '') ?? 0) == id);
    }).toList();

    if (valid.isNotEmpty) {
      _selectedAssigneeIds.clear();
      _selectedAssigneeIds.addAll(valid);
    } else if (_availableWorkers.isNotEmpty) {
      _selectedAssigneeIds.clear();
      final firstId = int.tryParse(_availableWorkers.first['employee_id']?.toString() ?? '');
      if (firstId != null) _selectedAssigneeIds.add(firstId);
    } else {
      _selectedAssigneeIds.clear();
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _tagsCtrl.dispose();
    for (final c in _subtaskCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _fetchDepartments() async {
    try {
      final res = await ApiClient.get(Uri.parse('$_apiHost/api/hr/departments'));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['data'] != null) {
          setState(() {
            _departments = data['data'];
            if (_departments.isNotEmpty && _selectedDeptId == null) {
              _selectedDeptId = _departments[0]['department_id'];
            }
            _isLoadingDepts = false;
          });
          return;
        }
      }
    } catch (_) {}
    setState(() {
      _departments = [
        {'department_id': 1, 'department_name': 'Engineering'},
        {'department_id': 2, 'department_name': 'Design'},
        {'department_id': 3, 'department_name': 'Product'},
        {'department_id': 4, 'department_name': 'Operations'},
      ];
      _selectedDeptId = 1;
      _isLoadingDepts = false;
    });
  }

  String _formatDate(DateTime d) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }

  Future<void> _pickDate({required bool isStart}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: isStart ? _startDate : _dueDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      builder: (ctx, child) {
        final isDark = ThemeController.isDarkMode.value;
        return Theme(
          data: isDark
              ? ThemeData.dark().copyWith(
            colorScheme: const ColorScheme.dark(primary: Color(0xFF059669), onPrimary: Colors.white),
          )
              : ThemeData.light().copyWith(
            colorScheme: const ColorScheme.light(primary: Color(0xFF059669), onPrimary: Colors.white),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() {
        if (isStart) {
          _startDate = picked;
          if (_dueDate.isBefore(_startDate)) {
            _dueDate = _startDate.add(const Duration(days: 3));
          }
        } else {
          _dueDate = picked;
        }
      });
    }
  }

  Future<void> _saveTask() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedAssigneeIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select at least 1 Assignee!'), backgroundColor: Colors.redAccent),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final subtasks = _subtaskCtrls
          .map((c) => c.text.trim())
          .where((t) => t.isNotEmpty)
          .toList();

      final dueDateStr = '${_dueDate.year}-${_dueDate.month.toString().padLeft(2, '0')}-${_dueDate.day.toString().padLeft(2, '0')}';

      if (isEdit) {
        final res = await ApiClient.put(
          Uri.parse('$_apiHost/api/tasks/${widget.task!['task_id']}'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'assigned_to': _selectedAssigneeIds.first,
            'assignees': _selectedAssigneeIds,
            'project_id': _selectedProjectId,
            'title': _titleCtrl.text.trim(),
            'description': _descCtrl.text.trim(),
            'priority': _selectedPriority,
            'status': _selectedStatus,
            'due_date': dueDateStr,
            'reviewers': _selectedReviewerIds,
            'subtasks': subtasks,
          }),
        );

        if (res.statusCode == 200) {
          if (mounted) {
            final messenger = ScaffoldMessenger.maybeOf(context);
            Navigator.pop(context, true);
            widget.onTaskSaved?.call();
            messenger?.showSnackBar(
              const SnackBar(
                content: Text('Task updated successfully!'),
                backgroundColor: Color(0xFF10B981),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        } else {
          final err = jsonDecode(res.body);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(err['message'] ?? 'Failed to update task'), backgroundColor: Colors.redAccent),
            );
          }
        }
      } else {
        final res = await ApiClient.post(
          Uri.parse('$_apiHost/api/tasks'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'assigned_to': _selectedAssigneeIds.first,
            'assignees': _selectedAssigneeIds,
            'project_id': _selectedProjectId,
            'title': _titleCtrl.text.trim(),
            'description': _descCtrl.text.trim(),
            'priority': _selectedPriority,
            'status': _selectedStatus,
            'due_date': dueDateStr,
            'reviewers': _selectedReviewerIds,
            'is_private': _isPrivateTask ? 1 : 0,
            'subtasks': subtasks,
          }),
        );

        if (res.statusCode == 201 || res.statusCode == 200) {
          if (mounted) {
            final messenger = ScaffoldMessenger.maybeOf(context);
            Navigator.pop(context, true);
            widget.onTaskSaved?.call();
            messenger?.showSnackBar(
              const SnackBar(
                content: Text('Task created successfully!'),
                backgroundColor: Color(0xFF10B981),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        } else {
          final err = jsonDecode(res.body);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(err['message'] ?? 'Failed to create task'), backgroundColor: Colors.redAccent),
            );
          }
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.redAccent),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  InputDecoration _inputDecoration(String hint, IconData icon, bool isDark) {
    return InputDecoration(
      prefixIcon: Icon(icon, size: 18, color: const Color(0xFF059669)),
      hintText: hint,
      hintStyle: TextStyle(
        color: isDark ? Colors.white30 : const Color(0xFF94A3B8),
        fontSize: 13,
      ),
      filled: true,
      fillColor: isDark ? const Color(0xFF0B132B) : Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Color(0xFF059669), width: 1.6),
      ),
    );
  }

  Widget _buildLabel(String text, bool isDark) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: TextStyle(
          color: isDark ? Colors.white.withValues(alpha: 0.85) : const Color(0xFF334155),
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildPriorityChip(String value, String label, Color color) {
    final isSelected = _selectedPriority == value;
    final isDark = ThemeController.isDarkMode.value;

    return InkWell(
      onTap: () => setState(() => _selectedPriority = value),
      borderRadius: BorderRadius.circular(9),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? color.withValues(alpha: isDark ? 0.3 : 0.15)
              : (isDark ? const Color(0xFF0B132B) : Colors.white),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: isSelected ? color : (isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
            width: isSelected ? 1.8 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: isSelected ? color : Colors.grey,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? color : (isDark ? Colors.white70 : const Color(0xFF64748B)),
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                fontSize: 12.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool get _isAssignedToThisTask {
    if (!isEdit) return true; // new task being created
    if (_isSuperAdmin) return true; // Admin can always manage
    if (_currentEmployeeId == null || widget.task == null) return false;
    final assignedTo = widget.task!['assigned_to'];
    if (assignedTo != null && assignedTo.toString() == _currentEmployeeId.toString()) return true;
    final assignees = widget.task!['assignees'];
    if (assignees is List) {
      for (final a in assignees) {
        if (a is Map && a['employee_id']?.toString() == _currentEmployeeId.toString()) return true;
        if (a.toString() == _currentEmployeeId.toString()) return true;
      }
    }
    return false;
  }

  Future<void> _openSearchableProjectPicker(
    bool isDark,
    Color cardBg,
    Color textTitle,
    Color textSub,
  ) async {
    final searchCtrl = TextEditingController();
    String query = '';
    final borderColor = isDark ? Colors.white12 : const Color(0xFFCBD5E1);

    final picked = await showDialog<int?>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final q = query.trim().toLowerCase();
          final filtered = q.isEmpty
              ? widget.projects
              : widget.projects.where((p) {
                  final code = (p['project_code'] ?? '').toString().toLowerCase();
                  final name = (p['project_name'] ?? '').toString().toLowerCase();
                  return code.contains(q) || name.contains(q);
                }).toList();

          return Dialog(
            backgroundColor: cardBg,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440, maxHeight: 480),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Select Project',
                            style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.close_rounded, color: textSub),
                          onPressed: () => Navigator.pop(ctx, -1),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: searchCtrl,
                      autofocus: true,
                      onChanged: (v) => setDialogState(() => query = v),
                      style: TextStyle(color: textTitle, fontSize: 13.5),
                      decoration: _inputDecoration('Search project by code or name...', Icons.search_rounded, isDark),
                    ),
                    const SizedBox(height: 10),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          if (widget.preselectedProjectId == null &&
                              ('none general task no project'.contains(q) || q.isEmpty))
                            ListTile(
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              selected: _selectedProjectId == null,
                              selectedTileColor: const Color(0xFF10B981).withValues(alpha: 0.1),
                              leading: const Icon(Icons.bolt_rounded, color: Color(0xFF10B981), size: 19),
                              title: const Text(
                                'None (General Task / No Project)',
                                style: TextStyle(fontSize: 13, color: Color(0xFF10B981), fontWeight: FontWeight.w600),
                              ),
                              trailing: _selectedProjectId == null
                                  ? const Icon(Icons.check_rounded, color: Color(0xFF10B981), size: 18)
                                  : null,
                              onTap: () => Navigator.pop(ctx, 0),
                            ),
                          if (filtered.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 20),
                              child: Center(
                                child: Text('No projects found.', style: TextStyle(color: textSub, fontSize: 12.5)),
                              ),
                            )
                          else
                            ...filtered.map((p) {
                              final id = int.tryParse(p['project_id']?.toString() ?? '') ?? 0;
                              final isSelected = _selectedProjectId == id;
                              return ListTile(
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                selected: isSelected,
                                selectedTileColor: const Color(0xFF10B981).withValues(alpha: 0.1),
                                leading: Icon(Icons.folder_outlined, color: isSelected ? const Color(0xFF10B981) : textSub, size: 19),
                                title: Text(
                                  '${p['project_code']} - ${p['project_name']}',
                                  style: TextStyle(
                                    color: textTitle,
                                    fontSize: 13,
                                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: isSelected
                                    ? const Icon(Icons.check_rounded, color: Color(0xFF10B981), size: 18)
                                    : null,
                                onTap: () => Navigator.pop(ctx, id),
                              );
                            }),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: borderColor),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) => searchCtrl.dispose());
    if (picked == null || picked == -1 || !mounted) return;
    if (picked == 0) {
      if (widget.preselectedProjectId == null && _selectedProjectId != null) {
        setState(() => _selectedProjectId = null);
        _loadProjectContext(null);
      }
    } else if (picked != _selectedProjectId) {
      setState(() => _selectedProjectId = picked);
      _loadProjectContext(picked);
    }
  }

  Future<void> _openSearchableMultiPeoplePicker({
    required String title,
    required Color accent,
    required List<int> initialSelectedIds,
    required bool requireAtLeastOne,
    required bool isDark,
    required Color cardBg,
    required Color textTitle,
    required Color textSub,
    required ValueChanged<List<int>> onApply,
  }) async {
    final searchCtrl = TextEditingController();
    String query = '';
    final tempSelected = List<int>.from(initialSelectedIds);

    final applied = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final q = query.trim().toLowerCase();
          final filtered = q.isEmpty
              ? _availableWorkers
              : _availableWorkers.where((e) {
                  final name = (e['full_name'] ?? '').toString().toLowerCase();
                  final code = (e['emp_code'] ?? '').toString().toLowerCase();
                  final dept = (e['department_name'] ?? '').toString().toLowerCase();
                  return name.contains(q) || code.contains(q) || dept.contains(q);
                }).toList();

          return Dialog(
            backgroundColor: cardBg,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440, maxHeight: 520),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '$title (${tempSelected.length})',
                            style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.close_rounded, color: textSub),
                          onPressed: () => Navigator.pop(ctx, false),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: searchCtrl,
                      autofocus: true,
                      onChanged: (v) => setDialogState(() => query = v),
                      style: TextStyle(color: textTitle, fontSize: 13.5),
                      decoration: _inputDecoration('Search by name, code or department...', Icons.search_rounded, isDark),
                    ),
                    const SizedBox(height: 10),
                    Flexible(
                      child: filtered.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(vertical: 24),
                              child: Text('No matching members found.', style: TextStyle(color: textSub, fontSize: 12.5)),
                            )
                          : ListView.builder(
                              shrinkWrap: true,
                              itemCount: filtered.length,
                              itemBuilder: (_, index) {
                                final e = filtered[index];
                                final empId = int.tryParse(e['employee_id'].toString()) ?? 0;
                                final isSelected = tempSelected.contains(empId);
                                final dept = (e['department_name'] ?? '').toString().trim();
                                return ListTile(
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  selected: isSelected,
                                  selectedTileColor: accent.withValues(alpha: 0.08),
                                  leading: Icon(
                                    isSelected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                                    color: isSelected ? accent : textSub,
                                    size: 20,
                                  ),
                                  title: Text(
                                    dept.isNotEmpty
                                        ? '${e['full_name']} (${e['emp_code'] ?? 'EMP'}) • $dept'
                                        : '${e['full_name']} (${e['emp_code'] ?? 'EMP'})',
                                    style: TextStyle(
                                      color: textTitle,
                                      fontSize: 13,
                                      fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: e['role_in_project'] != null
                                      ? Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: accent.withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            e['role_in_project'].toString(),
                                            style: TextStyle(fontSize: 10, color: accent, fontWeight: FontWeight.bold),
                                          ),
                                        )
                                      : null,
                                  onTap: () {
                                    setDialogState(() {
                                      if (isSelected) {
                                        if (!requireAtLeastOne || tempSelected.length > 1) {
                                          tempSelected.remove(empId);
                                        }
                                      } else {
                                        tempSelected.add(empId);
                                      }
                                    });
                                  },
                                );
                              },
                            ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: Text('Cancel', style: TextStyle(color: textSub)),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: accent,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          child: const Text('Done'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) => searchCtrl.dispose());
    if (applied == true && mounted) {
      onApply(tempSelected);
    }
  }

  Widget _buildStatusChip(String value, String label, Color color) {
    final isSelected = _selectedStatus.toUpperCase() == value.toUpperCase();
    final isDark = ThemeController.isDarkMode.value;
    final canChange = _isAssignedToThisTask;

    return Tooltip(
      message: canChange ? 'Select status' : 'Only assigned employee can modify task status',
      child: InkWell(
        onTap: canChange ? () => setState(() => _selectedStatus = value) : null,
        borderRadius: BorderRadius.circular(9),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: isSelected
                ? color.withValues(alpha: isDark ? 0.3 : 0.15)
                : (isDark ? const Color(0xFF0B132B) : Colors.white),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: isSelected ? color : (isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
              width: isSelected ? 1.8 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: isSelected ? color : (canChange ? Colors.grey : Colors.grey.withValues(alpha: 0.4)),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color: isSelected ? color : (canChange ? (isDark ? Colors.white70 : const Color(0xFF475569)) : Colors.grey),
                  fontSize: 12.5,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                ),
              ),
              if (!canChange) ...[
                const SizedBox(width: 5),
                Icon(Icons.lock_outline_rounded, size: 12, color: Colors.grey.withValues(alpha: 0.7)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResponsiveRow({required bool isMobile, required Widget first, required Widget second}) {
    if (isMobile) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          first,
          const SizedBox(height: 14),
          second,
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: first),
        const SizedBox(width: 16),
        Expanded(child: second),
      ],
    );
  }

  Widget _buildCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required bool isDark,
    required Color cardBg,
    required Color borderColor,
    required Color textTitle,
    required Color textSub,
    required List<Widget> children,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF064E3B).withValues(alpha: 0.3) : const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: isDark ? const Color(0xFF059669) : const Color(0xFFA7F3D0)),
                  ),
                  child: Icon(icon, color: const Color(0xFF059669), size: 19),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(color: textTitle, fontSize: 14.5, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(color: textSub, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: isDark ? Colors.white10 : const Color(0xFFF1F5F9)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(Color textTitle, Color textSub, Color borderColor, bool isDark, bool isMobile) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isMobile ? 14 : 20,
        vertical: isMobile ? 10 : 12,
      ),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        border: Border(bottom: BorderSide(color: borderColor)),
      ),
      child: Row(
        children: [
          if (!widget.isDrawer) ...[
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: Icon(Icons.arrow_back, color: isDark ? Colors.white70 : const Color(0xFF334155), size: 20),
              tooltip: 'Back',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  isEdit ? 'Edit Task Deliverable' : 'Create New Task',
                  style: TextStyle(
                    color: textTitle,
                    fontSize: isMobile ? 16 : 18,
                    fontWeight: FontWeight.bold,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  isEdit
                      ? 'Task #${widget.task?['task_id']} • Update deliverables, priority & deadline'
                      : 'Define requirements, assign team owner, priority & checklist',
                  style: TextStyle(color: textSub, fontSize: isMobile ? 11 : 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (widget.isDrawer)
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: Icon(Icons.close_rounded, color: isDark ? Colors.white70 : const Color(0xFF334155), size: 22),
              tooltip: 'Close',
            )
          else ...[
            if (!isMobile) ...[
              OutlinedButton(
                onPressed: () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  side: BorderSide(color: borderColor),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                child: Text('Cancel', style: TextStyle(color: textSub, fontSize: 13)),
              ),
              const SizedBox(width: 10),
            ],
            ElevatedButton.icon(
              onPressed: _isSaving ? null : _saveTask,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF059669),
                foregroundColor: Colors.white,
                padding: EdgeInsets.symmetric(
                  horizontal: isMobile ? 14 : 20,
                  vertical: isMobile ? 8 : 10,
                ),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                elevation: 1,
              ),
              icon: _isSaving
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.check_circle_outline, size: 16),
              label: Text(
                _isSaving ? 'Saving...' : (isEdit ? (isMobile ? 'Save' : 'Save Changes') : (isMobile ? 'Create' : 'Create Task')),
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: isMobile ? 12 : 13),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeController.isDarkMode.value;
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobile = screenWidth < 700;
    final isCompact = isMobile || widget.isDrawer;

    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? Colors.white60 : const Color(0xFF64748B);

    final Widget mainContent = SafeArea(
      child: Column(
        children: [
          // 1. TOP HEADER (Botanical ERP Theme)
          _buildHeader(textTitle, textSub, cardBorder, isDark, isCompact),

          // 2. FORM CONTENT
          Expanded(
            child: Form(
              key: _formKey,
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: isCompact ? 14 : 24,
                  vertical: isCompact ? 14 : 20,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 960),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // CARD 1: Task Scope & Identification
                        _buildCard(
                          title: 'Task Scope & Deliverable Details',
                          subtitle: 'Task title, technical description, project link and department',
                          icon: Icons.assignment_outlined,
                          isDark: isDark,
                          cardBg: cardBg,
                          borderColor: cardBorder,
                          textTitle: textTitle,
                          textSub: textSub,
                          children: [
                            // Task Title
                            _buildLabel('Task Title *', isDark),
                            TextFormField(
                              controller: _titleCtrl,
                              style: TextStyle(color: textTitle, fontSize: 13.5, fontWeight: FontWeight.w600),
                              decoration: _inputDecoration('e.g. Implement OAuth Flow, Firmware Flash', Icons.title_rounded, isDark),
                              validator: (v) => v!.trim().isEmpty ? 'Task title is required' : null,
                            ),
                            const SizedBox(height: 14),

                            // Description / Specs
                            _buildLabel('Technical Description / Acceptance Criteria', isDark),
                            TextFormField(
                              controller: _descCtrl,
                              minLines: 3,
                              maxLines: 5,
                              style: TextStyle(color: textTitle, fontSize: 13),
                              decoration: _inputDecoration('Enter detailed requirements, steps or reference notes...', Icons.notes_rounded, isDark),
                            ),
                            const SizedBox(height: 14),

                            // Project (Searchable)
                            _buildLabel(
                              widget.preselectedProjectId != null ? 'Project *' : 'Project (Optional)',
                              isDark,
                            ),
                            Builder(
                              builder: (context) {
                                final effectiveId = (_selectedProjectId != null &&
                                        widget.projects.any((p) => p['project_id'] == _selectedProjectId))
                                    ? _selectedProjectId
                                    : (widget.preselectedProjectId != null &&
                                            widget.projects.any((p) => p['project_id'] == widget.preselectedProjectId)
                                        ? widget.preselectedProjectId
                                        : null);
                                final selectedPrj = effectiveId == null
                                    ? null
                                    : widget.projects.firstWhere(
                                        (p) => p['project_id'] == effectiveId,
                                        orElse: () => null,
                                      );
                                final labelText = selectedPrj != null
                                    ? '${selectedPrj['project_code']} - ${selectedPrj['project_name']}'
                                    : 'None (General Task / No Project)';
                                final canChange = widget.preselectedProjectId == null;

                                return InkWell(
                                  onTap: canChange
                                      ? () => _openSearchableProjectPicker(isDark, cardBg, textTitle, textSub)
                                      : null,
                                  borderRadius: BorderRadius.circular(10),
                                  child: InputDecorator(
                                    decoration: _inputDecoration('Project', Icons.folder_open_outlined, isDark),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            labelText,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              color: selectedPrj != null ? textTitle : const Color(0xFF10B981),
                                              fontWeight: selectedPrj != null ? FontWeight.normal : FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        if (canChange)
                                          Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: textSub),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),

                        // CARD 2: Assignee, Priority & Schedule
                        _buildCard(
                          title: 'Assignee, Priority & Schedule',
                          subtitle: 'Assigned by, task owner, priority, timeline and reviewers',
                          icon: Icons.tune_rounded,
                          isDark: isDark,
                          cardBg: cardBg,
                          borderColor: cardBorder,
                          textTitle: textTitle,
                          textSub: textSub,
                          children: [
                            // Row: Multi-Worker Assignee & Assigned By
                            _buildResponsiveRow(
                              isMobile: isCompact,
                              first: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      _buildLabel('Assigned Workers (${_selectedAssigneeIds.length}) *', isDark),
                                      if (!_canAssignOthers) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Colors.blue.withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.lock_rounded, size: 10, color: Colors.blue),
                                              SizedBox(width: 4),
                                              Text(
                                                'Self Personal Task',
                                                style: TextStyle(color: Colors.blue, fontSize: 10, fontWeight: FontWeight.bold),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ] else if (_selectedProjectId != null) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF10B981).withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: const Text(
                                            'Project Team',
                                            style: TextStyle(color: Color(0xFF10B981), fontSize: 10, fontWeight: FontWeight.bold),
                                          ),
                                        ),
                                      ],
                                      const Spacer(),
                                      if (_isLoadingProjectMembers)
                                        const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF10B981)),
                                        )
                                      else if (_canAssignOthers && _availableWorkers.isNotEmpty)
                                        InkWell(
                                          onTap: () => _openSearchableMultiPeoplePicker(
                                            title: 'Select Workers',
                                            accent: const Color(0xFF10B981),
                                            initialSelectedIds: _selectedAssigneeIds,
                                            requireAtLeastOne: true,
                                            isDark: isDark,
                                            cardBg: cardBg,
                                            textTitle: textTitle,
                                            textSub: textSub,
                                            onApply: (ids) => setState(() {
                                              _selectedAssigneeIds
                                                ..clear()
                                                ..addAll(ids);
                                            }),
                                          ),
                                          borderRadius: BorderRadius.circular(8),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF10B981).withValues(alpha: 0.12),
                                              borderRadius: BorderRadius.circular(8),
                                              border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.3)),
                                            ),
                                            child: const Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(Icons.person_add_alt_1_rounded, size: 14, color: Color(0xFF10B981)),
                                                SizedBox(width: 4),
                                                Text('+ Add Worker', style: TextStyle(color: Color(0xFF10B981), fontSize: 11.5, fontWeight: FontWeight.bold)),
                                              ],
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  if (_selectedAssigneeIds.isEmpty)
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                      decoration: BoxDecoration(
                                        color: isDark ? const Color(0xFF0B132B) : Colors.white,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(color: isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(Icons.info_outline_rounded, size: 16, color: textSub),
                                          const SizedBox(width: 8),
                                          Text('Tap "+ Add Worker" to assign staff', style: TextStyle(color: textSub, fontSize: 12)),
                                        ],
                                      ),
                                    )
                                  else
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: _selectedAssigneeIds.map((empId) {
                                        final emp = _availableWorkers.firstWhere(
                                          (e) => (int.tryParse(e['employee_id'].toString()) ?? 0) == empId,
                                          orElse: () => widget.employees.firstWhere(
                                            (e) => (int.tryParse(e['employee_id'].toString()) ?? 0) == empId,
                                            orElse: () => {'full_name': 'Worker #$empId', 'emp_code': 'EMP'},
                                          ),
                                        );
                                        final name = (emp['full_name'] ?? 'Worker').toString();
                                        return Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFECFDF5),
                                            borderRadius: BorderRadius.circular(10),
                                            border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.4)),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              CircleAvatar(
                                                radius: 10,
                                                backgroundColor: const Color(0xFF10B981),
                                                child: Text(
                                                  name.isNotEmpty ? name[0].toUpperCase() : 'W',
                                                  style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.bold),
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                '$name (${emp['emp_code'] ?? 'EMP'})',
                                                style: TextStyle(color: textTitle, fontSize: 12, fontWeight: FontWeight.w600),
                                              ),
                                              if (_canAssignOthers && _selectedAssigneeIds.length > 1) ...[
                                                const SizedBox(width: 6),
                                                InkWell(
                                                  onTap: () {
                                                    setState(() => _selectedAssigneeIds.remove(empId));
                                                  },
                                                  borderRadius: BorderRadius.circular(8),
                                                  child: Icon(Icons.close_rounded, size: 14, color: textSub),
                                                ),
                                              ],
                                            ],
                                          ),
                                        );
                                      }).toList(),
                                    ),
                                ],
                              ),
                              second: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    height: 26,
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: _buildLabel('Assigned By', isDark),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                    decoration: BoxDecoration(
                                      color: isDark ? const Color(0xFF0B132B) : Colors.white,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
                                    ),
                                    child: Row(
                                      children: [
                                        CircleAvatar(
                                          radius: 12,
                                          backgroundColor: const Color(0xFF2563EB).withValues(alpha: 0.15),
                                          child: const Icon(Icons.person_rounded, size: 14, color: Color(0xFF2563EB)),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            _assignedByName.isNotEmpty
                                                ? _assignedByName
                                                : (isEdit ? 'Not recorded' : 'You'),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(color: textTitle, fontSize: 12.5, fontWeight: FontWeight.w600),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            // Status Chips (Integrated from Quick Edit Modal)
                            _buildLabel('Current Status', isDark),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _buildStatusChip('TODO', 'To Do', const Color(0xFF3B82F6)),
                                _buildStatusChip('IN_PROGRESS', 'In Progress', const Color(0xFFF59E0B)),
                                _buildStatusChip('REVIEW', 'For Review', const Color(0xFF8B5CF6)),
                                _buildStatusChip('DONE', 'Done / Completed', const Color(0xFF10B981)),
                              ],
                            ),
                            if (_selectedReviewerIds.isNotEmpty) ...[
                              const SizedBox(height: 5),
                              Row(
                                children: [
                                  const Icon(Icons.fact_check_rounded, size: 12, color: Color(0xFF8B5CF6)),
                                  const SizedBox(width: 5),
                                  Expanded(
                                    child: Text(
                                      'Completion needs approval from the selected reviewer(s)',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: isDark ? Colors.purple[200] : Colors.purple[800],
                                        fontStyle: FontStyle.italic,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            if (isEdit && !_isAssignedToThisTask) ...[
                              const SizedBox(height: 5),
                              Row(
                                children: [
                                  Icon(Icons.info_outline_rounded, size: 12, color: isDark ? Colors.amber[300] : Colors.amber[800]),
                                  const SizedBox(width: 5),
                                  Text(
                                    'Only assigned employee can modify task status',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: isDark ? Colors.amber[300] : Colors.amber[800],
                                      fontStyle: FontStyle.italic,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 16),
                            _buildLabel('For Review / Go to (${_selectedReviewerIds.length})', isDark),
                            Row(
                              children: [
                                if (_canAssignOthers && _availableWorkers.isNotEmpty)
                                  InkWell(
                                    onTap: () => _openSearchableMultiPeoplePicker(
                                      title: 'Select Reviewers',
                                      accent: const Color(0xFF8B5CF6),
                                      initialSelectedIds: _selectedReviewerIds,
                                      requireAtLeastOne: false,
                                      isDark: isDark,
                                      cardBg: cardBg,
                                      textTitle: textTitle,
                                      textSub: textSub,
                                      onApply: (ids) => setState(() {
                                        _selectedReviewerIds
                                          ..clear()
                                          ..addAll(ids);
                                      }),
                                    ),
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF8B5CF6).withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: const Color(0xFF8B5CF6).withValues(alpha: 0.3)),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.fact_check_rounded, size: 14, color: Color(0xFF8B5CF6)),
                                          SizedBox(width: 4),
                                          Text('+ Add Reviewer', style: TextStyle(color: Color(0xFF8B5CF6), fontSize: 11.5, fontWeight: FontWeight.bold)),
                                        ],
                                      ),
                                    ),
                                  ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _selectedReviewerIds.isEmpty
                                        ? 'Optional — choose one or more people to approve this task'
                                        : 'Task stays in review until they approve',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: textSub, fontSize: 11.5),
                                  ),
                                ),
                              ],
                            ),
                            if (_selectedReviewerIds.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: _selectedReviewerIds.map((empId) {
                                  final emp = _availableWorkers.firstWhere(
                                    (e) => (int.tryParse(e['employee_id'].toString()) ?? 0) == empId,
                                    orElse: () => widget.employees.firstWhere(
                                      (e) => (int.tryParse(e['employee_id'].toString()) ?? 0) == empId,
                                      orElse: () => {'full_name': 'Reviewer #$empId', 'emp_code': 'EMP'},
                                    ),
                                  );
                                  final name = (emp['full_name'] ?? 'Reviewer').toString();
                                  return Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF8B5CF6).withValues(alpha: 0.10),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: const Color(0xFF8B5CF6).withValues(alpha: 0.4)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        CircleAvatar(
                                          radius: 10,
                                          backgroundColor: const Color(0xFF8B5CF6),
                                          child: Text(
                                            name.isNotEmpty ? name[0].toUpperCase() : 'R',
                                            style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.bold),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          '$name (${emp['emp_code'] ?? 'EMP'})',
                                          style: TextStyle(color: textTitle, fontSize: 12, fontWeight: FontWeight.w600),
                                        ),
                                        const SizedBox(width: 6),
                                        InkWell(
                                          onTap: () => setState(() => _selectedReviewerIds.remove(empId)),
                                          borderRadius: BorderRadius.circular(8),
                                          child: Icon(Icons.close_rounded, size: 14, color: textSub),
                                        ),
                                      ],
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                            const SizedBox(height: 16),

                            // Priority Chips
                            _buildLabel('Priority Level', isDark),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _buildPriorityChip('LOW', 'Low', const Color(0xFF10B981)),
                                _buildPriorityChip('MEDIUM', 'Medium', const Color(0xFFF59E0B)),
                                _buildPriorityChip('HIGH', 'High', const Color(0xFFF97316)),
                                _buildPriorityChip('URGENT', 'Urgent', const Color(0xFFEF4444)),
                              ],
                            ),
                            const SizedBox(height: 16),

                            // Row: Start Date & Due Date
                            _buildResponsiveRow(
                              isMobile: isCompact,
                              first: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildLabel('Start Date *', isDark),
                                  InkWell(
                                    onTap: () => _pickDate(isStart: true),
                                    borderRadius: BorderRadius.circular(10),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                                      decoration: BoxDecoration(
                                        color: isDark ? const Color(0xFF0B132B) : Colors.white,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(color: isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(Icons.play_circle_outline_rounded, color: Color(0xFF3B82F6), size: 18),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              _formatDate(_startDate),
                                              style: TextStyle(color: textTitle, fontSize: 13, fontWeight: FontWeight.w600),
                                            ),
                                          ),
                                          Icon(Icons.calendar_month_outlined, size: 16, color: textSub),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              second: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildLabel('Target Due Date *', isDark),
                                  InkWell(
                                    onTap: () => _pickDate(isStart: false),
                                    borderRadius: BorderRadius.circular(10),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                                      decoration: BoxDecoration(
                                        color: isDark ? const Color(0xFF0B132B) : Colors.white,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(color: isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(Icons.calendar_today_outlined, color: Color(0xFFEF4444), size: 17),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              _formatDate(_dueDate),
                                              style: TextStyle(color: textTitle, fontSize: 13, fontWeight: FontWeight.w600),
                                            ),
                                          ),
                                          Icon(Icons.calendar_month_outlined, size: 16, color: textSub),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),

                        // CARD 3: Checklist & Action Items
                        _buildCard(
                          title: 'Checklist / Subtasks (Optional)',
                          subtitle: 'Break down deliverable into verifiable action items',
                          icon: Icons.checklist_rounded,
                          isDark: isDark,
                          cardBg: cardBg,
                          borderColor: cardBorder,
                          textTitle: textTitle,
                        textSub: textSub,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text('Action Items (${_subtaskCtrls.length})', style: TextStyle(color: textSub, fontSize: 12)),
                                TextButton.icon(
                                  onPressed: () {
                                    setState(() {
                                      _subtaskCtrls.add(TextEditingController());
                                    });
                                  },
                                  icon: const Icon(Icons.add, size: 16, color: Color(0xFF059669)),
                                  label: const Text('Add Step', style: TextStyle(color: Color(0xFF059669), fontWeight: FontWeight.bold, fontSize: 12.5)),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            for (int i = 0; i < _subtaskCtrls.length; i++)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 22,
                                      height: 22,
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF059669).withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Center(
                                        child: Text(
                                          '${i + 1}',
                                          style: const TextStyle(color: Color(0xFF059669), fontSize: 11, fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: TextFormField(
                                        controller: _subtaskCtrls[i],
                                        style: TextStyle(color: textTitle, fontSize: 13),
                                        decoration: InputDecoration(
                                          hintText: 'Item ${i + 1}: e.g. Flash bootloader, run hardware bench test...',
                                          hintStyle: TextStyle(color: isDark ? Colors.white24 : const Color(0xFF94A3B8), fontSize: 12.5),
                                          filled: true,
                                          fillColor: isDark ? const Color(0xFF0B132B) : Colors.white,
                                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                          border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(10),
                                            borderSide: BorderSide(color: isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
                                          ),
                                          enabledBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(10),
                                            borderSide: BorderSide(color: isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
                                          ),
                                          focusedBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(10),
                                            borderSide: const BorderSide(color: Color(0xFF059669), width: 1.4),
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (_subtaskCtrls.length > 1) ...[
                                      const SizedBox(width: 6),
                                      IconButton(
                                        icon: const Icon(Icons.close, size: 18, color: Colors.redAccent),
                                        tooltip: 'Remove',
                                        onPressed: () {
                                          setState(() {
                                            _subtaskCtrls.removeAt(i);
                                          });
                                        },
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 36),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),

          // 3. COMPACT / DRAWER BOTTOM ACTION BAR
          if (isCompact)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF0F172A) : Colors.white,
                border: Border(top: BorderSide(color: cardBorder)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        side: BorderSide(color: cardBorder),
                      ),
                      onPressed: () => Navigator.pop(context),
                      child: Text('Cancel', style: TextStyle(color: textSub, fontWeight: FontWeight.w600)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF059669),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        elevation: 1,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: _isSaving ? null : _saveTask,
                      icon: _isSaving
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                          : const Icon(Icons.check_circle_outline, size: 16),
                      label: Text(
                        _isSaving ? 'Saving...' : (isEdit ? 'Save Changes' : 'Create Task'),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );

    if (widget.isDrawer) {
      return Material(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
        child: mainContent,
      );
    }

    if (isMobile) {
      return Scaffold(
        backgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
        body: mainContent,
      );
    }

    return Scaffold(
      backgroundColor: isDark ? null : const Color(0xFFF1F5F9),
      body: isDark
          ? BotanicalBackground(
              cleanDesktop: MediaQuery.sizeOf(context).width >= 900,
              showThemeToggle: false,
              child: mainContent,
            )
          : mainContent,
    );
  }
}
