import 'dart:convert';
import 'dart:ui';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/theme/theme_controller.dart';
import '../../core/network/api_client.dart';
import 'task_details_screen.dart';
import 'project_edit_screen.dart';
import 'task_form_screen.dart';
import 'widgets/projects_tasks_board.dart';
import '../../core/network/session_manager.dart';
import '../../core/theme/enterprise_theme.dart';
import '../../core/utils/task_status_flow.dart';

/// Desktop-only Projects / General Tasks switcher visibility.
///
/// Managers and Employees already have both views in the sidebar, so they do
/// not need the duplicate tabs inside the screen. Admin/Super Admin keep the
/// original switcher.
bool shouldShowDesktopViewSwitcher(String role) {
  final normalized = role.trim().toLowerCase();
  return normalized == 'super admin' || normalized == 'admin';
}

/// Query params for `GET /api/tasks`.
///
/// A Projects module manager must not be narrowed to their own employee id;
/// otherwise the manager only sees self-assigned work. The backend already
/// hides other employees' private (`is_private = 1`) general tasks, so no
/// params is the safest "all visible tasks" request for that role.
List<String> buildTaskQueryParams({
  required String role,
  required Map<String, bool> permissions,
  int? employeeId,
  Object? userId,
}) {
  if (AppNavResolver.isProjectsModuleManager(role, permissions) ||
      (permissions['tasks_view_all_general'] ?? false)) {
    return const <String>[];
  }

  final params = <String>[];
  if (role != 'Super Admin') {
    if (employeeId != null) params.add('employee_id=$employeeId');
    if (userId != null) params.add('user_id=$userId');
  }
  params.add('role=$role');
  return params;
}

/// Builds query parameters for `/api/projects`.
///
/// A Projects module manager or user with project management permissions
/// (`projects_create` / `projects_edit`) must see all company projects
/// rather than only projects they are individually assigned to.
List<String> buildProjectQueryParams({
  required String role,
  required Map<String, bool> permissions,
  int? employeeId,
  Object? userId,
}) {
  if (AppNavResolver.isProjectsModuleManager(role, permissions) ||
      (permissions['projects_view_all'] ?? false) ||
      (permissions['projects_create'] ?? false) ||
      (permissions['projects_edit'] ?? false)) {
    return const <String>[];
  }

  final params = <String>[];
  if (role != 'Super Admin') {
    if (employeeId != null) params.add('employee_id=$employeeId');
    if (userId != null) params.add('user_id=$userId');
  }
  params.add('role=$role');
  return params;
}

class ProjectTasksScreen extends StatefulWidget {
  const ProjectTasksScreen({super.key, this.initialTopView = 0});

  /// 0 = Projects Hub, 1 = General Tasks board. Used by the permission-aware
  /// sidebar to open the General Tasks tab directly.
  final int initialTopView;

  @override
  State<ProjectTasksScreen> createState() => _ProjectTasksScreenState();
}

class _ProjectTasksScreenState extends State<ProjectTasksScreen> with SingleTickerProviderStateMixin {
  static String get _apiHost => ApiClient.apiHost;

  // Main view mode: 0 = Projects Hub, 1 = General Tasks (Kanban)
  int _activeTopView = 0;

  List<dynamic> _projects = [];
  List<dynamic> _allTasks = [];
  List<dynamic> _employees = [];
  List<dynamic> _departments = [];
  bool _isLoading = true;
  int? _currentEmployeeId;
  String _currentUserRole = '';
  bool _canCreateProject = true;
  bool _canEditProject = true;
  bool _canDeleteProject = true;
  bool _canCreateTask = true;
  bool _canEditTask = true;
  bool _canDeleteTask = true;
  bool _canViewAllGeneralTasks = true;

  // Projects View: Project, Member & Search Filters
  String _selectedDeptFilter = 'ALL';
  int? _selectedProjectFilterId;
  int? _selectedMemberFilterId;
  String _projectSearchQuery = '';
  final TextEditingController _projectSearchController = TextEditingController();
  final ScrollController _deptScrollController = ScrollController();


  // Selected Project (Detailed Workspace)
  Map<String, dynamic>? _selectedProject;
  Map<String, dynamic>? _projectDetails;
  bool _isLoadingDetails = false;

  late TabController _tabController;

  // Search & Status Filter (Screenshot 3 style)
  String _taskSearchQuery = '';
  String _selectedStatusFilter = 'ALL'; // 'ALL', 'TODO', 'IN_PROGRESS', 'REVIEW', 'DONE'
  final TextEditingController _taskSearchController = TextEditingController();

  // General Tasks Board: Search, filters & sorting
  String _genTaskSearchQuery = '';
  final TextEditingController _genTaskSearchController = TextEditingController();
  String _genPriorityFilter = 'ALL';
  String _genAssigneeFilter = 'ALL';
  String _genSortOption = 'SMART'; // SMART, DUE_DATE, PRIORITY, NEWEST
  bool _genOnlyOverdue = false;
  bool _genShowDeactivated = false;
  String _genViewMode = 'KANBAN'; // 'KANBAN' or 'LIST'
  String _genMobileColumnTab = 'TODO'; // 'TODO', 'IN_PROGRESS', 'DONE'

  @override
  void initState() {
    super.initState();
    _activeTopView = (widget.initialTopView >= 0 && widget.initialTopView <= 2)
        ? widget.initialTopView
        : 0;
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _loadUserPermissions(); // 🟢 Yahan permissions load karein
  }

  @override
  void didUpdateWidget(covariant ProjectTasksScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTopView != widget.initialTopView) {
      setState(() {
        _activeTopView =
            (widget.initialTopView >= 0 && widget.initialTopView <= 2)
                ? widget.initialTopView
                : 0;
        _selectedProject = null;
      });
    }
  }

  Future<void> _loadUserPermissions() async {
    final session = await SessionManager.getUserSession();
    final role = session['role'] as String? ?? '';
    int? empId = session['employeeId'] as int?;
    final userId = session['userId'] as int?;

    final isSuperAdmin = role == 'Super Admin' || role == 'admin';

    // If empId is null and not super admin, try to resolve from backend
    if (empId == null && !isSuperAdmin && userId != null) {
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
              empId = match['employee_id'] as int;
              final prefs = await SharedPreferences.getInstance();
              await prefs.setInt(SessionManager.keyEmployeeId, empId);
            }
          }
        }
      } catch (_) {}
    }

    // Permissions check
    final canCreatePrj = isSuperAdmin || await SessionManager.hasPermission('projects_create');
    final canEditPrj = isSuperAdmin || await SessionManager.hasPermission('projects_edit');
    final canDeletePrj = isSuperAdmin || await SessionManager.hasPermission('projects_delete');

    final canAssignTsk = isSuperAdmin || await SessionManager.hasPermission('tasks_create_assign');
    final canCreateTsk = isSuperAdmin ||
        canAssignTsk ||
        await SessionManager.hasPermission('tasks_create_self');
    final canEditTsk = isSuperAdmin || await SessionManager.hasPermission('tasks_edit');
    final canDeleteTsk = isSuperAdmin || await SessionManager.hasPermission('tasks_delete');
    final allPerms = await SessionManager.getPermissions();
    final canViewAllGeneralTsk = isSuperAdmin ||
        (allPerms['tasks_view_all_general'] ?? false) ||
        AppNavResolver.isProjectsModuleManager(role, allPerms);

    if (mounted) {
      setState(() {
        _currentUserRole = role;
        _currentEmployeeId = empId;
        _canCreateProject = canCreatePrj;
        _canEditProject = canEditPrj;
        _canDeleteProject = canDeletePrj;
        _canCreateTask = canCreateTsk;
        _canEditTask = canEditTsk;
        _canDeleteTask = canDeleteTsk;
        _canViewAllGeneralTasks = canViewAllGeneralTsk;
        _selectedStatusFilter = _defaultMyTasksFilter ? 'MY_TASKS' : 'ALL';
      });
      _refreshAll();
    }
  }
  @override
  void dispose() {
    _tabController.dispose();
    _taskSearchController.dispose();
    _genTaskSearchController.dispose();
    _projectSearchController.dispose();
    _deptScrollController.dispose();
    super.dispose();
  }

  Future<void> _refreshAll() async {
    setState(() => _isLoading = true);
    await Future.wait([
      _fetchProjects(),
      _fetchAllTasks(),
      _fetchEmployees(),
      _fetchDepartments(),
    ]);
    if (!mounted) return;
    setState(() => _isLoading = false);
  }

  // 1. PROJECTS MANGWANA
  Future<void> _fetchProjects() async {
    try {
      String url = '$_apiHost/api/projects';
      final session = await SessionManager.getUserSession();
      final userId = session['userId'];
      final role = _currentUserRole.isNotEmpty ? _currentUserRole : (session['role'] as String? ?? 'Employee');

      final permissions = await SessionManager.getPermissions();
      final queryParams = <String>[
        ...buildProjectQueryParams(
          role: role,
          permissions: permissions,
          employeeId: _currentEmployeeId,
          userId: userId,
        ),
        'include_inactive=1',
      ];
      if (queryParams.isNotEmpty) {
        url += '?${queryParams.join('&')}';
      }

      final res = await ApiClient.get(Uri.parse(url));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && mounted) {
          setState(() => _projects = data['data'] ?? []);
        }
      }
    } catch (_) {}
  }

  // 2. SAARE TASKS MANGWANA
  Future<void> _fetchAllTasks() async {
    try {
      String url = '$_apiHost/api/tasks';
      final session = await SessionManager.getUserSession();
      final userId = session['userId'];
      final role = _currentUserRole.isNotEmpty ? _currentUserRole : (session['role'] as String? ?? 'Employee');

      final queryParams = <String>[
        ...buildTaskQueryParams(
          role: role,
          permissions: await SessionManager.getPermissions(),
          employeeId: _currentEmployeeId,
          userId: userId,
        ),
        'include_inactive=1',
      ];
      if (queryParams.isNotEmpty) {
        url += '?${queryParams.join('&')}';
      }

      final res = await ApiClient.get(Uri.parse(url));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && mounted) {
          setState(() => _allTasks = data['data'] ?? []);
        }
      }
    } catch (_) {}
  }

  // 1.1 DEPARTMENTS MANGWANA
  Future<void> _fetchDepartments() async {
    try {
      final res = await ApiClient.get(Uri.parse('$_apiHost/api/hr/departments'));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && mounted) {
          setState(() => _departments = data['data'] ?? []);
        }
      }
    } catch (_) {}
  }

  // 1.2 DEPARTMENT FILTER LIST WITH LIVE PROJECT COUNTS
  List<Map<String, dynamic>> _getDepartmentFilterList() {
    final Map<String, Map<String, dynamic>> deptMap = {};

    // First populate from fetched departments
    for (final d in _departments) {
      final name = (d['name'] ?? d['department_name'] ?? '').toString().trim();
      final id = d['department_id']?.toString() ?? '';
      if (name.isNotEmpty) {
        deptMap[name.toLowerCase()] = {
          'id': id,
          'name': name,
          'count': 0,
        };
      }
    }

    // Next count projects & dynamically add any department assigned to a project
    int unassignedCount = 0;
    for (final p in _projects) {
      final deptName = (p['department_name'] ?? '').toString().trim();
      final deptId = p['department_id']?.toString() ?? '';
      if (deptName.isNotEmpty) {
        final key = deptName.toLowerCase();
        if (!deptMap.containsKey(key)) {
          deptMap[key] = {
            'id': deptId,
            'name': deptName,
            'count': 0,
          };
        }
        final currentCount = deptMap[key]!['count'] as int? ?? 0;
        deptMap[key]!['count'] = currentCount + 1;
      } else {
        unassignedCount++;
      }
    }

    final List<Map<String, dynamic>> list = [
      {
        'key': 'ALL',
        'name': 'All Departments',
        'count': _projects.length,
        'icon': Icons.grid_view_rounded,
      }
    ];

    for (final entry in deptMap.values) {
      list.add({
        'key': entry['name'],
        'name': entry['name'],
        'count': entry['count'],
        'icon': Icons.apartment_rounded,
      });
    }

    if (unassignedCount > 0) {
      list.add({
        'key': 'UNASSIGNED',
        'name': 'General / Other',
        'count': unassignedCount,
        'icon': Icons.folder_outlined,
      });
    }

    return list;
  }

  bool _taskMatchesMember(Map<dynamic, dynamic> task, int memberId) {
    final target = memberId.toString();
    if (task['assigned_to']?.toString() == target) return true;
    final assignees = task['assignees'];
    if (assignees is List) {
      for (final a in assignees) {
        if (a is Map && a['employee_id']?.toString() == target) return true;
        if (a.toString() == target) return true;
      }
    }
    return false;
  }

  bool _projectMatchesMember(Map<dynamic, dynamic> project, int memberId) {
    final target = memberId.toString();
    if (project['leader_id']?.toString() == target) return true;
    for (final key in ['members', 'team_members']) {
      final list = project[key];
      if (list is List) {
        for (final m in list) {
          if (m is Map && m['employee_id']?.toString() == target) return true;
          if (m.toString() == target) return true;
        }
      }
    }
    final pid = project['project_id'];
    if (pid != null) {
      for (final t in _allTasks) {
        if (t is Map &&
            t['project_id']?.toString() == pid.toString() &&
            _taskMatchesMember(t, memberId)) {
          return true;
        }
      }
    }
    return false;
  }

  // 1.3 FILTERED PROJECTS GETTER
  List<dynamic> get _filteredProjects {
    return _projects.where((p) {
      if (_selectedProjectFilterId != null &&
          p['project_id']?.toString() != _selectedProjectFilterId.toString()) {
        return false;
      }

      if (_selectedMemberFilterId != null &&
          p is Map &&
          !_projectMatchesMember(p, _selectedMemberFilterId!)) {
        return false;
      }

      if (_projectSearchQuery.trim().isNotEmpty) {
        final q = _projectSearchQuery.trim().toLowerCase();
        final name = (p['project_name'] ?? '').toString().toLowerCase();
        final code = (p['project_code'] ?? '').toString().toLowerCase();
        final client = (p['client_name'] ?? '').toString().toLowerCase();
        final leader = (p['leader_name'] ?? '').toString().toLowerCase();
        final dept = (p['department_name'] ?? '').toString().toLowerCase();
        final desc = (p['description'] ?? '').toString().toLowerCase();

        final matches = name.contains(q) ||
            code.contains(q) ||
            client.contains(q) ||
            leader.contains(q) ||
            dept.contains(q) ||
            desc.contains(q);
        if (!matches) return false;
      }

      return true;
    }).toList();
  }

  /// Tasks displayed directly in the simplified Projects Hub board:
  /// - When a project is selected: tasks in that project (filtered by member if chosen).
  /// - When a member is selected (with All Projects): ALL tasks for that member (both Project & General tasks).
  /// - Otherwise: all project tasks matching search.
  List<dynamic> get _filteredHubTasks {
    final q = _projectSearchQuery.trim().toLowerCase();
    final filtered = _allTasks.where((t) {
      if (t is! Map) return false;
      final pid = t['project_id'];

      if (_selectedProjectFilterId != null) {
        if (pid?.toString() != _selectedProjectFilterId.toString()) return false;
      } else if (_selectedMemberFilterId == null) {
        if (pid == null) return false;
      }

      if (_selectedMemberFilterId != null &&
          !_taskMatchesMember(t, _selectedMemberFilterId!)) {
        return false;
      }

      if (q.isNotEmpty) {
        final haystack = [
          t['title'],
          t['description'],
          t['assigned_worker'],
          t['project_name'],
          t['project_code'],
          t['task_id'] == null ? null : '#${t['task_id']}',
        ].whereType<Object>().map((v) => v.toString().toLowerCase()).join(' ');
        if (!haystack.contains(q)) return false;
      }

      return true;
    }).toList();

    filtered.sort(_compareGeneralTasks);
    return filtered;
  }

  // ================= ⚡ GENERAL & PERSONAL TASKS: LOGIC & FILTERS =================
  bool _isTaskPrivate(dynamic task) {
    if (task is! Map) return false;
    final raw = task['is_private'];
    return raw == 1 || raw == true || raw?.toString() == '1';
  }

  List<dynamic> get _generalTasks {
    final standalone = _allTasks.where((t) => t['project_id'] == null);
    if (_activeTopView == 2) {
      return standalone.where((t) {
        if (!_isTaskPrivate(t)) return false;
        if (_currentEmployeeId == null) return true;
        return _taskMatchesMember(t, _currentEmployeeId!);
      }).toList();
    }
    final publicGeneral = standalone.where((t) => !_isTaskPrivate(t));
    if (!_canViewAllGeneralTasks && _currentEmployeeId != null) {
      return publicGeneral
          .where((t) => t is Map && _taskMatchesMember(t, _currentEmployeeId!))
          .toList();
    }
    return publicGeneral.toList();
  }

  bool get _hasGeneralTaskFilters =>
      _genTaskSearchQuery.trim().isNotEmpty ||
      _genPriorityFilter != 'ALL' ||
      _genAssigneeFilter != 'ALL' ||
      _genOnlyOverdue ||
      _genShowDeactivated;

  DateTime get _todayDate {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  DateTime? _parseTaskDueDate(dynamic value) {
    if (value == null) return null;
    final raw = value.toString().trim();
    if (raw.isEmpty || raw.toLowerCase() == 'null') return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return null;
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  String _taskStatus(dynamic task) =>
      (task['status'] ?? 'TODO').toString().toUpperCase();

  String _taskStatusLabel(String status) {
    switch (normalizeTaskStatus(status)) {
      case 'IN_PROGRESS':
        return 'In Progress';
      case 'REVIEW':
        return 'For Review';
      case 'DONE':
        return 'Completed';
      default:
        return 'To Do';
    }
  }

  bool _isTaskOverdue(dynamic task) {
    if (_taskStatus(task) == 'DONE') return false;
    final due = _parseTaskDueDate(task['due_date']);
    return due != null && due.isBefore(_todayDate);
  }

  int _generalPriorityRank(dynamic priority) {
    switch ((priority ?? 'MEDIUM').toString().toUpperCase()) {
      case 'URGENT':
        return 0;
      case 'HIGH':
        return 1;
      case 'LOW':
        return 3;
      default:
        return 2;
    }
  }

  Color _generalPriorityColor(String priority) {
    switch (priority.toUpperCase()) {
      case 'URGENT':
        return const Color(0xFFEF4444);
      case 'HIGH':
        return const Color(0xFFF97316);
      case 'LOW':
        return const Color(0xFF10B981);
      case 'MEDIUM':
        return const Color(0xFFF59E0B);
      default:
        return const Color(0xFF94A3B8);
    }
  }

  int _compareTaskDueDates(dynamic a, dynamic b) {
    final dateA = _parseTaskDueDate(a);
    final dateB = _parseTaskDueDate(b);
    if (dateA == null && dateB == null) return 0;
    if (dateA == null) return 1; // Tasks without a deadline go last
    if (dateB == null) return -1;
    return dateA.compareTo(dateB);
  }

  int _compareGeneralTasks(dynamic a, dynamic b) {
    final idA = int.tryParse(a['task_id']?.toString() ?? '') ?? 0;
    final idB = int.tryParse(b['task_id']?.toString() ?? '') ?? 0;
    final newestFirst = idB.compareTo(idA);

    switch (_genSortOption) {
      case 'NEWEST':
        return newestFirst;
      case 'PRIORITY':
        final priority = _generalPriorityRank(a['priority'])
            .compareTo(_generalPriorityRank(b['priority']));
        return priority != 0 ? priority : _compareTaskDueDates(a['due_date'], b['due_date']);
      case 'DUE_DATE':
        final due = _compareTaskDueDates(a['due_date'], b['due_date']);
        return due != 0
            ? due
            : _generalPriorityRank(a['priority'])
                .compareTo(_generalPriorityRank(b['priority']));
      case 'SMART':
      default:
        final overdueA = _isTaskOverdue(a);
        final overdueB = _isTaskOverdue(b);
        if (overdueA != overdueB) return overdueA ? -1 : 1;
        final due = _compareTaskDueDates(a['due_date'], b['due_date']);
        if (due != 0) return due;
        final priority = _generalPriorityRank(a['priority'])
            .compareTo(_generalPriorityRank(b['priority']));
        return priority != 0 ? priority : newestFirst;
    }
  }

  List<dynamic> get _filteredGeneralTasks {
    final query = _genTaskSearchQuery.trim().toLowerCase();
    final filtered = _generalTasks.where((task) {
      final isActive = task['is_active'] == null || task['is_active'] == 1 || task['is_active'] == true;
      if (_genShowDeactivated ? isActive : !isActive) return false;
      if (query.isNotEmpty) {
        final haystack = [
          task['title'],
          task['description'],
          task['assigned_worker'],
          task['emp_code'],
          task['task_id'],
          task['task_id'] == null ? null : '#${task['task_id']}',
        ].whereType<Object>().map((value) => value.toString().toLowerCase()).join(' ');
        if (!haystack.contains(query)) return false;
      }

      final priority = (task['priority'] ?? 'MEDIUM').toString().toUpperCase();
      if (_genPriorityFilter != 'ALL' && priority != _genPriorityFilter) {
        return false;
      }

      final worker = (task['assigned_worker'] ?? '').toString().trim();
      if (_genAssigneeFilter != 'ALL' &&
          worker.toLowerCase() != _genAssigneeFilter.toLowerCase()) {
        return false;
      }

      if (_genOnlyOverdue && !_isTaskOverdue(task)) return false;

      return true;
    }).toList();

    filtered.sort(_compareGeneralTasks);
    return filtered;
  }

  List<String> get _generalTaskAssignees {
    final names = <String>{};
    for (final task in _generalTasks) {
      final name = (task['assigned_worker'] ?? '').toString().trim();
      if (name.isNotEmpty) names.add(name);
    }
    final list = names.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  void _resetGeneralTaskFilters() {
    _genTaskSearchController.clear();
    setState(() {
      _genTaskSearchQuery = '';
      _genPriorityFilter = 'ALL';
      _genAssigneeFilter = 'ALL';
      _genSortOption = 'SMART';
      _genOnlyOverdue = false;
      _genShowDeactivated = false;
    });
  }



  // 3. EMPLOYEES MANGWANA
  Future<void> _fetchEmployees() async {
    try {
      final res = await ApiClient.get(Uri.parse('$_apiHost/api/hr/employees'));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && mounted) {
          setState(() => _employees = data['data'] ?? []);
        }
      }
    } catch (_) {}
  }

  // 4. PROJECT DETAILS MANGWANA
  // 4. PROJECT DETAILS MANGWANA
  Future<void> _fetchProjectDetails(int projectId) async {
    setState(() => _isLoadingDetails = true);
    try {
      final session = await SessionManager.getUserSession();
      final userId = session['userId'];
      final role = _currentUserRole.isNotEmpty ? _currentUserRole : (session['role'] as String? ?? 'Employee');

      String url = '$_apiHost/api/projects/$projectId';
      final permissions = await SessionManager.getPermissions();
      final queryParams = <String>[
        ...buildProjectQueryParams(
          role: role,
          permissions: permissions,
          employeeId: _currentEmployeeId,
          userId: userId,
        ),
        'include_inactive=1',
      ];
      if (queryParams.isNotEmpty) {
        url += '?${queryParams.join('&')}';
      }

      final res = await ApiClient.get(Uri.parse(url));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && mounted) {
          final wasInitialLoad = _projectDetails == null; // 👈 YEH ADD HUA
          setState(() {
            _projectDetails = data['data'];
            _isLoadingDetails = false;
            // 👇 YEH ADD HUA
            if (wasInitialLoad &&
                _selectedStatusFilter == 'MY_TASKS' &&
                !_shouldDefaultToMyTasks(_selectedProject)) {
              _selectedStatusFilter = 'ALL';
            }
          });
        }
      }
    } catch (_) {
      setState(() => _isLoadingDetails = false);
    }
  }

  bool get _defaultMyTasksFilter {
    final lower = _currentUserRole.trim().toLowerCase();
    if (lower == 'super admin' || lower == 'admin' || lower.contains('manager')) {
      return false;
    }
    return !_canCreateProject && !_canEditProject;
  }
  bool _isProjectLeaderOf(Map<String, dynamic>? prj) {
    if (prj == null || _currentEmployeeId == null) return false;
    final myId = _currentEmployeeId.toString();

    final leaderId = prj['leader_id'] ?? prj['project_leader_id'];
    if (leaderId != null && leaderId.toString() == myId) return true;

    final managerId = prj['head_user_id'];
    if (managerId != null && managerId.toString() == myId) return true;

    final members = (prj['members'] ?? _projectDetails?['members']) as List<dynamic>?;
    if (members != null) {
      for (final m in members) {
        if (m is Map && m['employee_id']?.toString() == myId) {
          final roleInPrj = (m['role_in_project'] ?? '').toString().toLowerCase();
          if (roleInPrj.contains('leader') || roleInPrj.contains('lead') || roleInPrj.contains('manager')) {
            return true;
          }
        }
      }
    }
    return false;
  }

  bool _shouldDefaultToMyTasks([Map<String, dynamic>? prj]) {
    if (!_defaultMyTasksFilter) return false;
    if (_isProjectLeaderOf(prj ?? _selectedProject)) return false;
    return true;
  }

  bool _isAssignedToTask(Map<String, dynamic> task) {
    if (_currentEmployeeId == null) return false;
    final assignedTo = task['assigned_to'];
    if (assignedTo != null && assignedTo.toString() == _currentEmployeeId.toString()) {
      return true;
    }
    final assignees = task['assignees'];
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

  // 5. TASK STATUS UPDATE (TODO -> IN_PROGRESS -> DONE)
  // Enforces that only the assigned employee or admin can change status
  Future<void> _updateTaskStatus(int taskId, String newStatus, [Map<String, dynamic>? task]) async {
    final isAdmin = _currentUserRole == 'Super Admin' || _currentUserRole == 'admin';
    if (task != null && !_isAssignedToTask(task) && !isAdmin) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Access Denied: Only the assigned employee or admin can change task status!'),
            backgroundColor: Colors.redAccent,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    try {
      final res = await ApiClient.put(
        Uri.parse('$_apiHost/api/tasks/$taskId/status'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'status': newStatus}),
      );
      if (res.statusCode == 200) {
        _fetchAllTasks();
        if (_selectedProject != null) {
          _fetchProjectDetails(_selectedProject!['project_id']);
        }
        _fetchProjects();
      } else if (res.statusCode == 403) {
        final err = jsonDecode(res.body);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(err['message'] ?? 'Access Denied: Only assigned employee can change task status!'),
              backgroundColor: Colors.redAccent,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    } catch (_) {}
  }

  // 6. SUBTASK STATUS TICK / UNTICK
//   Future<void> _toggleSubtask(int subtaskId, bool isCompleted) async {
//     try {
//       final res = await ApiClient.put(
//         Uri.parse('$_apiHost/api/projects/subtasks/$subtaskId'),
//         headers: {'Content-Type': 'application/json'},
//         body: jsonEncode({'is_completed': isCompleted}),
//       );
//       if (res.statusCode == 200) {
//         _fetchAllTasks();
//         if (_selectedProject != null) {
//           _fetchProjectDetails(_selectedProject!['project_id']);
//         }
//       } else if (res.statusCode == 403) {
//         final err = jsonDecode(res.body);
//         if (mounted) {
//           ScaffoldMessenger.of(context).showSnackBar(
//             SnackBar(
//               content: Text(err['message'] ?? 'Access Denied: Only assigned employee or admin can update checklist items!'),
//               backgroundColor: Colors.redAccent,
//               behavior: SnackBarBehavior.floating,
//             ),
//           );
//         }
//         if (_selectedProject != null) {
//           _fetchProjectDetails(_selectedProject!['project_id']);
//         }
//       }
//     } catch (_) {}
//   }

  // ================= 🗑️ MAST ULTRA-CLEAN DELETE PROJECT MODAL =================
  void _confirmDeleteProject(Map<String, dynamic> prj) {
    showDialog(
      context: context,
      builder: (ctx) {
        final isDark = ThemeController.isDarkMode.value;
        final dialogBg = isDark ? const Color(0xFF111113) : Colors.white;
        final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
        final textSub = isDark ? Colors.white.withValues(alpha: 0.65) : const Color(0xFF64748B);

        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: Container(
            width: 440,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: dialogBg,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: ((prj['is_active'] == null || prj['is_active'] == 1 || prj['is_active'] == true)
                        ? const Color(0xFFD97706)
                        : const Color(0xFF059669))
                    .withValues(alpha: 0.25),
                width: 1.5,
              ),
              boxShadow: const [],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Status Icon
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: ((prj['is_active'] == null || prj['is_active'] == 1 || prj['is_active'] == true)
                            ? const Color(0xFFD97706)
                            : const Color(0xFF059669))
                        .withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: ((prj['is_active'] == null || prj['is_active'] == 1 || prj['is_active'] == true)
                              ? const Color(0xFFD97706)
                              : const Color(0xFF059669))
                          .withValues(alpha: 0.3),
                      width: 2,
                    ),
                  ),
                  child: Icon(
                    (prj['is_active'] == null || prj['is_active'] == 1 || prj['is_active'] == true)
                        ? Icons.pause_circle_outline_rounded
                        : Icons.check_circle_outline_rounded,
                    color: (prj['is_active'] == null || prj['is_active'] == 1 || prj['is_active'] == true)
                        ? const Color(0xFFD97706)
                        : const Color(0xFF059669),
                    size: 36,
                  ),
                ),
                const SizedBox(height: 18),

                Text(
                  (prj['is_active'] == null || prj['is_active'] == 1 || prj['is_active'] == true)
                      ? 'Deactivate Project?'
                      : 'Reactivate Project?',
                  style: TextStyle(color: textTitle, fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),

                RichText(
                  textAlign: TextAlign.center,
                  text: TextSpan(
                    style: TextStyle(color: textSub, fontSize: 13, height: 1.45),
                    children: [
                      TextSpan(
                        text: (prj['is_active'] == null || prj['is_active'] == 1 || prj['is_active'] == true)
                            ? 'Deactivate '
                            : 'Reactivate ',
                      ),
                      TextSpan(
                        text: '"${prj['project_name']}"',
                        style: TextStyle(color: textTitle, fontWeight: FontWeight.bold),
                      ),
                      TextSpan(
                        text: ' (${prj['project_code']})?\n\n',
                        style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF10B981)),
                      ),
                      TextSpan(
                        text: (prj['is_active'] == null || prj['is_active'] == 1 || prj['is_active'] == true)
                            ? 'All associated tasks, subtasks and timesheets will be preserved and can be reactivated anytime.'
                            : 'This project and its tasks will become active again.',
                        style: TextStyle(color: textSub, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),

                // Action Buttons
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          side: BorderSide(color: textSub.withValues(alpha: 0.3)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () => Navigator.pop(ctx),
                        child: Text('Keep Project', style: TextStyle(color: textTitle, fontWeight: FontWeight.w600)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: (prj['is_active'] == null || prj['is_active'] == 1 || prj['is_active'] == true)
                              ? const Color(0xFFD97706)
                              : const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          elevation: 0,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () async {
                          final isActive = prj['is_active'] == null || prj['is_active'] == 1 || prj['is_active'] == true;
                          Navigator.pop(ctx);
                          try {
                            final res = await ApiClient.delete(
                              Uri.parse('$_apiHost/api/projects/${prj['project_id']}'),
                            );
                            if (res.statusCode == 200) {
                              if (_selectedProject != null && _selectedProject!['project_id'] == prj['project_id']) {
                                setState(() => _selectedProject = null);
                              }
                              _refreshAll();
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(isActive ? 'Project deactivated!' : 'Project reactivated!'),
                                  backgroundColor: isActive ? const Color(0xFFD97706) : const Color(0xFF059669),
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                          } catch (e) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Error: $e'), backgroundColor: Colors.redAccent),
                            );
                          }
                        },
                        icon: Icon(
                          (prj['is_active'] == null || prj['is_active'] == 1 || prj['is_active'] == true)
                              ? Icons.pause_circle_outline_rounded
                              : Icons.check_circle_outline_rounded,
                          size: 18,
                        ),
                        label: Text(
                          (prj['is_active'] == null || prj['is_active'] == 1 || prj['is_active'] == true)
                              ? 'Yes, Deactivate'
                              : 'Yes, Reactivate',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ================= ✏️ EDIT PROJECT (DEDICATED FULL SCREEN) =================
  void _openEditProjectDialog(Map<String, dynamic> prj) async {
    final res = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProjectEditScreen(
          project: prj,
          onProjectUpdated: () {
            _fetchProjects();
            if (_selectedProject != null) {
              _fetchProjectDetails(_selectedProject!['project_id']);
            }
          },
        ),
      ),
    );
    if (res == true) {
      _fetchProjects();
      if (_selectedProject != null) {
        _fetchProjectDetails(_selectedProject!['project_id']);
      }
    }
  }
  // ================= 🗑️ MAST DELETE TASK CONFIRMATION MODAL =================
  void _confirmDeleteTask(Map<String, dynamic> task) {
    showDialog(
      context: context,
      builder: (ctx) {
        final isDark = ThemeController.isDarkMode.value;
        final dialogBg = isDark ? const Color(0xFF111113) : Colors.white;
        final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
        final textSub = isDark ? Colors.white.withValues(alpha: 0.65) : const Color(0xFF64748B);

        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: Container(
            width: 420,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: dialogBg,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: ((task['is_active'] == null || task['is_active'] == 1 || task['is_active'] == true)
                        ? const Color(0xFFD97706)
                        : const Color(0xFF059669))
                    .withValues(alpha: 0.25),
                width: 1.5,
              ),
              boxShadow: const [],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: ((task['is_active'] == null || task['is_active'] == 1 || task['is_active'] == true)
                            ? const Color(0xFFD97706)
                            : const Color(0xFF059669))
                        .withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: ((task['is_active'] == null || task['is_active'] == 1 || task['is_active'] == true)
                              ? const Color(0xFFD97706)
                              : const Color(0xFF059669))
                          .withValues(alpha: 0.3),
                      width: 1.5,
                    ),
                  ),
                  child: Icon(
                    (task['is_active'] == null || task['is_active'] == 1 || task['is_active'] == true)
                        ? Icons.pause_circle_outline_rounded
                        : Icons.check_circle_outline_rounded,
                    color: (task['is_active'] == null || task['is_active'] == 1 || task['is_active'] == true)
                        ? const Color(0xFFD97706)
                        : const Color(0xFF059669),
                    size: 32,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  (task['is_active'] == null || task['is_active'] == 1 || task['is_active'] == true)
                      ? 'Deactivate Task?'
                      : 'Reactivate Task?',
                  style: TextStyle(color: textTitle, fontSize: 19, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  (task['is_active'] == null || task['is_active'] == 1 || task['is_active'] == true)
                      ? 'Deactivate "${task['title']}"?\nSubtasks and checklist items will be preserved and can be reactivated anytime.'
                      : 'Reactivate "${task['title']}" so it becomes active again?',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: textSub, fontSize: 13, height: 1.4),
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () => Navigator.pop(ctx),
                        child: Text('Cancel', style: TextStyle(color: textTitle)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: (task['is_active'] == null || task['is_active'] == 1 || task['is_active'] == true)
                              ? const Color(0xFFD97706)
                              : const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () async {
                          final isActive = task['is_active'] == null || task['is_active'] == 1 || task['is_active'] == true;
                          Navigator.pop(ctx);
                          try {
                            final res = await ApiClient.delete(
                              Uri.parse('$_apiHost/api/tasks/${task['task_id']}'),
                            );

                            if (res.statusCode == 200) {
                              _refreshAll();
                              if (_selectedProject != null) {
                                _fetchProjectDetails(_selectedProject!['project_id']);
                              }
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(isActive ? 'Task deactivated!' : 'Task reactivated!'),
                                  backgroundColor: isActive ? const Color(0xFFD97706) : const Color(0xFF059669),
                                ),
                              );
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Error: ${res.statusCode} - ${res.body}'), backgroundColor: Colors.red),
                              );
                            }
                          } catch (_) {}
                        },
                        child: Text(
                          (task['is_active'] == null || task['is_active'] == 1 || task['is_active'] == true)
                              ? 'Deactivate Task'
                              : 'Reactivate Task',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ================= ➕ ADD COMPONENT / MATERIAL DIALOG =================
  void _openAddComponentDialog(int projectId) {
    final nameCtrl = TextEditingController();
    final qtyCtrl = TextEditingController();
    final costCtrl = TextEditingController();
    String selectedUnit = 'PCS';
    String selectedStatus = 'Required';
    final formKey = GlobalKey<FormState>();
    bool isSaving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final isDark = ThemeController.isDarkMode.value;
          final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
          final inputBg = isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC);
          final inputBorder = isDark ? Colors.white.withValues(alpha: 0.12) : const Color(0xFFCBD5E1);
          final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
          final subColor = isDark ? Colors.white.withValues(alpha: 0.6) : const Color(0xFF64748B);

          return Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: Container(
              width: 480,
              decoration: BoxDecoration(
                color: dialogBg,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: inputBorder),
                boxShadow: const [],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Header Banner
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            colors: [Color(0xFF2563EB), Color(0xFF1D4ED8)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(10)),
                              child: const Icon(Icons.memory_rounded, color: Colors.white, size: 20),
                            ),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Add Project Component', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                                  SizedBox(height: 2),
                                  Text('Assign raw material or hardware component', style: TextStyle(color: Colors.white, fontSize: 11)),
                                ],
                              ),
                            ),
                            InkWell(
                              onTap: () => Navigator.pop(ctx),
                              borderRadius: BorderRadius.circular(20),
                              child: Container(
                                padding: const EdgeInsets.all(5),
                                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.25), shape: BoxShape.circle),
                                child: const Icon(Icons.close, color: Colors.white, size: 16),
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Form Body
                      Padding(
                        padding: const EdgeInsets.all(20),
                        child: Form(
                          key: formKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Component Name *', style: TextStyle(color: titleColor, fontSize: 12, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 6),
                              TextFormField(
                                controller: nameCtrl,
                                style: TextStyle(color: titleColor, fontSize: 13),
                                decoration: InputDecoration(
                                  hintText: 'e.g. M10 High Tensile Bolts, Mild Steel Sheet 10mm',
                                  filled: true,
                                  fillColor: inputBg,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: inputBorder)),
                                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: inputBorder)),
                                ),
                                validator: (v) => v!.trim().isEmpty ? 'Component name is required' : null,
                              ),
                              const SizedBox(height: 14),

                              // Quantity & Unit
                              Row(
                                children: [
                                  Expanded(
                                    flex: 2,
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('Quantity Required *', style: TextStyle(color: titleColor, fontSize: 12, fontWeight: FontWeight.bold)),
                                        const SizedBox(height: 6),
                                        TextFormField(
                                          controller: qtyCtrl,
                                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                          style: TextStyle(color: titleColor, fontSize: 13),
                                          decoration: InputDecoration(
                                            hintText: 'e.g. 500',
                                            filled: true,
                                            fillColor: inputBg,
                                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: inputBorder)),
                                            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: inputBorder)),
                                          ),
                                          validator: (v) => v!.trim().isEmpty ? 'Enter qty' : null,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    flex: 1,
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('Unit', style: TextStyle(color: titleColor, fontSize: 12, fontWeight: FontWeight.bold)),
                                        const SizedBox(height: 6),
                                        DropdownButtonFormField<String>(
                                          value: selectedUnit,
                                          dropdownColor: dialogBg,
                                          decoration: InputDecoration(
                                            filled: true,
                                            fillColor: inputBg,
                                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: inputBorder)),
                                            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: inputBorder)),
                                          ),
                                          items: ['PCS', 'KG', 'MTR', 'LTR', 'SET', 'BOX', 'NOS'].map((u) {
                                            return DropdownMenuItem(value: u, child: Text(u, style: TextStyle(color: titleColor, fontSize: 12)));
                                          }).toList(),
                                          onChanged: (val) => setModalState(() => selectedUnit = val ?? 'PCS'),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),

                              // Status Dropdown
                              Text('Initial Status', style: TextStyle(color: titleColor, fontSize: 12, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 6),
                              DropdownButtonFormField<String>(
                                value: selectedStatus,
                                dropdownColor: dialogBg,
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: inputBg,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: inputBorder)),
                                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: inputBorder)),
                                ),
                                items: ['Required', 'Issued', 'Consumed', 'Returned'].map((s) {
                                  return DropdownMenuItem(value: s, child: Text(s, style: TextStyle(color: titleColor, fontSize: 12)));
                                }).toList(),
                                onChanged: (val) => setModalState(() => selectedStatus = val ?? 'Required'),
                              ),
                              const SizedBox(height: 20),

                              // Action Buttons
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel', style: TextStyle(color: subColor))),
                                  const SizedBox(width: 8),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF2563EB),
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                    onPressed: isSaving
                                        ? null
                                        : () async {
                                      if (formKey.currentState!.validate()) {
                                        setModalState(() => isSaving = true);
                                        try {
                                          final res = await ApiClient.post(
                                            Uri.parse('$_apiHost/api/projects/$projectId/materials'),
                                            headers: {'Content-Type': 'application/json'},
                                            body: jsonEncode({
                                              'material_name': nameCtrl.text.trim(),
                                              'unit': selectedUnit,
                                              'quantity_required': double.tryParse(qtyCtrl.text.trim()) ?? 1.0,
                                              'cost_per_unit': double.tryParse(costCtrl.text.trim()) ?? 0.0,
                                            }),
                                          );
                                          if (res.statusCode == 201) {
                                            Navigator.pop(ctx);
                                            _fetchProjectDetails(projectId);
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              const SnackBar(content: Text('Component added successfully!'), backgroundColor: Color(0xFF10B981)),
                                            );
                                          }
                                        } catch (_) {}
                                        setModalState(() => isSaving = false);
                                      }
                                    },
                                    child: isSaving
                                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                                        : const Text('Add Component', style: TextStyle(fontWeight: FontWeight.bold)),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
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

  // ================= 🗑️ DELETE COMPONENT CONFIRMATION MODAL =================
  void _confirmDeleteComponent(Map<String, dynamic> m) {
    showDialog(
      context: context,
      builder: (ctx) {
        final isDark = ThemeController.isDarkMode.value;
        final dialogBg = isDark ? const Color(0xFF111113) : Colors.white;
        final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
        final textSub = isDark ? Colors.white.withValues(alpha: 0.65) : const Color(0xFF64748B);

        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: Container(
            width: 400,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: dialogBg,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.redAccent.withValues(alpha: 0.25)),
              boxShadow: const [],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: Colors.redAccent.withValues(alpha: 0.12), shape: BoxShape.circle),
                  child: const Icon(Icons.delete_sweep_rounded, color: Colors.redAccent, size: 28),
                ),
                const SizedBox(height: 14),
                Text('Remove Component?', style: TextStyle(color: textTitle, fontSize: 17, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                Text(
                  'Are you sure you want to remove "${m['material_name']}" from this project?',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: textSub, fontSize: 12.5),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text('Cancel', style: TextStyle(color: textTitle)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
                        onPressed: () async {
                          Navigator.pop(ctx);
                          try {
                            final res = await ApiClient.delete(
                              Uri.parse('$_apiHost/api/projects/materials/${m['material_id']}'),
                            );
                            if (res.statusCode == 200) {
                              if (_selectedProject != null) {
                                _fetchProjectDetails(_selectedProject!['project_id']);
                              }
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Component removed successfully!'), backgroundColor: Colors.redAccent),
                              );
                            }
                          } catch (_) {}
                        },
                        child: const Text('Delete', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ================= ✏️ EDIT TASK (SIDE DRAWER) =================
  void _openEditTaskDialog(Map<String, dynamic> task) {
    final prjId = task['project_id'] != null ? int.tryParse(task['project_id'].toString()) : null;
    final prj = _projects
        .where((p) => p['project_id'] == prjId)
        .map((p) => Map<String, dynamic>.from(p as Map))
        .firstOrNull;
    _openSideDrawer(
      TaskFormScreen(
        task: task,
        preselectedProjectId: prjId,
        preselectedProject: prj,
        projectDetails: (_selectedProject != null && _selectedProject!['project_id'] == prjId) ? _projectDetails : null,
        projects: _projects,
        employees: _employees,
        isDrawer: true,
        onTaskSaved: () {
          _refreshAll();
          if (_selectedProject != null) {
            _fetchProjectDetails(_selectedProject!['project_id']);
          }
        },
      ),
    );
  }

  // ================= 🔍 FULL TASK DETAILS & CHECKLIST (SIDE DRAWER) =================
  
//   void _openAddSubtaskDialog(dynamic taskId, String? taskTitle) {
//     _openSideDrawer(
//       TaskDetailsScreen(
//         taskId: taskId,
//         projectId: _selectedProject?['project_id'],
//         employees: _employees,
//         canEdit: _canEditTask,
//         canDelete: _canDeleteTask,
//         onTaskUpdated: () {
//           _refreshAll();
//           if (_selectedProject != null) {
//             _fetchProjectDetails(_selectedProject!['project_id']);
//           }
//         },
//       ),
//       width: 560,
//     );
//   }

  void _openTaskDetailsDialog(dynamic task) {
    final Map<String, dynamic> taskMap = task is Map ? Map<String, dynamic>.from(task) : <String, dynamic>{};
    // Edit permission: Admin OR assigned employee (self-assigned task owner)
    final canEditThisTask = _canEditTask &&
        (_currentUserRole == 'Super Admin' || _currentUserRole == 'admin' || _isAssignedToTask(taskMap));
    _openSideDrawer(
      TaskDetailsScreen(
        taskId: taskMap['task_id'],
        initialTask: taskMap,
        projectId: taskMap['project_id'] ?? _selectedProject?['project_id'],
        employees: _employees,
        canEdit: canEditThisTask,
        canDelete: _canDeleteTask,
        onTaskUpdated: () {
          _refreshAll();
          if (_selectedProject != null) {
            _fetchProjectDetails(_selectedProject!['project_id']);
          }
        },
      ),
      width: 560,
    );
  }

  // ================= 📝 CREATE TASK (SIDE DRAWER) =================
  void _openCreateTaskDialog({
    int? preselectedProjectId,
    Map<String, dynamic>? preselectedProject,
    bool? forcePrivate,
  }) {
    final prj = preselectedProject ??
        (_selectedProject != null && _selectedProject!['project_id'] == preselectedProjectId
            ? _selectedProject
            : null);
    _openSideDrawer(
      TaskFormScreen(
        preselectedProjectId: preselectedProjectId,
        preselectedProject: prj,
        projectDetails:
            (_selectedProject != null && _selectedProject!['project_id'] == preselectedProjectId)
                ? _projectDetails
                : null,
        projects: _projects,
        employees: _employees,
        forcePrivate: forcePrivate,
        isDrawer: true,
        onTaskSaved: () {
          _refreshAll();
          if (_selectedProject != null) {
            _fetchProjectDetails(_selectedProject!['project_id']);
          }
        },
      ),
    );
  }

  // ================= 🏗️ CREATE PROJECT (DEDICATED FULL SCREEN) =================
  int _computeNextProjectNumber() {
    int maxNum = 100;
    final regex = RegExp(r'^PRJ-(\d+)$', caseSensitive: false);
    for (final p in _projects) {
      final code = (p['project_code'] ?? '').toString().trim();
      final match = regex.firstMatch(code);
      if (match != null) {
        final parsed = int.tryParse(match.group(1) ?? '');
        if (parsed != null && parsed > maxNum) {
          maxNum = parsed;
        }
      }
    }
    return maxNum + 1;
  }

  void _openCreateProjectDialog() async {
    final res = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProjectEditScreen(
          nextProjectNumber: _computeNextProjectNumber(),
          onProjectUpdated: _refreshAll,
        ),
      ),
    );
    if (res == true) {
      _refreshAll();
    }
  }
  // ================= 🎨 MAIN BUILD =================
  @override
  Widget build(BuildContext context) {
    final isDark = ThemeController.isDarkMode.value;
    // Desktop/web uses the clean enterprise palette. Mobile (<900) keeps its
    // existing colors untouched.
    final cleanDesktop = MediaQuery.sizeOf(context).width >= 900;
    final cardBg = cleanDesktop
        ? (isDark ? EnterpriseColors.sidebarDeep : EnterpriseColors.surface)
        : (isDark ? const Color(0xFF111113) : Colors.white);
    final cardBorder = cleanDesktop
        ? (isDark ? EnterpriseColors.sidebarHover : const Color(0xFF94A3B8))
        : (isDark
            ? Colors.white.withValues(alpha: 0.12)
            : const Color(0xFF94A3B8));
    final textTitle = isDark
        ? Colors.white
        : (cleanDesktop ? EnterpriseColors.textPrimary : const Color(0xFF0F172A));
    final textSub = isDark
        ? (cleanDesktop
            ? EnterpriseColors.sidebarMuted
            : Colors.white.withValues(alpha: 0.6))
        : (cleanDesktop ? EnterpriseColors.textSecondary : const Color(0xFF334155));

    // AGAR KOI PROJECT KHULA HAI (card click se) TOH USKA WORKSPACE DIKHAO
    if (_selectedProject != null && _selectedProjectFilterId == null) {
      final workspace = _buildProjectWorkspaceView(cardBg, cardBorder, textTitle, textSub, isDark);
      if (!cleanDesktop) {
        return Scaffold(
          backgroundColor: isDark ? const Color(0xFF09090B) : const Color(0xFFF1F5F9),
          body: SafeArea(
            bottom: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 88),
              child: workspace,
            ),
          ),
        );
      }
      return workspace;
    }

    final isMobileScreen = !cleanDesktop;

    // MAIN SCREEN: TOP SWITCHER (Desktop) / SEPARATE MOBILE HEADER
    final mainContent = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. TOP HEADER & SWITCHER
        LayoutBuilder(
          builder: (context, constraints) {
            final isNarrow = constraints.maxWidth < 620;

            // 📱 MOBILE VIEW: Separate screen header (no Projects/General Tasks switcher)
            if (isNarrow) {
              final mobileTitle = _activeTopView == 0
                  ? 'Projects'
                  : (_activeTopView == 2 ? 'Personal Tasks' : 'General Tasks');
              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.fromLTRB(0, 4, 0, 10),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: isDark ? Colors.white.withValues(alpha: 0.12) : const Color(0xFFE4E4E7),
                      width: 1.0,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    if (Navigator.canPop(context)) ...[
                      IconButton(
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          size: 21,
                          color: isDark ? Colors.white : const Color(0xFF09090B),
                        ),
                        onPressed: () => Navigator.pop(context),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                      ),
                      const SizedBox(width: 4),
                    ],
                    Expanded(
                      child: Text(
                        mobileTitle,
                        style: TextStyle(
                          color: isDark ? Colors.white : const Color(0xFF09090B),
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),

                    // Permission Check: + Project or + Task
                    if ((_activeTopView == 0 && _canCreateProject) ||
                        (_activeTopView == 1 && _canViewAllGeneralTasks) ||
                        (_activeTopView == 2 && _canCreateTask))
                      InkWell(
                        onTap: () {
                          if (_activeTopView == 0) {
                            _openCreateProjectDialog();
                          } else {
                            _openCreateTaskDialog(
                              preselectedProjectId: null,
                              forcePrivate: _activeTopView == 2,
                            );
                          }
                        },
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                          decoration: BoxDecoration(
                            color: isDark ? const Color(0xFF27272A) : const Color(0xFF18181B),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.add_rounded, size: 15, color: Colors.white),
                              const SizedBox(width: 4),
                              Text(
                                _activeTopView == 0 ? 'Project' : 'Task',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              );
            }

            // 💻 DESKTOP / WEB VIEW
            // Admin keeps the in-screen switcher. Managers and Employees use
            // the sidebar entries instead, so their duplicate tabs stay hidden.
            final showSwitcher = shouldShowDesktopViewSwitcher(_currentUserRole);
            final canShowAddTaskBtn =
                (_activeTopView == 1 && _canViewAllGeneralTasks) ||
                (_activeTopView == 2 && _canCreateTask);
            final canShowNewProjectBtn = _activeTopView == 0 && _canCreateProject;
            final showAnyAction = canShowNewProjectBtn || canShowAddTaskBtn;
            if (!showSwitcher && !showAnyAction) return const SizedBox.shrink();

            final headerTitle = _activeTopView == 0
                ? 'Projects'
                : (_activeTopView == 2 ? 'Personal tasks' : 'General tasks');

            final newProjectButton = ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF059669),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              onPressed: _openCreateProjectDialog,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text(
                'New project',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
              ),
            );

            final addTaskButton = OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF059669),
                side: const BorderSide(color: Color(0xFF059669)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              onPressed: () => _openCreateTaskDialog(
                preselectedProjectId: _activeTopView == 0 ? _selectedProjectFilterId : null,
                forcePrivate: _activeTopView == 2
                    ? true
                    : (_activeTopView == 1 ? false : null),
              ),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text(
                'Add new task',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
              ),
            );

            Widget buildUnderlineTab(int index, String label) {
              final isSelected = _activeTopView == index;
              return InkWell(
                onTap: () => setState(() => _activeTopView = index),
                child: Container(
                  padding: const EdgeInsets.only(bottom: 10, top: 4),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: isSelected ? const Color(0xFF059669) : Colors.transparent,
                        width: 2.2,
                      ),
                    ),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      color: isSelected ? textTitle : textSub,
                      fontSize: 13.5,
                      fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Text(
                      headerTitle,
                      style: TextStyle(
                        color: textTitle,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const Spacer(),
                    if (canShowAddTaskBtn) addTaskButton,
                    if (canShowAddTaskBtn && canShowNewProjectBtn) const SizedBox(width: 10),
                    if (canShowNewProjectBtn) newProjectButton,
                  ],
                ),
                if (showSwitcher) ...[
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: cardBorder, width: 1),
                      ),
                    ),
                    child: Row(
                      children: [
                        buildUnderlineTab(0, 'Projects'),
                        const SizedBox(width: 24),
                        buildUnderlineTab(1, 'General tasks'),
                      ],
                    ),
                  ),
                ],
              ],
            );
          },
        ),
        const SizedBox(height: 18),

        // 2. ACTIVE VIEW
        if (_isLoading)
          const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator(color: Color(0xFF10B981))))
        else if (_activeTopView == 0)
          _buildProjectsGridView(cardBg, cardBorder, textTitle, textSub)
        else
          _buildGeneralTasksKanbanView(cardBg, cardBorder, textTitle, textSub),
      ],
    );

    if (isMobileScreen) {
      return Scaffold(
        backgroundColor: isDark ? const Color(0xFF09090B) : const Color(0xFFF1F5F9),
        body: SafeArea(
          bottom: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 88),
            child: mainContent,
          ),
        ),
      );
    }

    return mainContent;
  }

//   Widget _buildViewTabButton(int index, String label, IconData icon, Color textColor) {
//     final isSelected = _activeTopView == index;
//     return InkWell(
//       onTap: () => setState(() => _activeTopView = index),
//       borderRadius: BorderRadius.circular(EnterpriseRadius.sm),
//       child: Container(
//         padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
//         decoration: BoxDecoration(
//           color: isSelected ? EnterpriseColors.emerald : Colors.transparent,
//           borderRadius: BorderRadius.circular(EnterpriseRadius.sm),
//         ),
//         child: Row(
//           children: [
//             Icon(icon, size: 16, color: isSelected ? Colors.white : textColor.withValues(alpha: 0.7)),
//             const SizedBox(width: 6),
//             Text(label, style: TextStyle(color: isSelected ? Colors.white : textColor, fontWeight: isSelected ? FontWeight.bold : FontWeight.w500, fontSize: 13)),
//           ],
//         ),
//       ),
//     );
//   }

//   Future<void> _openSearchableProjectFilterPicker(
//     bool isDark,
//     Color cardBg,
//     Color textTitle,
//     Color textSub,
//   ) async {
//     final searchCtrl = TextEditingController();
//     String query = '';
// 
//     final picked = await showDialog<int?>(
//       context: context,
//       builder: (ctx) => StatefulBuilder(
//         builder: (ctx, setDialogState) {
//           final q = query.trim().toLowerCase();
//           final filtered = q.isEmpty
//               ? _projects
//               : _projects.where((p) {
//                   final code = (p['project_code'] ?? '').toString().toLowerCase();
//                   final name = (p['project_name'] ?? '').toString().toLowerCase();
//                   return code.contains(q) || name.contains(q);
//                 }).toList();
// 
//           return Dialog(
//             backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
//             shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
//             child: ConstrainedBox(
//               constraints: const BoxConstraints(maxWidth: 420, maxHeight: 460),
//               child: Padding(
//                 padding: const EdgeInsets.all(16),
//                 child: Column(
//                   mainAxisSize: MainAxisSize.min,
//                   children: [
//                     Row(
//                       children: [
//                         Expanded(
//                           child: Text(
//                             'Select Project',
//                             style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.w700),
//                           ),
//                         ),
//                         IconButton(
//                           icon: Icon(Icons.close_rounded, color: textSub),
//                           onPressed: () => Navigator.pop(ctx, -1),
//                         ),
//                       ],
//                     ),
//                     const SizedBox(height: 8),
//                     TextField(
//                       controller: searchCtrl,
//                       autofocus: true,
//                       onChanged: (v) => setDialogState(() => query = v),
//                       style: TextStyle(color: textTitle, fontSize: 13.5),
//                       decoration: InputDecoration(
//                         hintText: 'Search project by code or name...',
//                         hintStyle: TextStyle(color: textSub, fontSize: 13),
//                         prefixIcon: Icon(Icons.search_rounded, size: 18, color: textSub),
//                         isDense: true,
//                         border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
//                         focusedBorder: OutlineInputBorder(
//                           borderRadius: BorderRadius.circular(10),
//                           borderSide: const BorderSide(color: Color(0xFF059669), width: 1.4),
//                         ),
//                       ),
//                     ),
//                     const SizedBox(height: 10),
//                     Flexible(
//                       child: ListView(
//                         shrinkWrap: true,
//                         children: [
//                           if (_selectedProjectFilterId != null)
//                             ListTile(
//                               shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
//                               leading: Icon(Icons.clear_rounded, size: 18, color: textSub),
//                               title: Text('Clear selection', style: TextStyle(color: textSub, fontSize: 13)),
//                               onTap: () => Navigator.pop(ctx, null),
//                             ),
//                           if (filtered.isEmpty)
//                             Padding(
//                               padding: const EdgeInsets.symmetric(vertical: 24),
//                               child: Center(
//                                 child: Text('No projects found.', style: TextStyle(color: textSub, fontSize: 12.5)),
//                               ),
//                             )
//                           else
//                             ...filtered.map((p) {
//                               final id = int.tryParse(p['project_id']?.toString() ?? '') ?? 0;
//                               final code = (p['project_code'] ?? '').toString().trim();
//                               final name = (p['project_name'] ?? 'Project').toString().trim();
//                               final label = code.isNotEmpty ? '$code · $name' : name;
//                               final isSelected = _selectedProjectFilterId == id;
//                               return ListTile(
//                                 shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
//                                 selected: isSelected,
//                                 selectedTileColor: const Color(0xFF059669).withValues(alpha: 0.1),
//                                 title: Text(
//                                   label,
//                                   style: TextStyle(
//                                     color: textTitle,
//                                     fontSize: 13,
//                                     fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
//                                   ),
//                                 ),
//                                 trailing: isSelected
//                                     ? const Icon(Icons.check_rounded, color: Color(0xFF059669), size: 18)
//                                     : null,
//                                 onTap: () => Navigator.pop(ctx, id),
//                               );
//                             }),
//                         ],
//                       ),
//                     ),
//                   ],
//                 ),
//               ),
//             ),
//           );
//         },
//       ),
//     );
// 
//     searchCtrl.dispose();
//     if (picked != -1 && mounted) {
//       setState(() => _selectedProjectFilterId = picked);
//     }
//   }

//   Future<void> _openSearchableMemberFilterPicker({
//     required int? selectedId,
//     required ValueChanged<int?> onSelected,
//     required bool isDark,
//     required Color textTitle,
//     required Color textSub,
//   }) async {
//     final searchCtrl = TextEditingController();
//     String query = '';
// 
//     final picked = await showDialog<int?>(
//       context: context,
//       builder: (ctx) => StatefulBuilder(
//         builder: (ctx, setDialogState) {
//           final q = query.trim().toLowerCase();
//           final filtered = q.isEmpty
//               ? _employees
//               : _employees.where((e) {
//                   final name = (e['full_name'] ?? '').toString().toLowerCase();
//                   final code = (e['emp_code'] ?? '').toString().toLowerCase();
//                   final dept = (e['department_name'] ?? '').toString().toLowerCase();
//                   return name.contains(q) || code.contains(q) || dept.contains(q);
//                 }).toList();
// 
//           return Dialog(
//             backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
//             shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
//             child: ConstrainedBox(
//               constraints: const BoxConstraints(maxWidth: 420, maxHeight: 460),
//               child: Padding(
//                 padding: const EdgeInsets.all(16),
//                 child: Column(
//                   mainAxisSize: MainAxisSize.min,
//                   children: [
//                     Row(
//                       children: [
//                         Expanded(
//                           child: Text(
//                             'Select Member',
//                             style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.w700),
//                           ),
//                         ),
//                         IconButton(
//                           icon: Icon(Icons.close_rounded, color: textSub),
//                           onPressed: () => Navigator.pop(ctx, -1),
//                         ),
//                       ],
//                     ),
//                     const SizedBox(height: 8),
//                     TextField(
//                       controller: searchCtrl,
//                       autofocus: true,
//                       onChanged: (v) => setDialogState(() => query = v),
//                       style: TextStyle(color: textTitle, fontSize: 13.5),
//                       decoration: InputDecoration(
//                         hintText: 'Search member by name, code or department...',
//                         hintStyle: TextStyle(color: textSub, fontSize: 13),
//                         prefixIcon: Icon(Icons.search_rounded, size: 18, color: textSub),
//                         isDense: true,
//                         border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
//                         focusedBorder: OutlineInputBorder(
//                           borderRadius: BorderRadius.circular(10),
//                           borderSide: const BorderSide(color: Color(0xFF059669), width: 1.4),
//                         ),
//                       ),
//                     ),
//                     const SizedBox(height: 10),
//                     Flexible(
//                       child: ListView(
//                         shrinkWrap: true,
//                         children: [
//                           if (selectedId != null)
//                             ListTile(
//                               shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
//                               leading: Icon(Icons.clear_rounded, size: 18, color: textSub),
//                               title: Text('Clear selection', style: TextStyle(color: textSub, fontSize: 13)),
//                               onTap: () => Navigator.pop(ctx, null),
//                             ),
//                           if (filtered.isEmpty)
//                             Padding(
//                               padding: const EdgeInsets.symmetric(vertical: 24),
//                               child: Center(
//                                 child: Text('No members found.', style: TextStyle(color: textSub, fontSize: 12.5)),
//                               ),
//                             )
//                           else
//                             ...filtered.map((e) {
//                               final id = int.tryParse(e['employee_id']?.toString() ?? '') ?? 0;
//                               final name = (e['full_name'] ?? 'Member').toString().trim();
//                               final code = (e['emp_code'] ?? '').toString().trim();
//                               final dept = (e['department_name'] ?? '').toString().trim();
//                               final subtitle = [
//                                 if (code.isNotEmpty) code,
//                                 if (dept.isNotEmpty) dept,
//                               ].join(' · ');
//                               final isSelected = selectedId == id;
//                               return ListTile(
//                                 shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
//                                 selected: isSelected,
//                                 selectedTileColor: const Color(0xFF059669).withValues(alpha: 0.1),
//                                 title: Text(
//                                   name,
//                                   style: TextStyle(
//                                     color: textTitle,
//                                     fontSize: 13,
//                                     fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
//                                   ),
//                                 ),
//                                 subtitle: subtitle.isNotEmpty
//                                     ? Text(subtitle, style: TextStyle(color: textSub, fontSize: 11.5))
//                                     : null,
//                                 trailing: isSelected
//                                     ? const Icon(Icons.check_rounded, color: Color(0xFF059669), size: 18)
//                                     : null,
//                                 onTap: () => Navigator.pop(ctx, id),
//                               );
//                             }),
//                         ],
//                       ),
//                     ),
//                   ],
//                 ),
//               ),
//             ),
//           );
//         },
//       ),
//     );
// 
//     searchCtrl.dispose();
//     if (picked != -1 && mounted) {
//       onSelected(picked);
//     }
//   }

  // ================= 🔍 PROJECT & MEMBER FILTER + SEARCH BAR =================
//   Widget _buildProjectFilterAndSearchBar(
//     Color cardBg,
//     Color cardBorder,
//     Color textTitle,
//     Color textSub,
//     bool isDark,
//   ) {
//     return LayoutBuilder(
//       builder: (context, constraints) {
//         final isCompact = constraints.maxWidth < 750;
//         final fill = isDark ? Colors.white.withValues(alpha: 0.05) : Colors.white;
// 
//         final projectDropdown = _SearchableOverlayDropdown<int>(
//           hint: 'Select project',
//           height: 40,
//           maxLabelWidth: 180,
//           dropdownWidth: 280,
//           selectedValue: _projects.any((p) => p['project_id'] == _selectedProjectFilterId)
//               ? _selectedProjectFilterId
//               : null,
//           items: _projects.map((p) {
//             final id = int.tryParse(p['project_id']?.toString() ?? '') ?? 0;
//             final code = (p['project_code'] ?? '').toString().trim();
//             final name = (p['project_name'] ?? 'Project').toString().trim();
//             return _DropdownSearchItem<int>(
//               value: id,
//               label: code.isNotEmpty ? '$code · $name' : name,
//               searchText: '$code $name',
//             );
//           }).toList(),
//           onSelected: (val) {
//             final prj = val == null
//                 ? null
//                 : _projects.cast<Map<String, dynamic>?>().firstWhere(
//                     (p) => p?['project_id'] == val,
//                     orElse: () => null,
//                   );
//             setState(() {
//               _selectedProjectFilterId = val;
//               _selectedProject = prj;
//               if (val == null) _projectDetails = null;
//             });
//             if (val != null) {
//               _fetchProjectDetails(val);
//             }
//           },
//           isDark: isDark,
//           fillColor: fill,
//           borderColor: cardBorder,
//           textTitle: textTitle,
//           textSub: textSub,
//         );
// 
// 
// 
//         final hasFilter = _selectedProjectFilterId != null ||
//             _selectedMemberFilterId != null ||
//             _projectSearchQuery.trim().isNotEmpty;
// 
//         final resetBtn = hasFilter
//             ? SizedBox(
//                 height: 40,
//                 child: OutlinedButton.icon(
//                   onPressed: () {
//                     setState(() {
//                       _selectedProjectFilterId = null;
//                       _selectedProject = null;
//                       _projectDetails = null;
//                       _selectedMemberFilterId = null;
//                       _projectSearchController.clear();
//                       _projectSearchQuery = '';
//                     });
//                   },
//                   style: OutlinedButton.styleFrom(
//                     foregroundColor: textSub,
//                     side: BorderSide(color: cardBorder),
//                     shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
//                     padding: const EdgeInsets.symmetric(horizontal: 12),
//                   ),
//                   icon: const Icon(Icons.close_rounded, size: 16),
//                   label: const Text('Reset', style: TextStyle(fontSize: 12.5)),
//                 ),
//               )
//             : null;
// 
//         if (isCompact) {
//           return Wrap(
//             spacing: 8,
//             runSpacing: 8,
//             children: [
//               projectDropdown,
//               if (resetBtn != null) resetBtn,
//             ],
//           );
//         }
// 
//         return Row(
//           children: [
//             projectDropdown,
//             if (resetBtn != null) ...[
//               const SizedBox(width: 10),
//               resetBtn,
//             ],
//           ],
//         );
//       },
//     );
//   }

  // ================= 📂 VIEW A: SIMPLIFIED PROJECTS + TASKS BOARD =================
  void _openSideDrawer(Widget child, {double width = 440}) {
    final isDesktop = MediaQuery.sizeOf(context).width >= 900;
    if (!isDesktop) {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (_) => SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.88,
          child: child,
        ),
      );
      return;
    }

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close drawer',
      barrierColor: const Color(0x59101714),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (ctx, _, __) => Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: Colors.transparent,
          child: Container(
            width: width,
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
            child: child,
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
    );
  }

  void _openTaskDetailsDrawer(Map<String, dynamic> task) {
    _openTaskDetailsDialog(task);
  }

  void _openMembersDrawer(Map<String, dynamic> project) {
    _openSideDrawer(
      ProjectMembersSideDrawer(
        project: project,
        employees: _employees,
        canEditProject: _canEditProject,
        onClose: () => Navigator.of(context, rootNavigator: true).pop(),
        onUpdated: () async {
          await _refreshAll();
        },
      ),
    );
  }

  Widget _buildProjectsGridView(Color cardBg, Color cardBorder, Color textTitle, Color textSub) {
    final isDark = ThemeController.isDarkMode.value;
    return ProjectsTasksBoard(
      projects: _projects,
      tasks: _allTasks,
      employees: _employees,
      isDark: isDark,
      canCreateProject: _canCreateProject,
      canEditProject: _canEditProject,
      canDeleteProject: _canDeleteProject,
      canCreateTask: _canCreateTask,
      canEditTask: _canEditTask,
      canDeleteTask: _canDeleteTask,
      onCreateProject: _openCreateProjectDialog,
      onOpenProject: (prj) {
        final pid = prj['project_id'] as int?;
        setState(() {
          _selectedProject = prj;
          _selectedProjectFilterId = null;
          _projectDetails = null;
          _selectedStatusFilter = _shouldDefaultToMyTasks(prj) ? 'MY_TASKS' : 'ALL';
        });
        if (pid != null) {
          _fetchProjectDetails(pid);
        }
      },
      onEditProject: _openEditProjectDialog,
      onDeleteProject: _confirmDeleteProject,
      onCreateTask: (pid) => _openCreateTaskDialog(
        preselectedProjectId: pid,
        forcePrivate: false,
      ),
      onDeleteTask: _confirmDeleteTask,
      onToggleTaskStatus: (task, nextStatus) async {
        final tid = task['task_id'] as int?;
        if (tid != null) {
          await _updateTaskStatus(tid, nextStatus, task);
        }
      },
      onRefreshAll: _refreshAll,
      onOpenTaskDrawer: _openTaskDetailsDrawer,
      onOpenMembersDrawer: _openMembersDrawer,
    );
  }

  // ================= ⚡ VIEW B: GENERAL TASKS (KANBAN & LIST) =================
  Widget _buildGeneralTasksKanbanView(Color cardBg, Color cardBorder, Color textTitle, Color textSub) {
    final isDark = ThemeController.isDarkMode.value;
    final taskCardBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final allGeneral = _generalTasks;
    final filtered = _filteredGeneralTasks;

    final todo = filtered.where((t) => _taskStatus(t) == 'TODO').toList();
    final inProgress = filtered.where((t) => _taskStatus(t) == 'IN_PROGRESS').toList();
    final review = filtered.where((t) => _taskStatus(t) == 'REVIEW').toList();
    final done = filtered.where((t) => _taskStatus(t) == 'DONE').toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Slim Compact Header (~55px height saving over 140px)
        _buildGeneralTasksHero(allGeneral, cardBg, cardBorder, textTitle, textSub, isDark),
        if (allGeneral.isNotEmpty) ...[
          const SizedBox(height: 12),
          // 2. Toolbar with Board ⮂ List View Switcher
          _buildGeneralTasksToolbar(
            allGeneral.length,
            filtered.length,
            cardBg,
            cardBorder,
            textTitle,
            textSub,
            isDark,
          ),
        ],
        const SizedBox(height: 12),
        if (allGeneral.isEmpty)
          _buildGeneralTasksEmptyState(cardBg, cardBorder, textTitle, textSub, isDark)
        else if (_genViewMode == 'LIST')
        // 3A. Modern Compact List / Table View
          _buildGeneralTasksListView(filtered, cardBg, cardBorder, textTitle, textSub, isDark)
        else
        // 3B. High-Density Kanban Board with Independent Column Scrolling
          LayoutBuilder(
            builder: (context, constraints) {
              final isCompact = constraints.maxWidth < 820;
              if (isCompact) {
                // 📱 MOBILE: Direct tasks list - no outer column box, no duplicate header, natural page scrolling!
                final activeList = _genMobileColumnTab == 'TODO'
                    ? todo
                    : (_genMobileColumnTab == 'IN_PROGRESS'
                        ? inProgress
                        : (_genMobileColumnTab == 'REVIEW' ? review : done));
                final activeColor = _genMobileColumnTab == 'TODO'
                    ? const Color(0xFF3B82F6)
                    : (_genMobileColumnTab == 'IN_PROGRESS'
                        ? const Color(0xFFF59E0B)
                        : (_genMobileColumnTab == 'REVIEW'
                            ? const Color(0xFF8B5CF6)
                            : const Color(0xFF10B981)));
                final activeTitle = _genMobileColumnTab == 'TODO'
                    ? 'To Do'
                    : (_genMobileColumnTab == 'IN_PROGRESS'
                        ? 'In Progress'
                        : (_genMobileColumnTab == 'REVIEW' ? 'For Review' : 'Completed'));

                if (activeList.isEmpty) {
                  return _buildKanbanColumnEmptyState(activeTitle, isDark, cardBorder, textTitle, textSub);
                }

                return ListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: activeList.length,
                  padding: const EdgeInsets.only(top: 4, bottom: 20),
                  itemBuilder: (context, i) => _buildGeneralTaskCard(
                    activeList[i],
                    activeColor,
                    taskCardBg,
                    cardBorder,
                    textTitle,
                    textSub,
                    isDark,
                  ),
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _buildKanbanColumn('To do', Icons.radio_button_unchecked_rounded, todo, const Color(0xFF3B82F6), cardBg, cardBorder, textTitle, textSub)),
                  const SizedBox(width: 14),
                  Expanded(child: _buildKanbanColumn('In progress', Icons.timelapse_rounded, inProgress, const Color(0xFFF59E0B), cardBg, cardBorder, textTitle, textSub)),
                  const SizedBox(width: 14),
                  Expanded(child: _buildKanbanColumn('For review', Icons.fact_check_rounded, review, const Color(0xFF8B5CF6), cardBg, cardBorder, textTitle, textSub)),
                  const SizedBox(width: 14),
                  Expanded(child: _buildKanbanColumn('Completed', Icons.task_alt_rounded, done, const Color(0xFF10B981), cardBg, cardBorder, textTitle, textSub)),
                ],
              );
            },
          ),
      ],
    );
  }

  // ---------- 🟢 GENERAL TASKS: SLIM HERO SUMMARY ----------
  Widget _buildGeneralTasksHero(
      List<dynamic> tasks,
      Color cardBg,
      Color cardBorder,
      Color textTitle,
      Color textSub,
      bool isDark,
      ) {
    final total = tasks.length;
    final inProgress = tasks.where((t) => _taskStatus(t) == 'IN_PROGRESS').length;
    final overdue = tasks.where((t) => _isTaskOverdue(t)).length;
    final completed = tasks.where((t) => _taskStatus(t) == 'DONE').length;
    final progress = total > 0 ? (completed / total) : 0.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 750;

        // 📱 MOBILE VIEW: Clean, modern, matching Image 2
        if (isNarrow) {
          final todoCount = tasks.where((t) => _taskStatus(t) == 'TODO').length;
          final inProgCount = tasks.where((t) => _taskStatus(t) == 'IN_PROGRESS').length;
          final reviewCount = tasks.where((t) => _taskStatus(t) == 'REVIEW').length;
          final doneCount = tasks.where((t) => _taskStatus(t) == 'DONE').length;

          return Container(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildMobileKanbanTabItem('To do', todoCount, _genMobileColumnTab == 'TODO', () {
                    setState(() => _genMobileColumnTab = 'TODO');
                  }, isDark ? Colors.white : const Color(0xFF09090B), isDark ? Colors.white60 : const Color(0xFF71717A), isDark),
                  const SizedBox(width: 12),
                  _buildMobileKanbanTabItem('In progress', inProgCount, _genMobileColumnTab == 'IN_PROGRESS', () {
                    setState(() => _genMobileColumnTab = 'IN_PROGRESS');
                  }, isDark ? Colors.white : const Color(0xFF09090B), isDark ? Colors.white60 : const Color(0xFF71717A), isDark),
                  const SizedBox(width: 12),
                  _buildMobileKanbanTabItem('Review', reviewCount, _genMobileColumnTab == 'REVIEW', () {
                    setState(() => _genMobileColumnTab = 'REVIEW');
                  }, isDark ? Colors.white : const Color(0xFF09090B), isDark ? Colors.white60 : const Color(0xFF71717A), isDark),
                  const SizedBox(width: 12),
                  _buildMobileKanbanTabItem('Done', doneCount, _genMobileColumnTab == 'DONE', () {
                    setState(() => _genMobileColumnTab = 'DONE');
                  }, isDark ? Colors.white : const Color(0xFF09090B), isDark ? Colors.white60 : const Color(0xFF71717A), isDark),
                ],
              ),
            ),
          );
        }

        // 💻 DESKTOP / WEB VIEW: Counts removed; filters & view toggle sit directly below tabs
        return const SizedBox.shrink();
      },
    );
  }

  Widget _buildMobileKanbanTabItem(
    String label,
    int count,
    bool isSelected,
    VoidCallback onTap,
    Color textTitle,
    Color textSub,
    bool isDark,
  ) {
    final titleCol = isDark ? Colors.white : const Color(0xFF09090B);
    final mutedCol = isDark ? Colors.white60 : const Color(0xFF71717A);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(
          border: isSelected
              ? Border(
                  bottom: BorderSide(
                    color: titleCol,
                    width: 2.2,
                  ),
                )
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                color: isSelected ? titleCol : mutedCol,
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
              ),
            ),
            const SizedBox(width: 5),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.1)
                    : const Color(0xFFF4F4F5),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  color: isSelected ? titleCol : mutedCol,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

//   Widget _buildGeneralTaskStatPill(
//       String label,
//       String value,
//       IconData icon,
//       Color color,
//       bool isDark,
//       Color cardBorder,
//       Color textTitle,
//       Color textSub, {
//         bool selected = false,
//         VoidCallback? onTap,
//       }) {
//     final pill = Container(
//       padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6.5),
//       decoration: BoxDecoration(
//         color: selected
//             ? color.withValues(alpha: isDark ? 0.22 : 0.08)
//             : (isDark ? Colors.white.withValues(alpha: 0.05) : Colors.white),
//         borderRadius: BorderRadius.circular(20),
//         border: Border.all(
//           color: selected ? color.withValues(alpha: 0.55) : cardBorder,
//           width: selected ? 1.2 : 1,
//         ),
//       ),
//       child: Row(
//         mainAxisSize: MainAxisSize.min,
//         children: [
//           Text(
//             value,
//             style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w700),
//           ),
//           const SizedBox(width: 5),
//           Text(
//             label,
//             style: TextStyle(color: textSub, fontSize: 12.5, fontWeight: FontWeight.w500),
//           ),
//         ],
//       ),
//     );
// 
//     if (onTap == null) return pill;
//     return Tooltip(
//       message: selected ? 'Show all tasks' : 'Show overdue tasks only',
//       child: MouseRegion(
//         cursor: SystemMouseCursors.click,
//         child: GestureDetector(onTap: onTap, child: pill),
//       ),
//     );
//   }

  // ---------- 🔍 GENERAL TASKS: TOOLBAR WITH BOARD/LIST TOGGLE ----------
  Widget _buildGeneralTasksToolbar(
      int total,
      int showing,
      Color cardBg,
      Color cardBorder,
      Color textTitle,
      Color textSub,
      bool isDark,
      ) {
    final filtersActive = _hasGeneralTaskFilters;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 850;

        // 📱 MOBILE TOKENS (User palette)
        final mBorder = isDark ? Colors.white.withValues(alpha: 0.12) : const Color(0xFFE4E4E7);
        final mTitle = isDark ? Colors.white : const Color(0xFF09090B);
        final mBody = isDark ? Colors.white70 : const Color(0xFF52525B);
        final mMuted = isDark ? Colors.white38 : const Color(0xFF71717A);
        final mInputFill = isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFFAFAFA);

        final searchField = SizedBox(
          height: 38,
          child: TextField(
            controller: _genTaskSearchController,
            onChanged: (val) => setState(() => _genTaskSearchQuery = val),
            style: TextStyle(color: isCompact ? mTitle : textTitle, fontSize: 13),
            decoration: InputDecoration(
              hintText: isCompact ? 'Search tasks, #ID, assignee...' : 'Search by task, ID or assignee',
              hintStyle: TextStyle(
                color: isCompact ? mMuted : textSub.withValues(alpha: 0.7),
                fontSize: 13,
              ),
              prefixIcon: Icon(
                Icons.search_rounded,
                size: 17,
                color: isCompact ? mMuted : textSub,
              ),
              suffixIcon: _genTaskSearchQuery.isNotEmpty
                  ? IconButton(
                icon: const Icon(Icons.close_rounded, size: 15),
                color: isCompact ? mMuted : textSub,
                onPressed: () {
                  _genTaskSearchController.clear();
                  setState(() => _genTaskSearchQuery = '');
                },
              )
                  : null,
              filled: true,
              fillColor: isCompact ? mInputFill : (isDark ? Colors.white.withValues(alpha: 0.05) : Colors.white),
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: isCompact ? mBorder : cardBorder),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: isCompact ? mBorder : cardBorder),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(
                  color: isCompact ? (isDark ? Colors.white : const Color(0xFF18181B)) : const Color(0xFF059669),
                  width: 1.2,
                ),
              ),
            ),
          ),
        );

        // View Switcher (Board vs List)
        final viewSwitcher = Container(
          height: 38,
          padding: isCompact ? const EdgeInsets.all(3) : EdgeInsets.zero,
          decoration: BoxDecoration(
            color: isCompact
                ? mInputFill
                : (isDark ? Colors.white.withValues(alpha: 0.06) : Colors.white),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: isCompact ? mBorder : cardBorder, width: 1.0),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildViewModeOption('KANBAN', Icons.view_kanban_outlined, 'Board', isDark, isCompact: isCompact),
              _buildViewModeOption('LIST', Icons.format_list_bulleted_rounded, 'List', isDark, isCompact: isCompact),
            ],
          ),
        );

        final deactivatedCount = _generalTasks
            .where((t) => !(t['is_active'] == null || t['is_active'] == 1 || t['is_active'] == true))
            .length;
        final deactivatedChip = Padding(
          padding: const EdgeInsets.only(right: 8),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _genShowDeactivated = !_genShowDeactivated),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: _genShowDeactivated
                    ? const Color(0xFFD97706).withValues(alpha: isDark ? 0.22 : 0.12)
                    : (isDark ? Colors.white.withValues(alpha: 0.06) : Colors.white.withValues(alpha: 0.92)),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _genShowDeactivated
                      ? const Color(0xFFD97706).withValues(alpha: 0.55)
                      : cardBorder,
                  width: 1.1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.pause_circle_outline_rounded,
                    size: 15,
                    color: _genShowDeactivated ? const Color(0xFFD97706) : textSub,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Deactivated ($deactivatedCount)',
                    style: TextStyle(
                      color: _genShowDeactivated ? const Color(0xFFD97706) : textTitle,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

        final filterWidgets = <Widget>[
          _buildGeneralPriorityMenu(isCompact ? mBorder : cardBorder, isCompact ? mTitle : textTitle, isCompact ? mBody : textSub, isDark, isMobile: isCompact),
          deactivatedChip,
          if (filtersActive) _buildGeneralResetButton(isCompact ? mBorder : cardBorder, isDark),
        ];

        if (!isCompact) {
          return Row(
            children: [
              _buildGeneralPriorityMenu(cardBorder, textTitle, textSub, isDark),
              deactivatedChip,
              if (filtersActive) _buildGeneralResetButton(cardBorder, isDark),
              const Spacer(),
              SizedBox(width: 240, child: searchField),
              const SizedBox(width: 10),
              viewSwitcher,
            ],
          );
        }

        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(children: filterWidgets),
        );
      },
    );
  }

  Widget _buildViewModeOption(String mode, IconData icon, String label, bool isDark, {bool isCompact = false}) {
    final isSelected = _genViewMode == mode;
    if (!isCompact) {
      return InkWell(
        onTap: () => setState(() => _genViewMode = mode),
        borderRadius: BorderRadius.circular(9),
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected
                ? (isDark ? const Color(0xFF059669).withValues(alpha: 0.2) : const Color(0xFFECFDF5))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            border: isSelected
                ? Border.all(color: const Color(0xFF059669), width: 1.2)
                : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              color: isSelected
                  ? const Color(0xFF059669)
                  : (isDark ? Colors.white70 : const Color(0xFF334155)),
              fontSize: 12.5,
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      );
    }

    return InkWell(
      onTap: () => setState(() => _genViewMode = mode),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF10B981).withValues(alpha: 0.18) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: isSelected ? const Color(0xFF10B981) : (isDark ? Colors.white60 : Colors.black54),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? const Color(0xFF10B981) : (isDark ? Colors.white70 : const Color(0xFF334155)),
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  BoxDecoration _generalToolbarDecoration(bool isActive, bool isDark, Color cardBorder, {bool isMobile = false}) {
    if (isMobile) {
      return BoxDecoration(
        color: isActive
            ? (isDark ? Colors.white.withValues(alpha: 0.12) : const Color(0xFFF4F4F5))
            : (isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFFAFAFA)),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isActive
              ? (isDark ? Colors.white : const Color(0xFF18181B))
              : (isDark ? Colors.white.withValues(alpha: 0.12) : const Color(0xFFE4E4E7)),
          width: 1.0,
        ),
      );
    }
    const emerald = Color(0xFF10B981);
    return BoxDecoration(
      color: isActive
          ? emerald.withValues(alpha: isDark ? 0.18 : 0.1)
          : (isDark ? Colors.white.withValues(alpha: 0.06) : Colors.white.withValues(alpha: 0.92)),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(
        color: isActive ? emerald.withValues(alpha: 0.45) : cardBorder,
        width: 1.1,
      ),
    );
  }

  Widget _buildGeneralPriorityMenu(Color cardBorder, Color textTitle, Color textSub, bool isDark, {bool isMobile = false}) {
    const options = <String, String>{
      'ALL': 'All priorities',
      'URGENT': 'Urgent',
      'HIGH': 'High',
      'MEDIUM': 'Medium',
      'LOW': 'Low',
    };
    final isActive = _genPriorityFilter != 'ALL';
    final label = isActive ? options[_genPriorityFilter]! : (isMobile ? 'Priority' : 'All priorities');
    final accent = isActive ? _generalPriorityColor(_genPriorityFilter) : textSub;

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Theme(
        data: Theme.of(context).copyWith(cardColor: isDark ? const Color(0xFF0F172A) : Colors.white),
        child: PopupMenuButton<String>(
          tooltip: 'Filter by priority',
          initialValue: _genPriorityFilter,
          position: PopupMenuPosition.under,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: cardBorder),
          ),
          onSelected: (value) => setState(() => _genPriorityFilter = value),
          itemBuilder: (ctx) => options.entries.map((entry) {
            final isSelected = _genPriorityFilter == entry.key;
            return PopupMenuItem<String>(
              value: entry.key,
              height: 40,
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: _generalPriorityColor(entry.key),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      entry.value,
                      style: TextStyle(
                        color: textTitle,
                        fontSize: 12.5,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                      ),
                    ),
                  ),
                  if (isSelected)
                    const Icon(Icons.check_rounded, size: 15, color: Color(0xFF10B981)),
                ],
              ),
            );
          }).toList(),
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: _generalToolbarDecoration(isActive, isDark, cardBorder, isMobile: isMobile),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.flag_rounded, size: 14, color: accent),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    color: isActive ? accent : textTitle,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 3),
                Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: textSub),
              ],
            ),
          ),
        ),
      ),
    );
  }

//   Widget _buildGeneralAssigneeMenu(Color cardBorder, Color textTitle, Color textSub, bool isDark, {bool isMobile = false}) {
//     final assignees = _generalTaskAssignees;
//     final isActive = _genAssigneeFilter != 'ALL';
//     final label = isActive ? _genAssigneeFilter : (isMobile ? 'Assignee' : 'All assignees');
//     final options = <String>['ALL', ...assignees];
// 
//     return Padding(
//       padding: const EdgeInsets.only(right: 8),
//       child: Theme(
//         data: Theme.of(context).copyWith(cardColor: isDark ? const Color(0xFF0F172A) : Colors.white),
//         child: PopupMenuButton<String>(
//           tooltip: 'Filter by assignee',
//           initialValue: _genAssigneeFilter,
//           position: PopupMenuPosition.under,
//           shape: RoundedRectangleBorder(
//             borderRadius: BorderRadius.circular(12),
//             side: BorderSide(color: cardBorder),
//           ),
//           onSelected: (value) => setState(() => _genAssigneeFilter = value),
//           itemBuilder: (ctx) => options.map((name) {
//             final isSelected = _genAssigneeFilter == name;
//             return PopupMenuItem<String>(
//               value: name,
//               height: 40,
//               child: Row(
//                 children: [
//                   Icon(
//                     name == 'ALL' ? Icons.groups_rounded : Icons.person_rounded,
//                     size: 15,
//                     color: name == 'ALL' ? textSub : const Color(0xFF3B82F6),
//                   ),
//                   const SizedBox(width: 9),
//                   Expanded(
//                     child: Text(
//                       name == 'ALL' ? 'All assignees' : name,
//                       style: TextStyle(
//                         color: textTitle,
//                         fontSize: 12.5,
//                         fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
//                       ),
//                       overflow: TextOverflow.ellipsis,
//                     ),
//                   ),
//                   if (isSelected)
//                     const Icon(Icons.check_rounded, size: 15, color: Color(0xFF10B981)),
//                 ],
//               ),
//             );
//           }).toList(),
//           child: Container(
//             height: 36,
//             constraints: const BoxConstraints(maxWidth: 170),
//             padding: const EdgeInsets.symmetric(horizontal: 11),
//             decoration: _generalToolbarDecoration(isActive, isDark, cardBorder, isMobile: isMobile),
//             child: Row(
//               mainAxisSize: MainAxisSize.min,
//               children: [
//                 Icon(
//                   Icons.person_outline_rounded,
//                   size: 14,
//                   color: isActive ? (isDark ? Colors.white : const Color(0xFF09090B)) : textSub,
//                 ),
//                 const SizedBox(width: 6),
//                 Flexible(
//                   child: Text(
//                     label,
//                     maxLines: 1,
//                     overflow: TextOverflow.ellipsis,
//                     style: TextStyle(
//                       color: isActive ? (isDark ? Colors.white : const Color(0xFF09090B)) : textTitle,
//                       fontSize: 12,
//                       fontWeight: FontWeight.w600,
//                     ),
//                   ),
//                 ),
//                 const SizedBox(width: 3),
//                 Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: textSub),
//               ],
//             ),
//           ),
//         ),
//       ),
//     );
//   }

//   Widget _buildGeneralSortMenu(Color cardBorder, Color textTitle, Color textSub, bool isDark, {bool isMobile = false}) {
//     const options = <String, String>{
//       'SMART': 'Smart order',
//       'DUE_DATE': 'Due date',
//       'PRIORITY': 'Priority',
//       'NEWEST': 'Newest first',
//     };
//     final isActive = _genSortOption != 'SMART';
//     final label = options[_genSortOption] ?? 'Smart order';
// 
//     return Padding(
//       padding: const EdgeInsets.only(right: 8),
//       child: Theme(
//         data: Theme.of(context).copyWith(cardColor: isDark ? const Color(0xFF0F172A) : Colors.white),
//         child: PopupMenuButton<String>(
//           tooltip: 'Sort tasks',
//           initialValue: _genSortOption,
//           position: PopupMenuPosition.under,
//           shape: RoundedRectangleBorder(
//             borderRadius: BorderRadius.circular(12),
//             side: BorderSide(color: cardBorder),
//           ),
//           onSelected: (value) => setState(() => _genSortOption = value),
//           itemBuilder: (ctx) => options.entries.map((entry) {
//             final isSelected = _genSortOption == entry.key;
//             return PopupMenuItem<String>(
//               value: entry.key,
//               height: 40,
//               child: Row(
//                 children: [
//                   Icon(
//                     entry.key == 'SMART'
//                         ? Icons.auto_awesome_rounded
//                         : entry.key == 'DUE_DATE'
//                         ? Icons.event_rounded
//                         : entry.key == 'PRIORITY'
//                         ? Icons.flag_rounded
//                         : Icons.schedule_rounded,
//                     size: 15,
//                     color: isSelected ? const Color(0xFF10B981) : textSub,
//                   ),
//                   const SizedBox(width: 9),
//                   Expanded(
//                     child: Text(
//                       entry.value,
//                       style: TextStyle(
//                         color: textTitle,
//                         fontSize: 12.5,
//                         fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
//                       ),
//                     ),
//                   ),
//                   if (isSelected)
//                     const Icon(Icons.check_rounded, size: 15, color: Color(0xFF10B981)),
//                 ],
//               ),
//             );
//           }).toList(),
//           child: Container(
//             height: 36,
//             padding: const EdgeInsets.symmetric(horizontal: 11),
//             decoration: _generalToolbarDecoration(isActive, isDark, cardBorder, isMobile: isMobile),
//             child: Row(
//               mainAxisSize: MainAxisSize.min,
//               children: [
//                 Icon(
//                   Icons.sort_rounded,
//                   size: 15,
//                   color: isActive ? (isDark ? Colors.white : const Color(0xFF09090B)) : textSub,
//                 ),
//                 const SizedBox(width: 6),
//                 Text(
//                   label,
//                   style: TextStyle(
//                     color: isActive ? (isDark ? Colors.white : const Color(0xFF09090B)) : textTitle,
//                     fontSize: 12,
//                     fontWeight: FontWeight.w600,
//                   ),
//                 ),
//                 const SizedBox(width: 3),
//                 Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: textSub),
//               ],
//             ),
//           ),
//         ),
//       ),
//     );
//   }

  Widget _buildGeneralResetButton(Color cardBorder, bool isDark) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Tooltip(
        message: 'Reset search, filters & sorting',
        child: InkWell(
          onTap: _resetGeneralTaskFilters,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFEF4444).withValues(alpha: isDark ? 0.16 : 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: const Color(0xFFEF4444).withValues(alpha: 0.35),
                width: 1.1,
              ),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.restart_alt_rounded, size: 15, color: Color(0xFFEF4444)),
                SizedBox(width: 5),
                Text(
                  'Reset',
                  style: TextStyle(
                    color: Color(0xFFEF4444),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGeneralTasksEmptyState(
      Color cardBg,
      Color cardBorder,
      Color textTitle,
      Color textSub,
      bool isDark,
      ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 44),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cardBorder, width: 1.1),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFF10B981).withValues(alpha: 0.12),
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.3), width: 1.5),
            ),
            child: const Icon(Icons.bolt_rounded, size: 34, color: Color(0xFF10B981)),
          ),
          const SizedBox(height: 16),
          Text(
            'No general tasks yet',
            style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            _activeTopView == 2
                ? (_canCreateTask
                    ? 'Create a personal task for your own to-do list.'
                    : 'No personal tasks yet.')
                : (_canViewAllGeneralTasks
                    ? 'Create a standalone task for work that isn\'t part of a project.'
                    : 'No tasks have been assigned to you yet.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: textSub, fontSize: 12),
          ),
          if ((_activeTopView == 2 && _canCreateTask) ||
              (_activeTopView != 2 && _canViewAllGeneralTasks)) ...[
            const SizedBox(height: 16),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              ),
              onPressed: () => _openCreateTaskDialog(
                preselectedProjectId: null,
                forcePrivate: _activeTopView == 2,
              ),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(
                _activeTopView == 2 ? 'Add Personal Task' : 'Assign Task',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ---------- 🗂️ GENERAL TASKS: KANBAN COLUMN (AUTO-HEIGHT CLEAN CARDS) ----------
  Widget _buildKanbanColumn(
      String title,
      IconData icon,
      List<dynamic> list,
      Color headerColor,
      Color cardBg,
      Color cardBorder,
      Color textTitle,
      Color textSub, {
        bool isMobile = false,
      }) {
    final isDark = ThemeController.isDarkMode.value;
    final taskCardBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final colBg = isDark ? cardBg : const Color(0xFFF8FAFC);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cardBorder.withValues(alpha: 0.7), width: 1),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Column Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: headerColor, shape: BoxShape.circle),
                ),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: TextStyle(color: textTitle, fontWeight: FontWeight.w600, fontSize: 13.5),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: cardBorder.withValues(alpha: 0.7)),
                  ),
                  child: Text(
                    '${list.length}',
                    style: TextStyle(color: textSub, fontWeight: FontWeight.w600, fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Auto-height Cards List
          if (list.isEmpty)
            _buildKanbanColumnEmptyState(title, isDark, cardBorder, textTitle, textSub)
          else
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: list.length,
              padding: EdgeInsets.zero,
              itemBuilder: (context, i) => _buildGeneralTaskCard(
                list[i],
                headerColor,
                taskCardBg,
                cardBorder,
                textTitle,
                textSub,
                isDark,
              ),
            ),
        ],
      ),
    );
  }

  // ---------- 📋 COMPACT LIST / TABLE VIEW ----------
  Widget _buildGeneralTasksListView(
      List<dynamic> list,
      Color cardBg,
      Color cardBorder,
      Color textTitle,
      Color textSub,
      bool isDark,
      ) {
    if (list.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Text('No tasks match your filters.', style: TextStyle(color: textSub, fontSize: 13)),
        ),
      );
    }

    final isDesktop = MediaQuery.sizeOf(context).width >= 820;

    if (isDesktop) {
      final tableBg = isDark ? const Color(0xFF0F172A) : Colors.white;
      return Container(
        decoration: BoxDecoration(
          color: tableBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cardBorder),
        ),
        child: Column(
          children: [
            // Table Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
              decoration: BoxDecoration(
                color: isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFFAFAFA),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
                border: Border(bottom: BorderSide(color: cardBorder)),
              ),
              child: Row(
                children: [
                  SizedBox(width: 68, child: Text('ID', style: TextStyle(color: textSub, fontSize: 12, fontWeight: FontWeight.w600))),
                  Expanded(flex: 3, child: Text('Task', style: TextStyle(color: textSub, fontSize: 12, fontWeight: FontWeight.w600))),
                  Expanded(flex: 2, child: Text('Priority', style: TextStyle(color: textSub, fontSize: 12, fontWeight: FontWeight.w600))),
                  Expanded(flex: 2, child: Text('Assignee', style: TextStyle(color: textSub, fontSize: 12, fontWeight: FontWeight.w600))),
                  Expanded(flex: 2, child: Text('Due', style: TextStyle(color: textSub, fontSize: 12, fontWeight: FontWeight.w600))),
                  Expanded(flex: 2, child: Text('Status', style: TextStyle(color: textSub, fontSize: 12, fontWeight: FontWeight.w600))),
                  const SizedBox(width: 96),
                ],
              ),
            ),
            // Table Rows
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: list.length,
              separatorBuilder: (_, _) => Divider(height: 1, color: cardBorder),
              itemBuilder: (context, index) {
                final task = list[index];
                final status = _taskStatus(task);
                final isDone = status == 'DONE';
                final isAssignee = _isAssignedToTask(task) || _currentUserRole == 'Super Admin' || _currentUserRole == 'admin';
                final priorityRaw = (task['priority'] ?? 'MEDIUM').toString();
                final priorityUpper = priorityRaw.toUpperCase();
                final priorityLabel = priorityRaw.isEmpty
                    ? 'Medium'
                    : '${priorityRaw[0].toUpperCase()}${priorityRaw.substring(1).toLowerCase()}';
                final priColor = _generalPriorityColor(priorityUpper);
                final workerName = (task['assigned_worker'] ?? '').toString().trim();
                final due = _parseTaskDueDate(task['due_date']);
                String dueText = '—';
                Color dueColor = textTitle;
                if (due != null) {
                  final diff = due.difference(_todayDate).inDays;
                  if (isDone) {
                    dueText = _formatTaskDate(due);
                  } else if (diff < 0) {
                    dueText = diff == -1 ? 'Overdue by 1 day' : 'Overdue by ${-diff} days';
                    dueColor = const Color(0xFFDC2626);
                  } else if (diff == 0) {
                    dueText = 'Due today';
                    dueColor = const Color(0xFFF97316);
                  } else {
                    dueText = _formatTaskDate(due);
                  }
                }
                final statusLabel = status == 'TODO'
                    ? 'To do'
                    : status == 'IN_PROGRESS'
                        ? 'In progress'
                        : status == 'REVIEW'
                            ? 'For review'
                            : 'Completed';
                final nextStatus = nextTaskStatus(task);
                final nextLabel = nextStatus == 'IN_PROGRESS'
                    ? 'Start'
                    : nextStatus == 'REVIEW'
                        ? 'Review'
                        : (nextStatus == 'DONE' ? 'Complete' : 'Reopen');

                return InkWell(
                  onTap: () => _openTaskDetailsDialog(task),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 68,
                          child: Text(
                            task['task_id'] != null ? '#${task['task_id']}' : '—',
                            style: TextStyle(color: textSub, fontSize: 12.5, fontWeight: FontWeight.w500),
                          ),
                        ),
                        Expanded(
                          flex: 3,
                          child: Text(
                            task['title'] ?? 'Untitled',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isDone ? textSub : textTitle,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              decoration: isDone ? TextDecoration.lineThrough : null,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: priColor.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                priorityLabel,
                                style: TextStyle(color: priColor, fontSize: 11.5, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            workerName.isEmpty ? 'Unassigned' : workerName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: textTitle, fontSize: 13),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            dueText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: dueColor,
                              fontSize: 13,
                              fontWeight: dueColor == const Color(0xFFDC2626) ? FontWeight.w600 : FontWeight.w400,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            statusLabel,
                            style: TextStyle(color: textTitle, fontSize: 13),
                          ),
                        ),
                        SizedBox(
                          width: 96,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: isAssignee
                                ? OutlinedButton(
                                    onPressed: () => _updateTaskStatus(task['task_id'], nextStatus, task),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFF059669),
                                      side: BorderSide(color: cardBorder),
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                      minimumSize: const Size(0, 32),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    ),
                                    child: Text(nextLabel, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                                  )
                                : Text(
                                    statusLabel,
                                    style: TextStyle(color: textSub, fontSize: 11.5),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: list.length,
      itemBuilder: (context, index) {
        final task = list[index];
        final status = _taskStatus(task);
        final isDone = status == 'DONE';
        final isAssignee = _isAssignedToTask(task) || _currentUserRole == 'Super Admin' || _currentUserRole == 'admin';
        final priority = (task['priority'] ?? 'MEDIUM').toString().toUpperCase();
        final priColor = _generalPriorityColor(priority);
        final isOverdue = _isTaskOverdue(task);
        final workerName = (task['assigned_worker'] ?? '').toString().trim();
        final dueChip = _buildTaskDueDateChip(task, isDone, textSub);
        final taskCardBg = isDark ? const Color(0xFF0F172A) : Colors.white;

        final nextStatus = nextTaskStatus(task);

        return _HoverCardItem(
          cardBg: isDone ? taskCardBg.withValues(alpha: 0.8) : taskCardBg,
          cardBorder: isOverdue ? const Color(0xFFEF4444).withValues(alpha: 0.5) : cardBorder,
          isDark: isDark,
          borderRadius: 12,
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          onTap: () => _openTaskDetailsDialog(task),
          child: Row(
            children: [
              // 1. Status Check Icon (Interactive only for assigned employee)
              Tooltip(
                message: isAssignee ? 'Change status' : 'Status: $status (Only assigned employee can update)',
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: isAssignee ? () => _updateTaskStatus(task['task_id'], nextStatus, task) : null,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Icon(
                      isDone
                          ? Icons.check_circle_rounded
                          : (status == 'IN_PROGRESS' ? Icons.timelapse_rounded : Icons.radio_button_unchecked_rounded),
                      color: isDone
                          ? const Color(0xFF10B981)
                          : (status == 'IN_PROGRESS'
                              ? const Color(0xFFF59E0B)
                              : (isAssignee ? textSub : textSub.withValues(alpha: 0.35))),
                      size: 20,
                    ),
                  ),
                ),
              ),

              // 2. Priority indicator & ID
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                decoration: BoxDecoration(
                  color: priColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  priority,
                  style: TextStyle(color: priColor, fontSize: 9.5, fontWeight: FontWeight.bold),
                ),
              ),
              if (task['task_id'] != null) ...[
                const SizedBox(width: 6),
                Text('#${task['task_id']}', style: TextStyle(color: textSub.withValues(alpha: 0.5), fontSize: 10.5, fontWeight: FontWeight.bold)),
              ],
              const SizedBox(width: 10),

              // 3. Title & Optional Desc
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      task['title'] ?? 'Untitled',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isDone ? textSub : textTitle,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        decoration: isDone ? TextDecoration.lineThrough : null,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),

              // 4. Due Date Chip
              if (dueChip != null) ...[
                dueChip,
                const SizedBox(width: 10),
              ],

              // 5. Worker Avatar & Name
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 9,
                    backgroundColor: _avatarColorForName(workerName),
                    child: Text(
                      workerName.isNotEmpty ? workerName[0].toUpperCase() : '?',
                      style: const TextStyle(fontSize: 8.5, color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                  ),
                  const SizedBox(width: 5),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 80),
                    child: Text(
                      workerName.isEmpty ? 'Unassigned' : workerName,
                      style: TextStyle(color: textSub, fontSize: 11),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 12),

              // 6. Action Buttons (Permission Controlled)
              // Edit: visible only to Admin OR the assigned employee (self-assigned task owner)
              if (_canEditTask && (_currentUserRole == 'Super Admin' || _currentUserRole == 'admin' || _isAssignedToTask(task)))
                IconButton(
                  icon: const Icon(Icons.edit_outlined, size: 15, color: Color(0xFF10B981)),
                  tooltip: 'Edit task',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  onPressed: () => _openEditTaskDialog(task),
                ),
              if (_canDeleteTask) ...[
                if (_canEditTask && (_currentUserRole == 'Super Admin' || _currentUserRole == 'admin' || _isAssignedToTask(task))) const SizedBox(width: 2),
                IconButton(
                  icon: const Icon(Icons.delete_outline, size: 15, color: Colors.redAccent),
                  tooltip: 'Delete task',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  onPressed: () => _confirmDeleteTask(task),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildKanbanColumnEmptyState(
    String title,
    bool isDark,
    Color cardBorder,
    Color textTitle,
    Color textSub,
  ) {
    final filtersActive = _hasGeneralTaskFilters;
    final lower = title.toLowerCase();
    final message = filtersActive
        ? 'No matching tasks'
        : lower == 'to do'
            ? 'Nothing queued'
            : lower == 'in progress'
                ? 'No tasks in progress'
                : lower == 'for review'
                    ? 'Nothing to review'
                    : 'No completed tasks yet';
    final hint = filtersActive
        ? 'Try changing the search or filters.'
        : lower == 'to do'
            ? 'New tasks will appear here.'
            : lower == 'in progress'
                ? 'Start a task from To do.'
                : lower == 'for review'
                    ? 'Tasks sent for review land here.'
                    : 'Finished tasks land here.';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 34),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: textTitle,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            hint,
            textAlign: TextAlign.center,
            style: TextStyle(color: textSub, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Color _avatarColorForName(String name) {
    const palette = [
      Color(0xFF0EA5E9),
      Color(0xFF8B5CF6),
      Color(0xFFF59E0B),
      Color(0xFFEC4899),
      Color(0xFF14B8A6),
      Color(0xFF6366F1),
    ];
    if (name.trim().isEmpty) return const Color(0xFF64748B);
    final hash = name.trim().codeUnits.fold<int>(0, (sum, unit) => sum + unit);
    return palette[hash % palette.length];
  }

  String _formatTaskDate(DateTime date) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${date.day} ${months[date.month - 1]}';
  }

  Widget? _buildTaskDueDateChip(dynamic task, bool isDone, Color textSub) {
    final due = _parseTaskDueDate(task['due_date']);
    if (due == null) return null;

    final difference = due.difference(_todayDate).inDays;
    final Color color;
    final String label;

    if (isDone) {
      color = const Color(0xFF10B981);
      label = _formatTaskDate(due);
    } else if (difference < 0) {
      color = const Color(0xFFEF4444);
      label = difference == -1 ? 'Overdue by 1 day' : 'Overdue by ${-difference} days';
    } else if (difference == 0) {
      color = const Color(0xFFF97316);
      label = 'Due today';
    } else if (difference == 1) {
      color = const Color(0xFFF59E0B);
      label = 'Due tomorrow';
    } else if (difference <= 7) {
      color = const Color(0xFFF59E0B);
      label = 'Due in $difference days';
    } else {
      color = textSub;
      label = 'Due ${_formatTaskDate(due)}';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.event_rounded, size: 11.5, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  Widget _buildGeneralTaskCard(
    dynamic task,
    Color columnColor,
    Color taskCardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
    bool isDark,
  ) {
    return _GeneralTaskKanbanCard(
      task: task,
      columnColor: columnColor,
      taskCardBg: taskCardBg,
      cardBorder: cardBorder,
      textTitle: textTitle,
      textSub: textSub,
      isDark: isDark,
      isAssignee: _isAssignedToTask(task) || _currentUserRole == 'Super Admin' || _currentUserRole == 'admin',
      canEdit: _canEditTask && (_currentUserRole == 'Super Admin' || _currentUserRole == 'admin' || _isAssignedToTask(task)),
      canDelete: _canDeleteTask,
      onTap: () => _openTaskDetailsDialog(task),
      onEdit: () => _openEditTaskDialog(task),
      onDelete: () => _confirmDeleteTask(task),
      onStatusChange: (id, next) => _updateTaskStatus(id, next, task),
      getPriorityColor: _generalPriorityColor,
      getAvatarColor: _avatarColorForName,
      buildDueDateChip: _buildTaskDueDateChip,
      getTaskStatus: _taskStatus,
      getTaskStatusLabel: _taskStatusLabel,
      isTaskOverdue: _isTaskOverdue,
    );
  }

  // ================= 📱 MOBILE PROJECT CARD HEADER =================
//   Widget _buildMobileProjectHeader(
//     Map<String, dynamic> prj,
//     Color textTitle,
//     Color textSub,
//     bool isDark,
//   ) {
//     final softBank = isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF8FAFC);
//     final softBorder = isDark ? Colors.white.withValues(alpha: 0.12) : const Color(0xFFCBD5E1);
//     final statusText = (prj['status'] ?? 'Active').toString();
// 
//     return Column(
//       crossAxisAlignment: CrossAxisAlignment.start,
//       children: [
        // Top controls: back + project code + status + options
//         Row(
//           children: [
//             InkWell(
//               onTap: () => setState(() {
//                 _selectedProject = null;
//                 _selectedProjectFilterId = null;
//                 _projectDetails = null;
//               }),
//               borderRadius: BorderRadius.circular(10),
//               child: Container(
//                 width: 36,
//                 height: 36,
//                 decoration: BoxDecoration(
//                   color: softBank,
//                   borderRadius: BorderRadius.circular(10),
//                   border: Border.all(color: softBorder),
//                 ),
//                 child: Icon(Icons.arrow_back_rounded, color: textTitle, size: 19),
//               ),
//             ),
//             const SizedBox(width: 8),
//             Container(
//               padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
//               decoration: BoxDecoration(
//                 color: isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFFF4F4F5),
//                 borderRadius: BorderRadius.circular(6),
//                 border: Border.all(color: isDark ? Colors.white.withValues(alpha: 0.15) : const Color(0xFFE4E4E7)),
//               ),
//               child: Text(
//                 prj['project_code'] ?? 'PRJ',
//                 style: TextStyle(color: isDark ? Colors.white : const Color(0xFF18181B), fontSize: 11, fontWeight: FontWeight.bold),
//               ),
//             ),
//             const SizedBox(width: 6),
//             Flexible(
//               child: Container(
//                 padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
//                 decoration: BoxDecoration(
//                   color: isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFFAFAFA),
//                   borderRadius: BorderRadius.circular(6),
//                   border: Border.all(color: isDark ? Colors.white.withValues(alpha: 0.12) : const Color(0xFFE4E4E7)),
//                 ),
//                 child: Text(
//                   statusText,
//                   style: TextStyle(color: isDark ? Colors.white70 : const Color(0xFF52525B), fontSize: 10.5, fontWeight: FontWeight.bold),
//                   maxLines: 1,
//                   overflow: TextOverflow.ellipsis,
//                 ),
//               ),
//             ),
//             const Spacer(),
//             if (_canEditProject || _canDeleteProject)
//               Container(
//                 width: 36,
//                 height: 36,
//                 decoration: BoxDecoration(
//                   color: softBank,
//                   borderRadius: BorderRadius.circular(10),
//                   border: Border.all(color: softBorder),
//                 ),
//                 child: PopupMenuButton<String>(
//                   icon: Icon(Icons.more_vert_rounded, size: 19, color: textSub),
//                   padding: EdgeInsets.zero,
//                   tooltip: 'Project options',
//                   onSelected: (val) {
//                     if (val == 'edit') _openEditProjectDialog(prj);
//                     if (val == 'delete') _confirmDeleteProject(prj);
//                   },
//                   itemBuilder: (ctx) => [
//                     if (_canEditProject)
//                       const PopupMenuItem(
//                         value: 'edit',
//                         child: Row(children: [Icon(Icons.edit_outlined, size: 16, color: Color(0xFF10B981)), SizedBox(width: 8), Text('Edit Project')]),
//                       ),
//                     if (_canDeleteProject)
//                       const PopupMenuItem(
//                         value: 'delete',
//                         child: Row(children: [Icon(Icons.pause_circle_outline_rounded, size: 16, color: Color(0xFFD97706)), SizedBox(width: 8), Text('Deactivate Project', style: TextStyle(color: Color(0xFFD97706)))]),
//                       ),
//                   ],
//                 ),
//               ),
//           ],
//         ),
//         const SizedBox(height: 10),
// 
        // Project name gets its own full-width line on mobile.
//         Text(
//           prj['project_name'] ?? 'Untitled Project',
//           style: TextStyle(color: textTitle, fontSize: 18, fontWeight: FontWeight.bold, height: 1.2),
//           maxLines: 2,
//           overflow: TextOverflow.ellipsis,
//         ),
//         const SizedBox(height: 12),
// 
        // Full-width touch-friendly primary action (Permission Controlled)
//         if (_canViewAllGeneralTasks)
//           SizedBox(
//             width: double.infinity,
//             height: 38,
//             child: ElevatedButton.icon(
//               style: ElevatedButton.styleFrom(
//                 elevation: 0,
//                 padding: const EdgeInsets.symmetric(horizontal: 14),
//                 shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
//               ),
//               onPressed: () => _openCreateTaskDialog(preselectedProjectId: prj['project_id'], preselectedProject: prj),
//               icon: const Icon(Icons.add_rounded, size: 17),
//               label: const Text('New Task', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold)),
//             ),
//           ),
//       ],
//     );
//   }

  // ================= 🏗️ SAGE/WHITE PROJECT WORKSPACE (MATCHES PROJECTS BOARD) =================
  Widget _buildProjectWorkspaceView(Color cardBg, Color cardBorder, Color textTitle, Color textSub, bool isDark) {
    final prj = _selectedProject!;
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobile = screenWidth < 700;
    final border = isDark ? const Color(0xFF23302A) : const Color(0xFFDCE5DD);
    final surface = isDark ? const Color(0xFF101915) : Colors.white;
    final code = (prj['project_code'] ?? 'PRJ').toString();
    final name = (prj['project_name'] ?? 'Untitled Project').toString();
    final status = (prj['status'] ?? 'Active').toString();
    final isActive = prj['is_active'] == null || prj['is_active'] == 1 || prj['is_active'] == true;

    final allTasks = (_projectDetails?['tasks'] as List<dynamic>?) ??
        _allTasks.where((t) => t['project_id'] == prj['project_id']).toList();
    final totalTasks = allTasks.length;
    final doneTasks = allTasks.where((t) => _taskStatus(t) == 'DONE').length;
    final double progress = totalTasks > 0 ? (doneTasks / totalTasks) : 0.0;

    final membersCount = (_projectDetails?['members'] as List<dynamic>?)?.length ??
        (prj['total_members'] ?? prj['team_count'] ?? 0);
    final materialsCount = (_projectDetails?['materials'] as List<dynamic>?)?.length ?? 0;

    final (stBg, stFg) = switch (status.toUpperCase()) {
      'COMPLETED' => (const Color(0xFFDCFCE7), const Color(0xFF166534)),
      'PLANNING' => (const Color(0xFFDBEAFE), const Color(0xFF1D4ED8)),
      'ON HOLD' || 'ON_HOLD' => (const Color(0xFFFEF3C7), const Color(0xFFB45309)),
      _ => (const Color(0xFFDFF3EA), const Color(0xFF15803D)),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. TOP HERO CARD (Matches outer ProjectsTasksBoard card aesthetic)
        Container(
          padding: EdgeInsets.all(isMobile ? 14 : 18),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: border),
            boxShadow: isDark
                ? null
                : const [
                    BoxShadow(
                      color: Color(0x140F172A),
                      blurRadius: 14,
                      offset: Offset(0, 4),
                    ),
                  ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Tooltip(
                        message: 'Back to Projects',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => setState(() {
                            _selectedProject = null;
                            _selectedProjectFilterId = null;
                            _projectDetails = null;
                          }),
                          child: Container(
                            padding: const EdgeInsets.all(7),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xFF1A2822) : const Color(0xFFF3F6F3),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: border),
                            ),
                            child: Icon(Icons.arrow_back_rounded, size: 17, color: textTitle),
                          ),
                        ),
                      ),
                      const SizedBox(width: 18),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: isMobile ? 160 : 380),
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: textTitle,
                            fontSize: isMobile ? 17 : 21,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: stBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          status,
                          style: TextStyle(color: stFg, fontSize: 11.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Divider(height: 1, color: border.withValues(alpha: 0.7)),
              const SizedBox(height: 12),

              // Meta + Progress Row
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if ((prj['head_name'] ?? '').toString().trim().isNotEmpty)
                        _buildWorkspaceMetaChip(
                          Icons.manage_accounts_outlined,
                          'Manager: ${prj['head_name']}',
                          const Color(0xFF0F766E),
                          textTitle,
                          border,
                          isDark,
                        ),
                      _buildWorkspaceMetaChip(
                        Icons.person_outline_rounded,
                        'Lead: ${prj['leader_name'] ?? 'Unassigned'}',
                        const Color(0xFF059669),
                        textTitle,
                        border,
                        isDark,
                      ),
                      _buildWorkspaceMetaChip(
                        Icons.business_outlined,
                        'Client: ${prj['client_name'] ?? 'Internal'}',
                        const Color(0xFF2563EB),
                        textTitle,
                        border,
                        isDark,
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => _openMembersDrawer(prj),
                        child: _buildWorkspaceMetaChip(
                          Icons.group_outlined,
                          '$membersCount members',
                          const Color(0xFF059669),
                          const Color(0xFF059669),
                          border,
                          isDark,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$doneTasks/$totalTasks tasks done (${(progress * 100).toInt()}%)',
                        style: TextStyle(color: textSub, fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: isMobile ? 90 : 140,
                        height: 7,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(99),
                          child: LinearProgressIndicator(
                            value: progress.clamp(0.0, 1.0),
                            backgroundColor: isDark ? Colors.white12 : const Color(0xFFE5EBE6),
                            valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF059669)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),

        if (_isLoadingDetails)
          const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator(color: Color(0xFF059669))))
        else
          Padding(
            padding: EdgeInsets.only(bottom: isMobile ? 80 : 32),
            child: _buildProjectTasksTab(cardBg, border, textTitle, textSub),
          ),
      ],
    );
  }

  Widget _buildWorkspaceMetaChip(
    IconData icon,
    String label,
    Color iconColor,
    Color textColor,
    Color border,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1A2822) : const Color(0xFFF3F6F3),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: iconColor),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(color: textColor, fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

//   Widget _buildWorkspacePillTab(int index, String label, IconData icon, Color textSub, bool isDark) {
//     final active = _tabController.index == index;
//     return InkWell(
//       borderRadius: BorderRadius.circular(999),
//       onTap: () => setState(() => _tabController.index = index),
//       child: Container(
//         padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
//         decoration: BoxDecoration(
//           color: active
//               ? (isDark ? const Color(0xFF059669).withValues(alpha: 0.22) : const Color(0xFFDFF3EA))
//               : (isDark ? const Color(0xFF101915) : Colors.white),
//           borderRadius: BorderRadius.circular(999),
//           border: Border.all(
//             color: active
//                 ? const Color(0xFF059669).withValues(alpha: 0.4)
//                 : (isDark ? const Color(0xFF23302A) : const Color(0xFFDCE5DD)),
//           ),
//         ),
//         child: Row(
//           mainAxisSize: MainAxisSize.min,
//           children: [
//             Icon(
//               icon,
//               size: 15,
//               color: active ? (isDark ? const Color(0xFF34D399) : const Color(0xFF15803D)) : textSub,
//             ),
//             const SizedBox(width: 6),
//             Text(
//               label,
//               style: TextStyle(
//                 color: active ? (isDark ? const Color(0xFF34D399) : const Color(0xFF15803D)) : textSub,
//                 fontSize: 12.5,
//                 fontWeight: FontWeight.w700,
//               ),
//             ),
//           ],
//         ),
//       ),
//     );
//   }
  // ================= 📋 MOBILE + DESKTOP RESPONSIVE TASK VIEW =================
  Widget _buildProjectTasksTab(Color cardBg, Color cardBorder, Color textTitle, Color textSub) {
    final allTasks = (_projectDetails?['tasks'] as List<dynamic>?) ?? [];
    final isDark = ThemeController.isDarkMode.value;
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobile = screenWidth < 700;

    // Solid Background so leaves don't bleed through
    final taskCardBg = isDark ? const Color(0xFF0F172A) : Colors.white;

    // Filter
    final filteredTasks = allTasks.where((task) {
      final title = (task['title'] ?? '').toString().toLowerCase();
      final desc = (task['description'] ?? '').toString().toLowerCase();
      final worker = (task['assigned_worker'] ?? '').toString().toLowerCase();
      final matchesQuery = _taskSearchQuery.isEmpty ||
          title.contains(_taskSearchQuery) ||
          desc.contains(_taskSearchQuery) ||
          worker.contains(_taskSearchQuery);

      if (!matchesQuery) return false;

      final status = (task['status'] ?? 'TODO').toString().toUpperCase();
      if (_selectedStatusFilter == 'ALL') return true;
      if (_selectedStatusFilter == 'MY_TASKS') {
        return task is Map<String, dynamic> && _isAssignedToTask(task);
      }
      if (_selectedStatusFilter == 'TODO') return status == 'TODO';
      if (_selectedStatusFilter == 'IN_PROGRESS') return status == 'IN_PROGRESS';
      if (_selectedStatusFilter == 'REVIEW') return status == 'REVIEW';
      if (_selectedStatusFilter == 'DONE') return status == 'DONE';

      return true;
    }).toList();

    final totalCount = allTasks.length;
    final todoCount = allTasks.where((t) => (t['status'] ?? 'TODO') == 'TODO').length;
    final inProgressCount = allTasks.where((t) => t['status'] == 'IN_PROGRESS').length;
    final reviewCount = allTasks.where((t) => t['status'] == 'REVIEW').length;
    final doneCount = allTasks.where((t) => t['status'] == 'DONE').length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. CLEAN TASKS HEADER + PILL FILTERS (Matches outer ProjectsTasksBoard)
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              'Tasks',
              style: TextStyle(color: textSub, fontSize: 13, fontWeight: FontWeight.w800),
            ),
            const Spacer(),
            if (_canCreateTask)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _openCreateTaskDialog(
                  preselectedProjectId: _selectedProject?['project_id'],
                  preselectedProject: _selectedProject,
                ),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Icon(Icons.add_rounded, size: 17, color: Color(0xFF059669)),
                      SizedBox(width: 4),
                      Text(
                        'Add task',
                        style: TextStyle(
                          color: Color(0xFF059669),
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _buildStatusFilterChip('ALL', 'All'),
              if (_currentUserRole.trim().toLowerCase() != 'super admin')
                _buildStatusFilterChip('MY_TASKS', 'My tasks'),
              _buildStatusFilterChip('TODO', 'To do'),
              _buildStatusFilterChip('IN_PROGRESS', 'In progress'),
              _buildStatusFilterChip('REVIEW', 'Review'),
              _buildStatusFilterChip('DONE', 'Done'),
            ],
          ),
        ),
        const SizedBox(height: 16),

          // 2. GROUPED TASK ROWS (Matches outer ProjectsTasksBoard design)
          if (filteredTasks.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 20),
              decoration: BoxDecoration(
                color: taskCardBg,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: cardBorder),
              ),
              child: Column(
                children: [
                  Text(
                    'No tasks here',
                    style: TextStyle(color: textTitle, fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Click "+ Add task" above to create a task.',
                    style: TextStyle(color: textSub, fontSize: 12.5),
                  ),
                ],
              ),
            )
          else
            Column(
              children: [
                for (final t in filteredTasks) ...[
                  _buildWorkspaceTaskRow(
                    t as Map<String, dynamic>,
                    taskCardBg,
                    cardBorder,
                    textTitle,
                    textSub,
                    isDark,
                  ),
                  const SizedBox(height: 10),
                ],
              ],
            ),
        ],
      );
  }

//   List<Widget> _buildGroupedWorkspaceTaskSections(
//     List<dynamic> tasks,
//     Color cardBg,
//     Color border,
//     Color textTitle,
//     Color textSub,
//     bool isDark,
//   ) {
//     const groups = [
//       ('TODO', 'To do', Color(0xFF3B82F6)),
//       ('IN_PROGRESS', 'In progress', Color(0xFFF59E0B)),
//       ('REVIEW', 'For review', Color(0xFF8B5CF6)),
//       ('DONE', 'Done', Color(0xFF059669)),
//     ];
// 
//     final widgets = <Widget>[];
//     for (final g in groups) {
//       final list = tasks.where((t) => _taskStatus(t) == g.$1).toList();
//       if (list.isEmpty) continue;
//       widgets.add(
//         Padding(
//           padding: const EdgeInsets.only(top: 10, bottom: 8),
//           child: Row(
//             children: [
//               Container(
//                 width: 7,
//                 height: 7,
//                 decoration: BoxDecoration(color: g.$3, shape: BoxShape.circle),
//               ),
//               const SizedBox(width: 7),
//               Text(
//                 '${g.$2} ${list.length}',
//                 style: TextStyle(color: textSub, fontSize: 12.5, fontWeight: FontWeight.w800),
//               ),
//             ],
//           ),
//         ),
//       );
//       widgets.add(
//         Column(
//           children: [
//             for (final t in list) ...[
//               _buildWorkspaceTaskRow(
//                 t as Map<String, dynamic>,
//                 cardBg,
//                 border,
//                 textTitle,
//                 textSub,
//                 isDark,
//               ),
//               const SizedBox(height: 8),
//             ],
//           ],
//         ),
//       );
//     }
//     return widgets;
//   }

  Widget _buildWorkspaceTaskRow(
    Map<String, dynamic> task,
    Color cardBg,
    Color border,
    Color textTitle,
    Color textSub,
    bool isDark,
  ) {
    final screenW = MediaQuery.sizeOf(context).width;
    final title = (task['title'] ?? 'Untitled task').toString();
    final desc = (task['description'] ?? '').toString().trim();
    final status = _taskStatus(task);
    final isDone = status == 'DONE';
    final isTaskActive = task['is_active'] == null || task['is_active'] == 1 || task['is_active'] == true;
    final priority = (task['priority'] ?? 'MEDIUM').toString().toUpperCase();
    final priorityCap = priority.isEmpty
        ? 'Medium'
        : '${priority[0]}${priority.substring(1).toLowerCase()}';
    final assignee = (task['assigned_worker'] ?? task['assignee_name'] ?? 'Unassigned').toString();
    final initials = assignee.isNotEmpty ? assignee[0].toUpperCase() : '?';

    final (prBg, prFg) = switch (priority) {
      'URGENT' || 'HIGH' => (const Color(0xFFFDEAEA), const Color(0xFFC84040)),
      'LOW' => (const Color(0xFFEAF3FD), const Color(0xFF3370B7)),
      _ => (const Color(0xFFFDF0DF), const Color(0xFFC07625)),
    };

    final (stBg, stFg, stLabel) = switch (status) {
      'DONE' => (const Color(0xFFDFF3EA), const Color(0xFF15803D), 'Done'),
      'IN_PROGRESS' => (const Color(0xFFE8EFFD), const Color(0xFF2F5BD8), 'In progress'),
      'REVIEW' => (const Color(0xFFEFEBFD), const Color(0xFF6D4FD6), 'For review'),
      _ => (const Color(0xFFE9EFEA), const Color(0xFF4A5D50), 'To do'),
    };

    final showName = screenW >= 620;
    final showPriority = screenW >= 540;
    final rowBg = !isTaskActive
        ? (isDark ? const Color(0xFF2D1E0F) : const Color(0xFFFFF7ED))
        : cardBg;
    final rowBorder = !isTaskActive
        ? const Color(0xFFD97706).withValues(alpha: 0.45)
        : border;

    return InkWell(
      onTap: () => _openTaskDetailsDrawer(task),
      borderRadius: BorderRadius.circular(16),
      child: Opacity(
        opacity: !isTaskActive ? 0.85 : (isDone ? 0.78 : 1.0),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: rowBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: rowBorder, width: 1.0),
            boxShadow: isDark
                ? null
                : const [
                    BoxShadow(
                      color: Color(0x100F172A),
                      blurRadius: 12,
                      offset: Offset(0, 3),
                    ),
                  ],
          ),
          child: Row(
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(7),
                onTap: () => _updateTaskStatus(task['task_id'], nextTaskStatus(task), task),
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: isDone ? const Color(0xFF059669) : Colors.white,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(
                      color: isDone ? const Color(0xFF059669) : const Color(0xFF0F172A),
                      width: 1.6,
                    ),
                  ),
                  child: isDone ? const Icon(Icons.check_rounded, size: 15, color: Colors.white) : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isDone ? textSub : textTitle,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        decoration: isDone ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    if (desc.isNotEmpty)
                      Text(
                        desc,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: textSub, fontSize: 12),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              CircleAvatar(
                radius: 13,
                backgroundColor: const Color(0xFF059669),
                child: Text(
                  initials,
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
                ),
              ),
              if (showName) ...[
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 100),
                  child: Text(
                    assignee,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textTitle, fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
              if (!isTaskActive) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFD97706).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text(
                    'Inactive',
                    style: TextStyle(color: Color(0xFFD97706), fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
              if (showPriority) ...[
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(color: prBg, borderRadius: BorderRadius.circular(999)),
                  child: Text(
                    priorityCap,
                    style: TextStyle(color: prFg, fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () => _updateTaskStatus(task['task_id'], nextTaskStatus(task), task),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                  decoration: BoxDecoration(color: stBg, borderRadius: BorderRadius.circular(999)),
                  child: Text(
                    stLabel,
                    style: TextStyle(color: stFg, fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              if (_canDeleteTask) ...[
                const SizedBox(width: 6),
                Tooltip(
                  message: isTaskActive ? 'Deactivate task' : 'Reactivate task',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => _confirmDeleteTask(task),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        isTaskActive ? Icons.pause_circle_outline_rounded : Icons.check_circle_outline_rounded,
                        size: 17,
                        color: isTaskActive ? const Color(0xFFD97706) : const Color(0xFF059669),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // Filter Chip Helper
  Widget _buildStatusFilterChip(String key, String label) {
    final isSelected = _selectedStatusFilter == key;
    final isDark = ThemeController.isDarkMode.value;
    final textSub = isDark ? EnterpriseColors.sidebarMuted : EnterpriseColors.textSecondary;

    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => setState(() => _selectedStatusFilter = key),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
          decoration: BoxDecoration(
            color: isSelected
                ? (isDark ? const Color(0xFF059669).withValues(alpha: 0.22) : const Color(0xFFDFF3EA))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: isSelected
                  ? (isDark ? const Color(0xFF34D399) : const Color(0xFF15803D))
                  : textSub,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }

  // TAB 2: Team
//   Widget _buildProjectTeamTab(Color cardBg, Color cardBorder, Color textTitle, Color textSub) {
//     final members = (_projectDetails?['members'] as List<dynamic>?) ?? [];
//     final isDark = ThemeController.isDarkMode.value;
//     final itemBg = isDark ? const Color(0xFF0F172A) : Colors.white;
// 
//     return members.isEmpty
//         ? Center(child: Text('No team members assigned yet.', style: TextStyle(color: textSub)))
//         : GridView.builder(
//       shrinkWrap: true,
//       physics: const NeverScrollableScrollPhysics(),
//       gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 320, mainAxisExtent: 76, crossAxisSpacing: 14, mainAxisSpacing: 14),
//       itemCount: members.length,
//       itemBuilder: (context, idx) {
//         final m = members[idx];
//         return Container(
//           padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
//           decoration: BoxDecoration(
//             color: itemBg,
//             borderRadius: BorderRadius.circular(12),
//             border: Border.all(color: cardBorder),
//             boxShadow: const [],
//           ),
//           child: Row(
//             children: [
//               CircleAvatar(
//                 backgroundColor: const Color(0xFF10B981).withValues(alpha: 0.15),
//                 child: Text(
//                   m['full_name'] != null && m['full_name'].toString().isNotEmpty ? m['full_name'][0].toUpperCase() : 'M',
//                   style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold),
//                 ),
//               ),
//               const SizedBox(width: 12),
//               Expanded(
//                 child: Column(
//                   crossAxisAlignment: CrossAxisAlignment.start,
//                   mainAxisAlignment: MainAxisAlignment.center,
//                   children: [
//                     Text(m['full_name'] ?? 'Unnamed', style: TextStyle(color: textTitle, fontWeight: FontWeight.bold, fontSize: 13.5)),
//                     const SizedBox(height: 2),
//                     Text(m['role_in_project'] ?? 'Member', style: TextStyle(color: textSub, fontSize: 11.5)),
//                   ],
//                 ),
//               ),
//             ],
//           ),
//         );
//       },
//     );
//   }

  // TAB 4: Components / Materials
//   Widget _buildProjectComponentsTab(Color cardBg, Color cardBorder, Color textTitle, Color textSub) {
//     final prj = _selectedProject!;
//     final materials = (_projectDetails?['materials'] as List<dynamic>?) ?? [];
//     final isDark = ThemeController.isDarkMode.value;
//     final itemBg = isDark ? const Color(0xFF0F172A) : Colors.white;
// 
//     return Column(
//       crossAxisAlignment: CrossAxisAlignment.start,
//       children: [
          // Top Toolbar: Header + Add Component Button
//           Row(
//             children: [
//               Expanded(
//                 child: Text(
//                   'Components & Parts (${materials.length})',
//                   maxLines: 1,
//                   overflow: TextOverflow.ellipsis,
//                   style: TextStyle(color: textTitle, fontSize: 14.5, fontWeight: FontWeight.bold),
//                 ),
//               ),
//               const SizedBox(width: 8),
//               ElevatedButton.icon(
//                 style: ElevatedButton.styleFrom(
//                   backgroundColor: const Color(0xFF2563EB),
//                   foregroundColor: Colors.white,
//                   minimumSize: const Size(0, 34),
//                   tapTargetSize: MaterialTapTargetSize.shrinkWrap,
//                   padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
//                   shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
//                   elevation: 0,
//                 ),
//                 onPressed: () => _openAddComponentDialog(prj['project_id']),
//                 icon: const Icon(Icons.add_rounded, size: 15),
//                 label: const Text('Add Component', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
//               ),
//             ],
//           ),
//           const SizedBox(height: 14),
// 
//           if (materials.isEmpty)
//             Center(
//               child: Padding(
//                 padding: const EdgeInsets.symmetric(vertical: 32),
//                 child: Column(
//                   children: [
//                     Icon(Icons.inventory_2_outlined, size: 38, color: textSub.withValues(alpha: 0.5)),
//                     const SizedBox(height: 10),
//                     Text('No components or parts assigned yet.', style: TextStyle(color: textSub, fontSize: 13)),
//                     const SizedBox(height: 12),
//                     OutlinedButton.icon(
//                       style: OutlinedButton.styleFrom(
//                         foregroundColor: const Color(0xFF2563EB),
//                         side: const BorderSide(color: Color(0xFF2563EB)),
//                         minimumSize: const Size(0, 36),
//                         padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
//                         shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
//                       ),
//                       onPressed: () => _openAddComponentDialog(prj['project_id']),
//                       icon: const Icon(Icons.add_rounded, size: 16),
//                       label: const Text('Add Component Now', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
//                     ),
//                   ],
//                 ),
//               ),
//             )
//           else
//             ListView.builder(
//               shrinkWrap: true,
//               physics: const NeverScrollableScrollPhysics(),
//               itemCount: materials.length,
//               itemBuilder: (context, idx) {
//                 final m = materials[idx];
//                 final status = (m['status'] ?? 'Required').toString();
// 
//                 Color statusColor = const Color(0xFF2563EB); // Blue for Issued
//                 if (status == 'Required') statusColor = const Color(0xFFF59E0B);
//                 if (status == 'Consumed') statusColor = const Color(0xFF10B981);
//                 if (status == 'Returned') statusColor = Colors.grey;
// 
//                 return Container(
//                   margin: const EdgeInsets.only(bottom: 12),
//                   padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
//                   decoration: BoxDecoration(
//                     color: itemBg,
//                     borderRadius: BorderRadius.circular(12),
//                     border: Border.all(color: cardBorder),
//                     boxShadow: const [],
//                   ),
//                   child: Row(
//                     children: [
//                       Container(
//                         padding: const EdgeInsets.all(8),
//                         decoration: BoxDecoration(
//                           color: const Color(0xFF2563EB).withValues(alpha: 0.12),
//                           borderRadius: BorderRadius.circular(10),
//                         ),
//                         child: const Icon(Icons.memory_rounded, color: Color(0xFF2563EB), size: 18),
//                       ),
//                       const SizedBox(width: 14),
//                       Expanded(
//                         child: Column(
//                           crossAxisAlignment: CrossAxisAlignment.start,
//                           children: [
//                             Text(
//                               m['material_name'] ?? 'Unnamed Component',
//                               style: TextStyle(color: textTitle, fontSize: 13.5, fontWeight: FontWeight.bold),
//                             ),
//                             const SizedBox(height: 3),
//                             Text(
//                               'Required: ${m['quantity_required']} ${m['unit'] ?? 'PCS'}',
//                               style: TextStyle(color: textSub, fontSize: 11.5),
//                             ),
//                           ],
//                         ),
//                       ),
                      // Status Badge
//                       Container(
//                         padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
//                         decoration: BoxDecoration(
//                           color: statusColor.withValues(alpha: 0.12),
//                           borderRadius: BorderRadius.circular(6),
//                         ),
//                         child: Text(
//                           status,
//                           style: TextStyle(color: statusColor, fontSize: 11, fontWeight: FontWeight.bold),
//                         ),
//                       ),
//                       const SizedBox(width: 8),
                      // 🗑️ Delete Component Button
//                       IconButton(
//                         icon: const Icon(Icons.delete_outline, size: 17, color: Colors.redAccent),
//                         tooltip: 'Remove Component',
//                         splashRadius: 16,
//                         padding: EdgeInsets.zero,
//                         constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
//                         onPressed: () => _confirmDeleteComponent(m),
//                       ),
//                     ],
//                   ),
//                 );
//               },
//             ),
//         ],
//       );
//   }
}

// =========================================================================
// 📂 1. PROJECT CARD (HOVER ANIMATED - MATCHING DEPARTMENTS)
// =========================================================================
class _ProjectUnitCard extends StatefulWidget {
  final dynamic prj;
  final Color cardBg;
  final Color cardBorder;
  final Color textTitle;
  final Color textSub;
  final bool isDark;
  final bool canEdit;
  final bool canDelete;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _ProjectUnitCard({
    required this.prj,
    required this.cardBg,
    required this.cardBorder,
    required this.textTitle,
    required this.textSub,
    required this.isDark,
    this.canEdit = false,
    this.canDelete = false,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  State<_ProjectUnitCard> createState() => _ProjectUnitCardState();
}

class _ProjectUnitCardState extends State<_ProjectUnitCard> {
  bool _hovered = false;
  static const Color _accent = Color(0xFF059669);

  @override
  Widget build(BuildContext context) {
    final prj = widget.prj;
    final totalTasks = prj['total_tasks'] ?? 0;
    final completedTasks = prj['completed_tasks'] ?? 0;
    final progress = totalTasks > 0 ? (completedTasks / totalTasks) : 0.0;
    // 🎨 Progress % ke hisaab se dynamic colorful shades:
    final Color progressBarColor = progress >= 1.0
        ? const Color(0xFF10B981) // 🟢 100% Done: Emerald Green
        : progress >= 0.70
        ? const Color(0xFF0EA5E9) // 🔵 70% - 99%: Sky / Cyan Blue
        : progress >= 0.40
        ? const Color(0xFF8B5CF6) // 🟣 40% - 69%: Royal Purple
        : progress > 0.0
        ? const Color(0xFFF59E0B) // 🟠 1% - 39%: Amber Orange
        : const Color(0xFF94A3B8); // ⚪ 0% (Not started): Soft Slate Gray
    final isDark = widget.isDark;
    final textTitle = widget.textTitle;
    final textSub = widget.textSub;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        transform: Matrix4.translationValues(0, _hovered ? -3 : 0, 0),
        decoration: BoxDecoration(
          color: widget.cardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: _hovered
                ? _accent.withValues(alpha: 0.55)
                : widget.cardBorder,
            width: _hovered ? 1.4 : 1.1,
          ),
          boxShadow: const [],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: widget.onTap,
                hoverColor: _accent.withValues(alpha: 0.03),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981).withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              prj['project_code'] ?? 'PRJ',
                              style: const TextStyle(color: Color(0xFF10B981), fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                          ),
                          if (prj['department_name'] != null && prj['department_name'].toString().trim().isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF3B82F6).withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: const Color(0xFF3B82F6).withValues(alpha: 0.25), width: 0.8),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.apartment_rounded, size: 11, color: Color(0xFF3B82F6)),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        prj['department_name'],
                                        style: const TextStyle(color: Color(0xFF3B82F6), fontSize: 10, fontWeight: FontWeight.bold),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFF059669).withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              prj['status'] ?? 'Active',
                              style: const TextStyle(color: Color(0xFF059669), fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                          ),
                          const SizedBox(width: 4),
                          // 3-DOTS OPTIONS MENU (Edit & Delete - Permission Controlled)
                          if (widget.canEdit || widget.canDelete)
                            Theme(
                              data: Theme.of(context).copyWith(
                                cardColor: isDark ? const Color(0xFF0F172A) : Colors.white,
                              ),
                              child: PopupMenuButton<String>(
                                icon: Container(
                                  padding: const EdgeInsets.all(5),
                                  decoration: BoxDecoration(
                                    color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.05),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: isDark ? Colors.white.withValues(alpha: 0.12) : const Color(0xFF0F172A),
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.more_vert_rounded,
                                    size: 16,
                                    color: textTitle.withValues(alpha: 0.8),
                                  ),
                                ),
                                padding: EdgeInsets.zero,
                                elevation: 12,
                                shadowColor: Colors.black.withValues(alpha: 0.3),
                                offset: const Offset(0, 38),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  side: BorderSide(
                                    color: isDark ? Colors.white.withValues(alpha: 0.12) : const Color(0xFF0F172A),
                                    width: 1.2,
                                  ),
                                ),
                                onSelected: (val) {
                                  if (val == 'edit') {
                                    widget.onEdit();
                                  } else if (val == 'delete') {
                                    widget.onDelete();
                                  }
                                },
                                itemBuilder: (ctx) => [
                                  if (widget.canEdit)
                                    PopupMenuItem<String>(
                                      value: 'edit',
                                      height: 44,
                                      child: Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.all(6),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF10B981).withValues(alpha: 0.14),
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: const Icon(Icons.edit_outlined, size: 15, color: Color(0xFF10B981)),
                                          ),
                                          const SizedBox(width: 12),
                                          Text(
                                            'Edit Project',
                                            style: TextStyle(color: textTitle, fontSize: 13, fontWeight: FontWeight.w600),
                                          ),
                                        ],
                                      ),
                                    ),
                                  if (widget.canEdit && widget.canDelete)
                                    const PopupMenuDivider(height: 1),
                                  if (widget.canDelete)
                                    PopupMenuItem<String>(
                                      value: 'delete',
                                      height: 44,
                                      child: Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.all(6),
                                            decoration: const BoxDecoration(
                                              color: Color(0x23EF4444),
                                              borderRadius: BorderRadius.all(Radius.circular(8)),
                                            ),
                                            child: const Icon(Icons.delete_outline_rounded, size: 15, color: Colors.redAccent),
                                          ),
                                          const SizedBox(width: 12),
                                          const Text(
                                            'Delete Project',
                                            style: TextStyle(color: Colors.redAccent, fontSize: 13, fontWeight: FontWeight.w600),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        prj['project_name'] ?? 'Untitled Project',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      if (prj['client_name'] != null && prj['client_name'].toString().isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text('Product / Client: ${prj['client_name']}', style: TextStyle(color: textSub, fontSize: 12)),
                      ],
                      const Spacer(),
                      Row(
                        children: [
                          const Icon(Icons.person_pin_rounded, color: Color(0xFF10B981), size: 16),
                          const SizedBox(width: 5),
                          Text('Lead: ${prj['leader_name'] ?? 'Unassigned'}', style: TextStyle(color: textTitle, fontSize: 12, fontWeight: FontWeight.w600)),
                          const Spacer(),
                          const Icon(Icons.people_alt_outlined, color: Color(0xFF2563EB), size: 15),
                          const SizedBox(width: 4),
                          Text('${prj['total_members'] ?? 1} Members', style: TextStyle(color: textSub, fontSize: 12)),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 6,
                          backgroundColor: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : const Color(0xFFE2E8F0),
                          valueColor: AlwaysStoppedAnimation<Color>(progressBarColor),
                        ),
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
}

// =========================================================================
// ⚡ 2. GENERAL TASK KANBAN CARD (HOVER ANIMATED)
// =========================================================================
class _GeneralTaskKanbanCard extends StatefulWidget {
  final dynamic task;
  final Color columnColor;
  final Color taskCardBg;
  final Color cardBorder;
  final Color textTitle;
  final Color textSub;
  final bool isDark;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final Function(int, String) onStatusChange;
  final Color Function(String) getPriorityColor;
  final Color Function(String) getAvatarColor;
  final Widget? Function(dynamic, bool, Color) buildDueDateChip;
  final String Function(dynamic) getTaskStatus;
  final String Function(String) getTaskStatusLabel;
  final bool Function(dynamic) isTaskOverdue;
  final bool canEdit;
  final bool canDelete;
  final bool isAssignee;

  const _GeneralTaskKanbanCard({
    required this.task,
    required this.columnColor,
    required this.taskCardBg,
    required this.cardBorder,
    required this.textTitle,
    required this.textSub,
    required this.isDark,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
    this.canEdit = true,
    this.canDelete = true,
    this.isAssignee = false,
    required this.onStatusChange,
    required this.getPriorityColor,
    required this.getAvatarColor,
    required this.buildDueDateChip,
    required this.getTaskStatus,
    required this.getTaskStatusLabel,
    required this.isTaskOverdue,
  });

  @override
  State<_GeneralTaskKanbanCard> createState() => _GeneralTaskKanbanCardState();
}

class _GeneralTaskKanbanCardState extends State<_GeneralTaskKanbanCard> {
  bool _hovered = false;
  static const Color _accent = Color(0xFF059669);

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final status = widget.getTaskStatus(task);
    final isDone = status == 'DONE';
    final isOverdue = widget.isTaskOverdue(task);
    final priority = (task['priority'] ?? 'MEDIUM').toString().toUpperCase();
    final priorityColor = widget.getPriorityColor(priority);
    final workerName = (task['assigned_worker'] ?? '').toString().trim();
    final subtasks = (task['subtasks'] as List<dynamic>?) ?? [];
    final doneSubtasks = subtasks
        .where((s) => s['is_completed'] == 1 || s['is_completed'] == true)
        .length;
    final dueChip = widget.buildDueDateChip(task, isDone, widget.textSub);

    final nextStatus = nextTaskStatus(task);
    final nextLabel = nextStatus == 'IN_PROGRESS'
        ? 'Start'
        : nextStatus == 'REVIEW'
            ? 'Review'
            : (nextStatus == 'DONE' ? 'Complete' : 'Reopen');

    final isMobile = MediaQuery.of(context).size.width < 820;
    final mobileTextTitle = widget.isDark ? Colors.white : const Color(0xFF0F172A);
    final mobileTextSub = widget.isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    // 📱 MOBILE: DESIGN B (ULTRA-COMPACT LIST ITEM - 55-60PX HEIGHT)
    if (isMobile) {
      return _buildMobileCompactListItem(
        context: context,
        task: task,
        status: status,
        isDone: isDone,
        isOverdue: isOverdue,
        priority: priority,
        priorityColor: priorityColor,
        workerName: workerName,
        subtasks: subtasks,
        doneSubtasks: doneSubtasks,
        nextStatus: nextStatus,
        mobileTextTitle: mobileTextTitle,
        mobileTextSub: mobileTextSub,
      );
    }

    final priorityLabel = priority.isEmpty
        ? 'Medium'
        : '${priority[0].toUpperCase()}${priority.substring(1).toLowerCase()}';

    final baseBorderColor = isOverdue
        ? const Color(0xFFFCA5A5)
        : widget.cardBorder;

    final hoverBorderColor = isOverdue
        ? const Color(0xFFEF4444).withValues(alpha: 0.7)
        : _accent.withValues(alpha: 0.55);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        margin: const EdgeInsets.only(bottom: 10),
        transform: Matrix4.translationValues(0, _hovered ? -2 : 0, 0),
        decoration: BoxDecoration(
          color: widget.taskCardBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: _hovered ? hoverBorderColor : baseBorderColor,
            width: _hovered ? 1.3 : 1.0,
          ),
          boxShadow: const [],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: widget.onTap,
            hoverColor: _accent.withValues(alpha: 0.02),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                        decoration: BoxDecoration(
                          color: priorityColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          priorityLabel,
                          style: TextStyle(
                            color: priorityColor,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (task['task_id'] != null) ...[
                        const SizedBox(width: 8),
                        Text(
                          '#${task['task_id']}',
                          style: TextStyle(
                            color: widget.textSub,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                      const Spacer(),
                      if (widget.canEdit)
                        IconButton(
                          icon: Icon(Icons.edit_outlined, size: 15, color: widget.textSub),
                          tooltip: 'Edit task',
                          splashRadius: 14,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                          onPressed: widget.onEdit,
                        ),
                      if (widget.canDelete) ...[
                        if (widget.canEdit) const SizedBox(width: 2),
                        Builder(
                          builder: (_) {
                            final isTaskActive = task['is_active'] == null ||
                                task['is_active'] == 1 ||
                                task['is_active'] == true;
                            return IconButton(
                              icon: Icon(
                                isTaskActive
                                    ? Icons.pause_circle_outline_rounded
                                    : Icons.check_circle_outline_rounded,
                                size: 15,
                                color: isTaskActive
                                    ? const Color(0xFFD97706)
                                    : const Color(0xFF059669),
                              ),
                              tooltip: isTaskActive ? 'Deactivate task' : 'Reactivate task',
                              splashRadius: 14,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                              onPressed: widget.onDelete,
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    task['title'] ?? 'Untitled',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isDone ? widget.textTitle.withValues(alpha: 0.72) : widget.textTitle,
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5,
                      height: 1.25,
                      decoration: isDone ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  if (task['description'] != null && task['description'].toString().trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      task['description'],
                      style: TextStyle(color: widget.textSub, fontSize: 11.5, height: 1.3),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  if (dueChip != null) ...[
                    const SizedBox(height: 8),
                    Align(alignment: Alignment.centerLeft, child: dueChip),
                  ],
                  if (subtasks.isNotEmpty) ...[
                    const SizedBox(height: 9),
                    Row(
                      children: [
                        Icon(Icons.checklist_rounded, size: 12.5, color: widget.textSub),
                        const SizedBox(width: 4),
                        Text(
                          '$doneSubtasks/${subtasks.length} subtasks',
                          style: TextStyle(color: widget.textSub, fontSize: 10.5, fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                        Text(
                          '${((doneSubtasks / subtasks.length) * 100).round()}%',
                          style: TextStyle(
                            color: doneSubtasks == subtasks.length
                                ? const Color(0xFF10B981)
                                : widget.textSub,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: doneSubtasks / subtasks.length,
                        minHeight: 4,
                        backgroundColor: widget.isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : const Color(0xFFE2E8F0),
                        valueColor: AlwaysStoppedAnimation(
                          doneSubtasks == subtasks.length
                              ? const Color(0xFF10B981)
                              : const Color(0xFF3B82F6),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            radius: 9,
                            backgroundColor: widget.getAvatarColor(workerName),
                            child: Text(
                              workerName.isNotEmpty ? workerName[0].toUpperCase() : '?',
                              style: const TextStyle(
                                fontSize: 8.5,
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          if (task['assignees'] is List && (task['assignees'] as List).length > 1) ...[
                            const SizedBox(width: 3),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10B981).withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '+${(task['assignees'] as List).length - 1}',
                                style: const TextStyle(color: Color(0xFF10B981), fontSize: 8.5, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          workerName.isEmpty ? 'Unassigned' : workerName,
                          style: TextStyle(color: widget.textTitle, fontSize: 11.5),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      if (widget.isAssignee)
                        Tooltip(
                          message: 'Move to ${widget.getTaskStatusLabel(nextStatus)}',
                          child: InkWell(
                            onTap: () => widget.onStatusChange(task['task_id'], nextStatus),
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                              decoration: BoxDecoration(
                                color: widget.isDark ? Colors.white.withValues(alpha: 0.04) : Colors.white,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: widget.cardBorder,
                                  width: 1.0,
                                ),
                              ),
                              child: Text(
                                nextLabel,
                                style: const TextStyle(
                                  color: Color(0xFF059669),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        Tooltip(
                          message: 'Status: ${widget.getTaskStatusLabel(status)} (Only assigned employee can update)',
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
                            decoration: BoxDecoration(
                              color: widget.isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: widget.isDark ? Colors.white12 : const Color(0xFF0F172A),
                                width: 0.8,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.lock_outline_rounded, size: 10.5, color: widget.textSub.withValues(alpha: 0.7)),
                                const SizedBox(width: 3.5),
                                Text(
                                  widget.getTaskStatusLabel(status),
                                  style: TextStyle(
                                    color: widget.textSub,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ================= 📱 ULTRA-COMPACT MOBILE LIST ITEM (DESIGN B) =================
  Widget _buildMobileCompactListItem({
    required BuildContext context,
    required dynamic task,
    required String status,
    required bool isDone,
    required bool isOverdue,
    required String priority,
    required Color priorityColor,
    required String workerName,
    required List<dynamic> subtasks,
    required int doneSubtasks,
    required String nextStatus,
    required Color mobileTextTitle,
    required Color mobileTextSub,
  }) {
    DateTime? due;
    if (task['due_date'] != null) {
      try {
        due = DateTime.parse(task['due_date'].toString());
      } catch (_) {}
    }

    final assignees = (task['assignees'] is List) ? (task['assignees'] as List) : [];
    final assigneesCount = assignees.length;

    String? dueLabel;
    Color dueColor = mobileTextSub;
    if (due != null) {
      const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      dueLabel = '${due.day} ${months[due.month - 1]}';
      if (isDone) {
        dueColor = const Color(0xFF10B981);
      } else if (isOverdue) {
        dueColor = const Color(0xFFEF4444);
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 7),
      decoration: BoxDecoration(
        color: isDone
            ? (widget.isDark ? const Color(0xFF1E293B).withValues(alpha: 0.5) : const Color(0xFFF4F4F5))
            : (widget.isDark ? const Color(0xFF1E293B) : const Color(0xFFFFFFFF)),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isOverdue
              ? const Color(0xFFEF4444).withValues(alpha: 0.35)
              : (widget.isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE4E4E7)),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: widget.isDark ? 0.22 : 0.03),
            blurRadius: 6,
            offset: const Offset(0, 1.5),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: widget.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8.5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // 1. Status Toggle Check Icon (Interactive only for assigned employee)
                Tooltip(
                  message: widget.isAssignee ? 'Change status' : 'Status: $status (Only assigned employee can update)',
                  child: InkWell(
                    onTap: widget.isAssignee ? () => widget.onStatusChange(task['task_id'], nextStatus) : null,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.only(right: 9, top: 1, bottom: 1),
                      child: Icon(
                        isDone
                            ? Icons.check_circle_rounded
                            : (status == 'IN_PROGRESS'
                                ? Icons.timelapse_rounded
                                : Icons.radio_button_unchecked_rounded),
                        size: 21,
                        color: isDone
                            ? (widget.isDark ? Colors.white : const Color(0xFF18181B))
                            : (status == 'IN_PROGRESS'
                                ? const Color(0xFFF59E0B)
                                : (widget.isAssignee
                                    ? (widget.isDark ? Colors.white54 : const Color(0xFF71717A))
                                    : (widget.isDark ? Colors.white24 : const Color(0xFFA1A1AA)))),
                      ),
                    ),
                  ),
                ),

                // 2. Middle Content (Title + Meta row)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Line 1: Title (#09090B)
                      Text(
                        task['title'] ?? 'Untitled',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isDone
                              ? (widget.isDark ? Colors.white38 : const Color(0xFF71717A))
                              : (widget.isDark ? Colors.white : const Color(0xFF09090B)),
                          fontWeight: FontWeight.w600,
                          fontSize: 13.5,
                          letterSpacing: -0.2,
                          decoration: isDone ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      const SizedBox(height: 3),
                      // Line 2: Meta Info (Body #52525B, Muted #71717A)
                      Row(
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(color: priorityColor, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            priority,
                            style: TextStyle(
                              color: priorityColor,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (task['task_id'] != null) ...[
                            Text(' · ', style: TextStyle(color: widget.isDark ? Colors.white38 : const Color(0xFF71717A), fontSize: 10)),
                            Text('#${task['task_id']}', style: TextStyle(color: widget.isDark ? Colors.white60 : const Color(0xFF71717A), fontSize: 10, fontWeight: FontWeight.w500)),
                          ],
                          if (subtasks.isNotEmpty) ...[
                            Text(' · ', style: TextStyle(color: widget.isDark ? Colors.white38 : const Color(0xFF71717A), fontSize: 10)),
                            Icon(Icons.checklist_rounded, size: 11, color: doneSubtasks == subtasks.length ? (widget.isDark ? Colors.white : const Color(0xFF18181B)) : (widget.isDark ? Colors.white60 : const Color(0xFF52525B))),
                            const SizedBox(width: 2),
                            Text(
                              '$doneSubtasks/${subtasks.length}',
                              style: TextStyle(
                                color: doneSubtasks == subtasks.length ? (widget.isDark ? Colors.white : const Color(0xFF18181B)) : (widget.isDark ? Colors.white70 : const Color(0xFF52525B)),
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                          if (workerName.isNotEmpty) ...[
                            Text(' · ', style: TextStyle(color: widget.isDark ? Colors.white38 : const Color(0xFF71717A), fontSize: 10)),
                            Flexible(
                              child: Text(
                                workerName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: widget.isDark ? const Color(0xFF94A3B8) : const Color(0xFF52525B), fontSize: 10.5),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(width: 8),

                // 3. Right: Due Date Chip (#F4F4F5 / #E4E4E7)
                if (dueLabel != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: isOverdue
                          ? const Color(0xFFEF4444).withValues(alpha: 0.12)
                          : (widget.isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF4F4F5)),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: isOverdue
                            ? const Color(0xFFEF4444).withValues(alpha: 0.25)
                            : (widget.isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE4E4E7)),
                        width: 0.8,
                      ),
                    ),
                    child: Text(
                      dueLabel,
                      style: TextStyle(
                        color: isOverdue
                            ? const Color(0xFFEF4444)
                            : (widget.isDark ? const Color(0xFF94A3B8) : const Color(0xFF52525B)),
                        fontSize: 10,
                        fontWeight: isOverdue ? FontWeight.bold : FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],

                // 4. Right: Worker Avatar (+1 count badge)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 10,
                      backgroundColor: widget.getAvatarColor(workerName),
                      child: Text(
                        workerName.isNotEmpty ? workerName[0].toUpperCase() : '?',
                        style: const TextStyle(
                          fontSize: 9,
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (assigneesCount > 1) ...[
                      const SizedBox(width: 2),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                        decoration: BoxDecoration(
                          color: widget.isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFFF4F4F5),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: widget.isDark ? Colors.white.withValues(alpha: 0.15) : const Color(0xFFE4E4E7),
                            width: 0.8,
                          ),
                        ),
                        child: Text(
                          '+${assigneesCount - 1}',
                          style: TextStyle(
                            color: widget.isDark ? Colors.white : const Color(0xFF09090B),
                            fontSize: 8.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),

                // 5. Right: 3-dots Menu for Edit / Delete (on mobile, Edit is removed from 3-dots)
                if ((!(MediaQuery.of(context).size.width < 700) && widget.canEdit) || widget.canDelete)
                  PopupMenuButton<String>(
                    icon: Icon(Icons.more_vert_rounded, size: 16, color: widget.isDark ? Colors.white54 : const Color(0xFF71717A)),
                    splashRadius: 14,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                    tooltip: 'Options',
                    onSelected: (val) {
                      if (val == 'edit') widget.onEdit();
                      if (val == 'delete') widget.onDelete();
                    },
                    itemBuilder: (ctx) => [
                      if (!(MediaQuery.of(context).size.width < 700) && widget.canEdit)
                        PopupMenuItem(
                          value: 'edit',
                          height: 36,
                          child: Row(
                            children: [
                              Icon(Icons.edit_outlined, size: 15, color: widget.isDark ? Colors.white : const Color(0xFF18181B)),
                              const SizedBox(width: 8),
                              const Text('Edit Task', style: TextStyle(fontSize: 12.5)),
                            ],
                          ),
                        ),
                      if (widget.canDelete)
                        const PopupMenuItem(
                          value: 'delete',
                          height: 36,
                          child: Row(
                            children: [
                              Icon(Icons.delete_outline_rounded, size: 15, color: Colors.redAccent),
                              SizedBox(width: 8),
                              Text('Delete Task', style: TextStyle(fontSize: 12.5, color: Colors.redAccent)),
                            ],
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
  }
}

// =========================================================================
// 📋 3. PROJECT WORKSPACE TASK ITEM (HOVER ANIMATED)
// =========================================================================
class _ProjectWorkspaceTaskCard extends StatefulWidget {
  final dynamic task;
  final Color taskCardBg;
  final Color cardBorder;
  final Color textTitle;
  final Color textSub;
  final bool isDark;
  final bool isMobile;
  final VoidCallback onToggleStatus;
  final VoidCallback onOpenDetails;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final Function(int, bool) onToggleSubtask;
  final Function(int) onDeleteSubtask;
  final Function(int, String) onUpdateStatus;
  final Function(int, String) onAddSubtask;

  final bool canEdit;
  final bool canDelete;
  final bool isAssignee;

  const _ProjectWorkspaceTaskCard({
    required this.task,
    required this.taskCardBg,
    required this.cardBorder,
    required this.textTitle,
    required this.textSub,
    required this.isDark,
    required this.isMobile,
    this.canEdit = true,
    this.canDelete = true,
    this.isAssignee = false,
    required this.onToggleStatus,
    required this.onOpenDetails,
    required this.onEdit,
    required this.onDelete,
    required this.onToggleSubtask,
    required this.onDeleteSubtask,
    required this.onUpdateStatus,
    required this.onAddSubtask,
  });

  @override
  State<_ProjectWorkspaceTaskCard> createState() => _ProjectWorkspaceTaskCardState();
}

class _ProjectWorkspaceTaskCardState extends State<_ProjectWorkspaceTaskCard> {
  bool _hovered = false;
  static const Color _accent = Color(0xFF059669);

  @override
  Widget build(BuildContext context) {
    final t = widget.task;
    final subtasks = (t['subtasks'] as List<dynamic>?) ?? [];
    final priority = (t['priority'] ?? 'MEDIUM').toString().toUpperCase();
    final isDone = t['status'] == 'DONE';

    Color priColor = Colors.grey;
    if (priority == 'URGENT') priColor = const Color(0xFFEF4444);
    if (priority == 'HIGH') priColor = const Color(0xFFF97316);
    if (priority == 'MEDIUM') priColor = const Color(0xFFF59E0B);
    if (priority == 'LOW') priColor = const Color(0xFF10B981);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        margin: const EdgeInsets.only(bottom: 14),
        transform: Matrix4.translationValues(0, _hovered ? -3 : 0, 0),
        padding: EdgeInsets.symmetric(
          horizontal: widget.isMobile ? 14 : 18,
          vertical: widget.isMobile ? 12 : 16,
        ),
        decoration: BoxDecoration(
          color: widget.taskCardBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: _hovered ? _accent.withValues(alpha: 0.55) : widget.cardBorder,
            width: _hovered ? 1.4 : 1.1,
          ),
          boxShadow: const [],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // TOP ROW: Checkbox + Title + Action Icons
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  message: widget.isAssignee
                      ? 'Click to toggle status'
                      : 'Status: ${t['status'] ?? 'TODO'} (Only assigned employee can update)',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(4),
                    onTap: widget.isAssignee ? widget.onToggleStatus : null,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 1, right: 10),
                      child: Icon(
                        isDone ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                        color: isDone
                            ? const Color(0xFF10B981)
                            : (widget.isAssignee ? widget.textSub : widget.textSub.withValues(alpha: 0.35)),
                        size: 21,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: widget.onOpenDetails,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  t['title'] ?? '',
                                  style: TextStyle(
                                    color: isDone ? widget.textSub : widget.textTitle,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.bold,
                                    decoration: isDone ? TextDecoration.lineThrough : null,
                                  ),
                                ),
                              ),
                              if (!(MediaQuery.of(context).size.width < 700)) ...[
                                const SizedBox(width: 4),
                                Icon(Icons.arrow_forward_ios_rounded, size: 12, color: widget.textSub.withValues(alpha: 0.4)),
                              ],
                            ],
                          ),
                          if (t['description'] != null && t['description'].toString().isNotEmpty) ...[
                            const SizedBox(height: 5),
                            Text(
                              t['description'],
                              style: TextStyle(color: widget.textSub, fontSize: 12, height: 1.3),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Edit Button (Desktop only; removed on mobile)
                if (widget.canEdit && !(MediaQuery.of(context).size.width < 700))
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 17, color: Color(0xFF10B981)),
                    tooltip: 'Edit Task',
                    splashRadius: 16,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    onPressed: widget.onEdit,
                  ),
                // Delete Button (Permission Controlled)
                if (widget.canDelete) ...[
                  if (widget.canEdit && !(MediaQuery.of(context).size.width < 700)) const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 17, color: Colors.redAccent),
                    tooltip: 'Delete Task',
                    splashRadius: 16,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    onPressed: widget.onDelete,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),

            // MIDDLE ROW: Subtasks Checklist (Agar hain)
            if (subtasks.isNotEmpty) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: widget.isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ...subtasks.map((st) {
                      final stDone = st['is_completed'] == 1 || st['is_completed'] == true;
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3.0),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child: Tooltip(
                                message: widget.isAssignee
                                    ? (stDone ? 'Mark as incomplete' : 'Mark as complete')
                                    : 'Only assigned member or admin can toggle checklist',
                                child: Checkbox(
                                  value: stDone,
                                  activeColor: const Color(0xFF10B981),
                                  visualDensity: VisualDensity.compact,
                                  onChanged: widget.isAssignee
                                      ? (val) => widget.onToggleSubtask(st['subtask_id'], val ?? false)
                                      : null,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                st['title'] ?? '',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: stDone ? widget.textSub : widget.textTitle,
                                  decoration: stDone ? TextDecoration.lineThrough : null,
                                ),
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

            // BOTTOM ROW: Badges (Wrap for clean Mobile & Desktop wrapping)
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                // Worker
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 9,
                      backgroundColor: const Color(0xFF10B981),
                      child: Text(
                        (t['assigned_worker'] != null && t['assigned_worker'].isNotEmpty) ? t['assigned_worker'][0].toUpperCase() : 'W',
                        style: const TextStyle(fontSize: 8.5, color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(t['assigned_worker'] ?? 'Unassigned', style: TextStyle(color: widget.textTitle, fontSize: 12)),
                  ],
                ),

                // Priority
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                  decoration: BoxDecoration(color: priColor.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
                  child: Text(priority, style: TextStyle(color: priColor, fontSize: 10.5, fontWeight: FontWeight.bold)),
                ),

                // Status Pill (Clickable only for assigned employee)
                Tooltip(
                  message: widget.isAssignee
                      ? 'Click to change status'
                      : 'Status: ${t['status'] ?? 'TODO'} (Only assigned employee can update)',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: widget.isAssignee
                        ? () {
                            widget.onUpdateStatus(t['task_id'], nextTaskStatus(t));
                          }
                        : null,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                      decoration: BoxDecoration(
                        color: (isDone
                                ? const Color(0xFF10B981)
                                : (t['status'] == 'IN_PROGRESS' ? const Color(0xFFD97706) : Colors.grey))
                            .withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!widget.isAssignee) ...[
                            Icon(Icons.lock_outline_rounded,
                                size: 10.5,
                                color: isDone
                                    ? const Color(0xFF10B981)
                                    : (t['status'] == 'IN_PROGRESS' ? const Color(0xFFD97706) : widget.textSub)),
                            const SizedBox(width: 3.5),
                          ],
                          Text(
                            t['status'] ?? 'TODO',
                            style: TextStyle(
                              color: isDone
                                  ? const Color(0xFF10B981)
                                  : (t['status'] == 'IN_PROGRESS' ? const Color(0xFFD97706) : widget.textSub),
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // + Add Item Link (Visible only to assigned member or admin)
                if (widget.isAssignee) ...[
                  InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => widget.onAddSubtask(t['task_id'], t['title'] ?? ''),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: const [
                          Icon(Icons.add_circle_outline, size: 14, color: Color(0xFF10B981)),
                          SizedBox(width: 4),
                          Text('+ Add item', style: TextStyle(color: Color(0xFF10B981), fontSize: 11.5, fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
// =========================================================================
// 🖱️ REUSABLE HOVER CARD ITEM (SMOOTH LIFT & GLOW)
// =========================================================================
class _HoverCardItem extends StatefulWidget {
  final Widget child;
  final Color cardBg;
  final Color cardBorder;
  final bool isDark;
  final double borderRadius;
  final EdgeInsetsGeometry? margin;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;

  const _HoverCardItem({
    required this.child,
    required this.cardBg,
    required this.cardBorder,
    required this.isDark,
    this.borderRadius = 13,
    this.margin,
    this.padding,
    this.onTap,
  });

  @override
  State<_HoverCardItem> createState() => _HoverCardItemState();
}

class _HoverCardItemState extends State<_HoverCardItem> {
  bool _hovered = false;
  static const Color _accent = Color(0xFF059669);

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        margin: widget.margin,
        transform: Matrix4.translationValues(0, _hovered ? -2.5 : 0, 0),
        decoration: BoxDecoration(
          color: widget.cardBg,
          borderRadius: BorderRadius.circular(widget.borderRadius),
          border: Border.all(
            color: _hovered ? _accent.withValues(alpha: 0.55) : widget.cardBorder,
            width: _hovered ? 1.4 : 1.1,
          ),
          boxShadow: const [],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(widget.borderRadius),
          child: InkWell(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            onTap: widget.onTap,
            hoverColor: _accent.withValues(alpha: 0.03),
            child: Padding(
              padding: widget.padding ?? const EdgeInsets.all(12),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

class _DropdownSearchItem<T> {
  const _DropdownSearchItem({
    required this.value,
    required this.label,
    this.subtitle = '',
    required this.searchText,
  });

  final T value;
  final String label;
  final String subtitle;
  final String searchText;
}

class _SearchableOverlayDropdown<T> extends StatefulWidget {
  const _SearchableOverlayDropdown({
    required this.hint,
    required this.selectedValue,
    required this.items,
    required this.onSelected,
    required this.isDark,
    required this.fillColor,
    required this.borderColor,
    required this.textTitle,
    required this.textSub,
    this.height = 40,
    this.fontSize = 13,
    this.maxLabelWidth = 160,
    this.dropdownWidth = 270,
  });

  final String hint;
  final T? selectedValue;
  final List<_DropdownSearchItem<T>> items;
  final ValueChanged<T?> onSelected;
  final bool isDark;
  final Color fillColor;
  final Color borderColor;
  final Color textTitle;
  final Color textSub;
  final double height;
  final double fontSize;
  final double maxLabelWidth;
  final double dropdownWidth;

  @override
  State<_SearchableOverlayDropdown<T>> createState() =>
      _SearchableOverlayDropdownState<T>();
}

class _SearchableOverlayDropdownState<T>
    extends State<_SearchableOverlayDropdown<T>> {
  final LayerLink _layerLink = LayerLink();
  OverlayEntry? _overlayEntry;
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _removeOverlay();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _removeOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  void _toggleDropdown() {
    if (_overlayEntry != null) {
      _removeOverlay();
      return;
    }

    _searchCtrl.clear();
    final overlay = Overlay.of(context);
    final bg = widget.isDark ? const Color(0xFF0F172A) : Colors.white;

    _overlayEntry = OverlayEntry(
      builder: (ctx) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _removeOverlay,
              child: const SizedBox.expand(),
            ),
          ),
          Positioned(
            width: widget.dropdownWidth,
            child: CompositedTransformFollower(
              link: _layerLink,
              showWhenUnlinked: false,
              offset: Offset(0, widget.height + 4),
              child: Material(
                elevation: 8,
                color: bg,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  constraints: const BoxConstraints(maxHeight: 320),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: widget.borderColor),
                  ),
                  child: StatefulBuilder(
                    builder: (ctx, setOverlayState) {
                      final q = _searchCtrl.text.trim().toLowerCase();
                      final filtered = q.isEmpty
                          ? widget.items
                          : widget.items
                              .where((i) => i.searchText.toLowerCase().contains(q))
                              .toList();

                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
                            child: SizedBox(
                              height: 36,
                              child: TextField(
                                controller: _searchCtrl,
                                autofocus: true,
                                onChanged: (_) => setOverlayState(() {}),
                                style: TextStyle(color: widget.textTitle, fontSize: 12.5),
                                decoration: InputDecoration(
                                  hintText: 'Search...',
                                  hintStyle: TextStyle(color: widget.textSub, fontSize: 12),
                                  prefixIcon: Icon(Icons.search_rounded, size: 16, color: widget.textSub),
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    borderSide: BorderSide(color: widget.borderColor),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    borderSide: BorderSide(color: widget.borderColor),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    borderSide: const BorderSide(color: Color(0xFF059669), width: 1.2),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Divider(height: 1, color: widget.borderColor),
                          Flexible(
                            child: ListView(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              shrinkWrap: true,
                              children: [
                                if (widget.selectedValue != null)
                                  InkWell(
                                    onTap: () {
                                      _removeOverlay();
                                      widget.onSelected(null);
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      child: Row(
                                        children: [
                                          Icon(Icons.clear_rounded, size: 15, color: widget.textSub),
                                          const SizedBox(width: 6),
                                          Text('Clear selection', style: TextStyle(color: widget.textSub, fontSize: 12)),
                                        ],
                                      ),
                                    ),
                                  ),
                                if (filtered.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 16),
                                    child: Center(
                                      child: Text('No match found', style: TextStyle(color: widget.textSub, fontSize: 12)),
                                    ),
                                  )
                                else
                                  ...filtered.map((item) {
                                    final isSelected = item.value == widget.selectedValue;
                                    return InkWell(
                                      onTap: () {
                                        _removeOverlay();
                                        widget.onSelected(item.value);
                                      },
                                      child: Container(
                                        color: isSelected
                                            ? const Color(0xFF059669).withValues(alpha: 0.08)
                                            : Colors.transparent,
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    item.label,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      color: widget.textTitle,
                                                      fontSize: 12.5,
                                                      fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                                                    ),
                                                  ),
                                                  if (item.subtitle.isNotEmpty)
                                                    Text(
                                                      item.subtitle,
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: TextStyle(color: widget.textSub, fontSize: 11),
                                                    ),
                                                ],
                                              ),
                                            ),
                                            if (isSelected)
                                              const Icon(Icons.check_rounded, size: 16, color: Color(0xFF059669)),
                                          ],
                                        ),
                                      ),
                                    );
                                  }),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    overlay.insert(_overlayEntry!);
  }

  @override
  Widget build(BuildContext context) {
    final selectedItem = widget.selectedValue == null
        ? null
        : widget.items.cast<_DropdownSearchItem<T>?>().firstWhere(
              (i) => i?.value == widget.selectedValue,
              orElse: () => null,
            );
    final isSelected = selectedItem != null;

    return CompositedTransformTarget(
      link: _layerLink,
      child: InkWell(
        onTap: _toggleDropdown,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: widget.height,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: widget.fillColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected ? const Color(0xFF059669) : widget.borderColor,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: widget.maxLabelWidth),
                child: Text(
                  selectedItem?.label ?? widget.hint,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isSelected ? widget.textTitle : widget.textSub,
                    fontSize: widget.fontSize,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.keyboard_arrow_down_rounded, size: 17, color: widget.textSub),
            ],
          ),
        ),
      ),
    );
  }
}
