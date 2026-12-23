import 'dart:async';
import 'dart:convert';
import 'dart:ui';
import 'package:http/http.dart' as http;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import '../../core/network/session_manager.dart';
import '../../core/network/api_client.dart';
import '../../core/utils/display_name.dart';
import '../../core/widgets/botanical_background.dart';
import '../02_auth/login_screen.dart';
import '../04_hr_module/employee_management_screen.dart';
import '../04_hr_module/employee_onboarding_screen.dart';
import '../04_hr_module/attendance_screen.dart';
import '../04_hr_module/biometric_import_screen.dart';
import '../../core/theme/theme_controller.dart';
import '../04_hr_module/leave_management_screen.dart';
import '../../core/widgets/animated_donut_chart.dart';
import '../../core/widgets/mobile_ui.dart';
import '../../core/widgets/mobile_carousel.dart';
import '../05_tasks/project_tasks_screen.dart';
import '../05_tasks/project_edit_screen.dart';
import '../05_tasks/task_review_screen.dart';
import '../05_tasks/employee_report_screen.dart';
import '../04_hr_module/employee_details_screen.dart';
import '../04_hr_module/salary_increment_screen.dart';
import '../04_hr_module/departments_screen.dart';
import 'package:flutter/foundation.dart' show kIsWeb, debugPrint;
import '../../core/widgets/expandable_nav_bar.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/widgets/permission_sidebar.dart';
import '../../core/theme/enterprise_theme.dart';
import '../04_hr_module/attendance_settings_screen.dart';
import '../06_finance/finance_hub_screen.dart';
import 'requests_screen.dart';
import '../06_finance/bank_expenses/quick_bank_expense_tab.dart';
import '../06_finance/salary_components/salary_components_screen.dart';
import '../06_finance/salary_rules/salary_rules_screen.dart';
import '../06_finance/salary_payroll/payroll_approval_screen.dart';
import '../06_finance/salary_payroll/payroll_processing_screen.dart';
import '../06_finance/salary_payroll/salary_payments_screen.dart';
import '../06_finance/salary_templates/salary_templates_screen.dart';
import '../06_finance/expense_claims/my_expense_claims_screen.dart';
import '../06_finance/expense_claims/expense_claims_history_screen.dart';
import 'my_portal_screen.dart';
import '../06_finance/chart_of_accounts/chart_of_accounts_screen.dart';
/// Dashboard cards are a company-wide overview, so they never send
/// role/employee narrowing filters. Those filters belong to the detailed
/// Projects/Tasks screens; sending them here made every non-admin role's
/// counters 0 / 0 whenever the employee id was missing or not assigned.
///
/// The backend still scopes the request to the logged-in company via
/// `x-company-id` / JWT headers.
List<String> buildDashboardScopeQueryParams({
  required String role,
  required Map<String, bool> permissions,
  Object? employeeId,
  Object? userId,
}) {
  return const <String>[];
}

String _statusOf(dynamic item) {
  if (item is! Map) return '';
  return (item['status'] ?? '').toString().trim().toLowerCase();
}

bool isDoneTaskStatus(dynamic item) {
  final status = _statusOf(item);
  return status == 'done' || status == 'completed' || status == 'complete';
}

bool isCompletedProjectStatus(dynamic item) {
  final status = _statusOf(item);
  return status == 'completed' || status == 'complete' || status == 'done';
}

int countPendingTasks(List<dynamic> tasks) =>
    tasks.where((task) => !isDoneTaskStatus(task)).length;

int countPendingProjects(List<dynamic> projects) =>
    projects.where((project) => !isCompletedProjectStatus(project)).length;

int countCompletedProjects(List<dynamic> projects) =>
    projects.where(isCompletedProjectStatus).length;

/// Settings & Logs identity labels.
///
/// The employee API already returns a human `designation` and a joined
/// `role_name`. These helpers keep null/blank/raw-id values out of the UI and
/// prefer the job title over the generic access role.
String niceNameLabel(dynamic value, [String fallback = 'Employee']) {
  final raw = (value ?? '').toString().trim();
  if (raw.isEmpty || raw.toLowerCase() == 'null') return fallback;
  if (double.tryParse(raw) != null) return fallback;
  return raw;
}

String designationLabel(Map<String, dynamic>? employee, [String? roleFallback]) {
  final designation = niceNameLabel(employee?['designation'], '');
  if (designation.isNotEmpty) return designation;
  return niceNameLabel(employee?['role_name'], roleFallback ?? 'Employee');
}

Map<String, dynamic>? currentEmployeeFrom(
  List<dynamic> employees, {
  int? employeeId,
  int? userId,
  String? email,
}) {
  for (final row in employees) {
    if (row is! Map) continue;
    final emp = Map<String, dynamic>.from(row);
    if (employeeId != null &&
        int.tryParse(emp['employee_id']?.toString() ?? '') == employeeId) {
      return emp;
    }
    if (userId != null &&
        int.tryParse(emp['user_id']?.toString() ?? '') == userId) {
      return emp;
    }
    final rowEmail = (emp['email'] ?? '').toString().trim().toLowerCase();
    if (email != null && rowEmail.isNotEmpty && rowEmail == email.trim().toLowerCase()) {
      return emp;
    }
  }
  return null;
}

class AdminDashboardScreen extends StatefulWidget {
  final String companyName;
  final String adminEmail;
  final String role;


  const AdminDashboardScreen({
    super.key,
    required this.companyName,
    required this.adminEmail,
    required this.role,
  });

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen>
    with SingleTickerProviderStateMixin {
  static String get _apiHost => ApiClient.apiHost;

  // Kaunsa tab abhi active hai
  String _selectedMenu = 'Dashboard';
  String? _selectedSubMenu;
  Widget? _workspaceCustomScreen;
  final GlobalKey<NavigatorState> _contentNavigatorKey = GlobalKey<NavigatorState>();
  final ValueNotifier<int> _workspaceVersion = ValueNotifier<int>(0);
  final ValueNotifier<bool> _hasPushedRoute = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isMobileNavVisible = ValueNotifier<bool>(true);
  late final NavigatorObserver _workspaceObserver = _WorkspaceNavObserver(
    onChanged: (canPop) {
      if (_hasPushedRoute.value != canPop) {
        _hasPushedRoute.value = canPop;
      }
      if (!_isMobileNavVisible.value) {
        _isMobileNavVisible.value = true;
      }
    },
  );
  final Set<String> _expandedNavGroups = {};

  // Blur-out transition between bottom-nav tabs (mobile only).
  late final AnimationController _tabBlurController;
  String? _pendingMenu;
  static const double _tabBlurSigma = 20;

  // Backend se aane wala live staff count
  int _totalEmployees = 0;
  int _pendingTasksCount = 0;
  int _totalTasksCount = 0;
  bool _isLoadingStats = true;
  List<dynamic> _employees = [];
  List<dynamic> _departments = [];
  List<dynamic> _pendingApprovals = [];
  int _totalProjects = 0;
  int _pendingProjects = 0;
  int _completedProjects = 0;
  double _appraisalIndex = 0.0;
  double _attendanceRate = 0.0;
  double _taskRate = 0.0;
  double _qualityRate = 0.0;
  bool _hasPerformanceData = false;
  int _unreadNotifCount = 0;
  List<dynamic> _notifications = [];
  Timer? _notifTimer;
  bool _hasPendingReviewTasks = false;

  bool get _hasReviewTaskDot {
    if (_hasPendingReviewTasks) return true;
    return _notifications.any(
          (n) =>
      (n['is_read'] == 0 || n['is_read'] == false) &&
          (n['type'] == 'TASK_REVIEW_REQUEST' || n['type'] == 'TASK_REVIEW_ASSIGNED'),
    );
  }

  bool get _hasLeaveDot {
    if (_hasPermission('leaves_approve') &&
        _pendingApprovals.any((a) => a is Map && a['kind'] == 'leave')) {
      return true;
    }
    return _notifications.any(
      (n) =>
          (n['is_read'] == 0 || n['is_read'] == false) &&
          ((_hasPermission('leaves_approve') && n['type'] == 'LEAVE_REQUEST') ||
              n['type'] == 'LEAVE_STATUS'),
    );
  }

  // 🔐 Permissions Map (Logged-in user ke allowed/denied features)
  Map<String, bool> _permissions = {};
  String _displayName = '';
  int? _sessionEmployeeId;
  int? _sessionUserId;

  // Permission-driven navigation. Super Admin keeps the original sidebar.
  List<AppNavGroup> _navGroups = const [];
  String _activeNavId = 'dashboard';

  bool get _useDynamicSidebar => false;

  @override
  void initState() {
    super.initState();

    // Show the Dashboard entry immediately, then refine it once the stored
    // permissions are loaded. Super Admin never uses this tree.
    _navGroups = AppNavResolver.resolve(widget.role, const {});

    _tabBlurController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    )..addStatusListener(_onTabBlurStatus);

    _loadSessionInfo();
    _loadPermissions(); // 👈 Pehle user ki permissions load karein
    _fetchLiveStats();
    _fetchNotifications();

    // 🔔 Auto-check notifications every 10 seconds
    _notifTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted) _fetchNotifications();
    });
  }

  Future<void> _loadSessionInfo() async {
    final session = await SessionManager.getUserSession();
    final storedName = (session['fullName'] as String?)?.trim();
    if (!mounted) return;
    setState(() {
      if (storedName != null && storedName.isNotEmpty) {
        _displayName = storedName;
      }
      _sessionEmployeeId = int.tryParse(session['employeeId']?.toString() ?? '');
      _sessionUserId = int.tryParse(session['userId']?.toString() ?? '');
    });
  }

  String get _companyLabel => cleanCompanyName(widget.companyName);

  String get _effectiveUserName {
    if (_displayName.isNotEmpty) return _displayName;
    final email = widget.adminEmail.trim();
    if (email.isNotEmpty) {
      final raw = email.split('@')[0];
      return raw.isNotEmpty ? (raw[0].toUpperCase() + raw.substring(1)) : 'Admin';
    }
    return 'Admin';
  }

  Widget _buildRoleBadge(String role, bool isDark, {bool isSmall = false}) {
    final cleanRole = role.trim().isNotEmpty ? role.trim() : 'Employee';
    final isSuper = cleanRole.toLowerCase().contains('super admin') || cleanRole.toLowerCase() == 'admin';
    final isManager = cleanRole.toLowerCase().contains('manager');

    Color badgeColor;
    IconData badgeIcon;
    String badgeLabel;

    if (isSuper) {
      badgeColor = const Color(0xFF8B5CF6); // Royal Violet / Purple
      badgeIcon = Icons.shield_rounded;
      badgeLabel = 'SUPER ADMIN';
    } else if (isManager) {
      badgeColor = const Color(0xFF0284C7); // Sky Blue
      badgeIcon = Icons.verified_user_rounded;
      badgeLabel = isSmall ? 'MANAGER' : cleanRole.toUpperCase();
    } else {
      badgeColor = const Color(0xFF059669); // Emerald Green
      badgeIcon = Icons.badge_rounded;
      badgeLabel = cleanRole.toUpperCase();
    }

    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: isSmall ? 7 : 11,
          vertical: isSmall ? 2 : 4.5,
        ),
        decoration: BoxDecoration(
          color: badgeColor.withValues(alpha: isDark ? 0.20 : 0.12),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: badgeColor.withValues(alpha: isDark ? 0.45 : 0.35),
            width: 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(badgeIcon, size: isSmall ? 10 : 13, color: badgeColor),
            SizedBox(width: isSmall ? 3.5 : 5),
            Text(
              badgeLabel,
              maxLines: 1,
              style: TextStyle(
                color: badgeColor,
                fontSize: isSmall ? 9.5 : 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.3,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Session storage se permissions load karne ka function
  Future<void> _loadPermissions() async {
    // account module deactivated: Super Admin bypass comment kiya hai
    // if (widget.role == 'Super Admin') return; // Super admin ko sab allow hai
    final perms = await SessionManager.getPermissions();
    if (mounted) {
      setState(() {
        _permissions = perms;
        // Sidebar, tab guard and screens all read the same permission map.
        _navGroups = AppNavResolver.resolve(widget.role, perms);
      });
      _fetchNotifications();
      _fetchLiveStats(); // Reload scoped notifications with permissions
    }
  }

  // Permission check helper (Pure dashboard me use hoga)
  bool _hasPermission(String key) {
    // account module deactivated: Super Admin full-true bypass comment kiya hai
    // if (widget.role == 'Super Admin') return true;
    if (widget.role == 'Super Admin' &&
        !SessionManager.optInAdminPermissions.contains(key)) {
      return true;
    }
    return _permissions[key] ?? false;
  }
  // Check karega ki kya HR ke kisi bhi ek feature ki permission mili hai
  bool get _hasAnyHrAccess {
    if (widget.role == 'Super Admin') return true;
    return _hasPermission('hr_view_directory') ||
        _hasPermission('hr_manage_departments') ||
        _hasPermission('attendance_view_logs') ||
        _hasPermission('leaves_apply') ||
        _hasPermission('leaves_approve');
  }

  /// Guards the older dashboard shortcuts as well. Super Admin resolves to
  /// `true` for every key, so its navigation behaviour stays identical.
  void _openWorkspaceModule(
    String menu, {
    String? subMenu,
    Widget? customScreen,
  }) {
    setState(() {
      _selectedMenu = menu;
      _selectedSubMenu = subMenu;
      _workspaceCustomScreen = customScreen;
      if (subMenu != null) {
        _expandedNavGroups.add(menu);
      }
    });
    _workspaceVersion.value++;
    if (menu == 'Dashboard') {
      _fetchLiveStats();
      _fetchNotifications();
      _fetchLiveStats();
    }
    final nav = _contentNavigatorKey.currentState;
    if (nav != null && nav.canPop()) {
      nav.popUntil((route) => route.isFirst);
    }
  }

  Future<T?> _pushInWorkspace<T>(Widget screen) {
    final nav = _contentNavigatorKey.currentState;
    if (nav != null) {
      return nav.push<T>(MaterialPageRoute(builder: (_) => screen));
    }
    return Navigator.push<T>(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );
  }

  Future<void> _pushGuarded(
    Widget screen, {
    required String permissionKey,
    required String moduleTitle,
  }) async {
    if (!_hasPermission(permissionKey)) {
      await _pushInWorkspace(AccessDeniedScreen(moduleTitle: moduleTitle));
      return;
    }
    await _pushInWorkspace(screen);
  }

  /// Single entry point for the permission-driven sidebar.
  Future<void> _onDynamicNavSelected(AppNavItem item) async {
    if (!AppNavResolver.canOpen(
      widget.role,
      _permissions,
      item.permissionKey,
    )) {
      if (mounted) {
        await _pushInWorkspace(AccessDeniedScreen(moduleTitle: item.label));
      }
      return;
    }

    setState(() => _activeNavId = item.id);

    if (item.targetMenu != null) {
      _openWorkspaceModule(item.targetMenu!);
      return;
    }

    final screen = item.screenBuilder?.call();
    if (screen == null) return;

    final key = item.permissionKey;
    final routedScreen = key == null
        ? screen
        : PermissionGate(
            permissionKey: key,
            moduleTitle: item.label,
            child: screen,
          );

    final parentMenu = switch (item.module) {
      AppNavModule.hr => 'HR & Employees',
      AppNavModule.finance => 'Accounts & Finance',
      AppNavModule.projects => 'Projects & Tasks',
      AppNavModule.inventory => 'Inventory & Stock',
      AppNavModule.manufacturing => 'Manufacturing & BOM',
      AppNavModule.system => 'My Portal',
      AppNavModule.general => 'Dashboard',
    };
    _openWorkspaceModule(
      parentMenu,
      subMenu: item.label,
      customScreen: routedScreen,
    );
  }

  // 1. BACKEND SE LIVE DATA FETCH KARNA
  Future<void> _fetchLiveStats() async {
    try {
      final session = await SessionManager.getUserSession();
      final headers = await ApiClient.getHeaders();

      // 1. Staff count
      final res = await ApiClient.get(Uri.parse('$_apiHost/api/hr/stats'), headers: headers);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true) {
          _totalEmployees = data['total'] ?? 0;
        }
      }

      // Resolve session context for role-based dashboard metrics
      final role = widget.role.isNotEmpty ? widget.role : (session['role'] as String? ?? 'Super Admin');
      final queryParts = buildDashboardScopeQueryParams(
        role: role,
        permissions: const {},
        employeeId: session['employeeId'],
        userId: session['userId'],
      );
      final queryString = queryParts.isEmpty ? '' : '?${queryParts.join('&')}';

      // 2. Tasks count. Keep each fetch isolated: an error here must not skip
      // the projects request below and silently leave both cards at 0.
      try {
        final taskRes = await ApiClient.get(Uri.parse('$_apiHost/api/tasks$queryString'), headers: headers);
        if (taskRes.statusCode == 200) {
          final taskData = jsonDecode(taskRes.body);
          if (taskData['success'] == true && taskData['data'] is List) {
            final list = List<dynamic>.from(taskData['data'] as List);
            _totalTasksCount = list.length;
            _pendingTasksCount = countPendingTasks(list);
          }
        }
      } catch (e) {
        debugPrint('Dashboard tasks fetch failed: $e');
      }

      // 3. Real Employees List
      try {
        final empRes = await ApiClient.get(Uri.parse('$_apiHost/api/hr/employees'), headers: headers);
        if (empRes.statusCode == 200) {
          final empData = jsonDecode(empRes.body);
          if (empData['success'] == true && empData['data'] is List) {
            _employees = empData['data'];
          }
        }
      } catch (e) {
        debugPrint('Dashboard employees fetch failed: $e');
      }

      // 4. Departments List
      try {
        final deptRes = await ApiClient.get(Uri.parse('$_apiHost/api/hr/departments'), headers: headers);
        if (deptRes.statusCode == 200) {
          final deptData = jsonDecode(deptRes.body);
          if (deptData['success'] == true && deptData['data'] is List) {
            _departments = deptData['data'];
          }
        }
      } catch (e) {
        debugPrint('Dashboard departments fetch failed: $e');
      }

      // 4B. Pending Approvals (Leaves & Module Access)
      try {
        final appRes = await ApiClient.get(Uri.parse('$_apiHost/api/hr/pending-approvals'), headers: headers);
        if (appRes.statusCode == 200) {
          final appData = jsonDecode(appRes.body);
          if (appData['success'] == true && appData['data'] is List) {
            _pendingApprovals = appData['data'];
          }
        } else {
          final lvRes = await ApiClient.get(Uri.parse('$_apiHost/api/hr/leaves'), headers: headers);
          if (lvRes.statusCode == 200) {
            final lvData = jsonDecode(lvRes.body);
            if (lvData['success'] == true && lvData['data'] is List) {
              _pendingApprovals = (lvData['data'] as List)
                  .where((l) => l is Map && (l['status'] ?? '').toString().trim().toLowerCase() == 'pending')
                  .map((l) {
                    final days = int.tryParse('${l['total_days'] ?? 1}') ?? 1;
                    return {
                      'kind': 'leave',
                      'id': l['leave_id'],
                      'name': l['full_name'] ?? 'Employee',
                      'subtitle': '${l['leave_type'] ?? 'Leave'}, $days ${days == 1 ? 'day' : 'days'}',
                    };
                  })
                  .toList();
            }
          }
        }
      } catch (e) {
        debugPrint('Dashboard pending approvals fetch failed: $e');
      }

      // 5. Projects Fetch Karna & Stats Calculate Karna
      try {
        final prjRes = await ApiClient.get(Uri.parse('$_apiHost/api/projects$queryString'), headers: headers);
        if (prjRes.statusCode == 200) {
          final prjData = jsonDecode(prjRes.body);
          if (prjData['success'] == true && prjData['data'] is List) {
            final list = List<dynamic>.from(prjData['data'] as List);
            _totalProjects = list.length;
            _pendingProjects = countPendingProjects(list);
            _completedProjects = countCompletedProjects(list);
          }
        }
      } catch (e) {
        debugPrint('Dashboard projects fetch failed: $e');
      }

      // 6. Real-time Team Performance Summary
      try {
        final perfRes = await ApiClient.get(Uri.parse('$_apiHost/api/hr/team-performance'));
        if (perfRes.statusCode == 200) {
          final perfData = jsonDecode(perfRes.body);
          if (perfData['success'] == true && perfData['data'] != null) {
            final p = perfData['data'];
            _appraisalIndex = (p['appraisal_index'] as num?)?.toDouble() ?? 0.0;
            _attendanceRate = (p['attendance_rate'] as num?)?.toDouble() ?? 0.0;
            _taskRate = (p['task_rate'] as num?)?.toDouble() ?? 0.0;
            _qualityRate = (p['quality_rate'] as num?)?.toDouble() ?? 0.0;
            final totalTasks = (p['total_tasks'] as num?)?.toInt() ?? 0;
            final totalDays = (p['total_attendance_days'] as num?)?.toInt() ?? 0;
            _hasPerformanceData = (totalTasks > 0 || totalDays > 0);
          }
        }
      } catch (_) {}

      if (mounted) {
        setState(() => _isLoadingStats = false);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingStats = false);
      }
    }
  }

  // 🔔 NOTIFICATIONS FETCH FUNCTION (User & Role targeted)
  Future<void> _fetchNotifications() async {
    try {
      final session = await SessionManager.getUserSession();
      final userId = session['userId'];
      final role = widget.role;
      final canApproveLeaves = _hasPermission('leaves_approve');

      final queryParts = <String>[];
      if (userId != null) queryParts.add('user_id=$userId');
      if (role.isNotEmpty) queryParts.add('role=${Uri.encodeComponent(role)}');
      queryParts.add('can_approve_leaves=$canApproveLeaves');

      String url = '$_apiHost/api/hr/notifications';
      if (queryParts.isNotEmpty) {
        url += '?${queryParts.join('&')}';
      }

      final res = await ApiClient.get(Uri.parse(url));
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        if (json['success'] == true && mounted) {
          setState(() {
            _unreadNotifCount = json['unreadCount'] ?? 0;
            _notifications = json['data'] ?? [];
          });
        }
      }

      if (_hasPermission('leaves_approve') || widget.role.trim().toLowerCase().contains('admin')) {
        final appRes = await ApiClient.get(Uri.parse('$_apiHost/api/hr/pending-approvals'));
        if (appRes.statusCode == 200 && mounted) {
          final appJson = jsonDecode(appRes.body);
          if (appJson['success'] == true && appJson['data'] is List) {
            setState(() => _pendingApprovals = appJson['data']);
          }
        }
      }

      if (_hasPermission('tasks_review') || _hasPermission('tasks_approve')) {
        final tParams = buildTaskQueryParams(
          role: role,
          permissions: _permissions,
          employeeId: _sessionEmployeeId,
          userId: userId,
        );
        final tQuery = tParams.isNotEmpty ? '?${tParams.join('&')}' : '';
        final tRes = await ApiClient.get(Uri.parse('$_apiHost/api/tasks$tQuery'));
        if (tRes.statusCode == 200 && mounted) {
          final tJson = jsonDecode(tRes.body);
          final list = (tJson['data'] as List?) ?? [];
          final isAdm = role.trim().toLowerCase() == 'super admin' || role.trim().toLowerCase() == 'admin';
          final hasPending = list.any((t) {
            final st = (t['status'] ?? '').toString().trim().toUpperCase();
            if (st != 'REVIEW') return false;
            if (isAdm) return true;
            final isAssignedBy =
                _sessionEmployeeId != null &&
                int.tryParse('${t['assigned_by'] ?? ''}') == _sessionEmployeeId;
            if (isAssignedBy) return true;
            if (t['project_id'] != null && _sessionEmployeeId != null) {
              final isLeader =
                  int.tryParse('${t['project_leader_id'] ?? ''}') == _sessionEmployeeId;
              final isManager =
                  int.tryParse('${t['head_user_id'] ?? ''}') == _sessionEmployeeId;
              if (isLeader || isManager) return true;
            }
            final revs = (t['reviewers'] as List?) ?? [];
            if (_sessionEmployeeId == null || revs.isEmpty) return false;
            return revs.any((r) => int.tryParse('${r['employee_id'] ?? ''}') == _sessionEmployeeId);
          });
          if (_hasPendingReviewTasks != hasPending && mounted) {
            setState(() => _hasPendingReviewTasks = hasPending);
          }
        }
      }
    } catch (_) {}
  }

  // 🔔 NOTIFICATIONS POPOVER PANEL
  void _showNotificationsDialog() {
    String filterTab = 'ALL'; // 'ALL' | 'UNREAD'
    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.25),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final isDark = ThemeController.isDarkMode.value;
          final isDesktop = MediaQuery.sizeOf(context).width >= 700;
          final panelBg = isDark ? const Color(0xFF0F172A) : Colors.white;
          final borderCol = isDark ? Colors.white.withValues(alpha: 0.12) : const Color(0xFFCBD5E1);
          final titleCol = isDark ? Colors.white : const Color(0xFF0F172A);
          final subCol = isDark ? Colors.white60 : const Color(0xFF64748B);

          final unreadList = _notifications.where((n) => n['is_read'] == 0 || n['is_read'] == false).toList();
          final visibleList = filterTab == 'UNREAD' ? unreadList : _notifications;

          IconData iconForType(String type) {
            if (type == 'LEAVE_REQUEST') return Icons.event_note_rounded;
            if (type == 'TASK_REVIEW_REQUEST' || type == 'TASK_REVIEW_ASSIGNED') return Icons.fact_check_rounded;
            if (type == 'TASK_ASSIGNED' || type == 'TASK_APPROVED' || type == 'PROJECT_ASSIGNED') {
              return Icons.assignment_turned_in_rounded;
            }
            return Icons.notifications_rounded;
          }

          Color colorForType(String type) {
            if (type == 'LEAVE_REQUEST') return const Color(0xFFD97706);
            if (type == 'TASK_REVIEW_REQUEST' || type == 'TASK_REVIEW_ASSIGNED') return const Color(0xFF7C3AED);
            if (type == 'TASK_ASSIGNED' || type == 'TASK_APPROVED' || type == 'PROJECT_ASSIGNED') {
              return const Color(0xFF059669);
            }
            return const Color(0xFF0284C7);
          }

          return Align(
            alignment: isDesktop ? Alignment.topRight : Alignment.center,
            child: Padding(
              padding: isDesktop
                  ? const EdgeInsets.only(top: 58, right: 20, left: 20)
                  : const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              child: Material(
                color: Colors.transparent,
                child: Container(
                  width: isDesktop ? 420 : double.infinity,
                  constraints: BoxConstraints(maxHeight: isDesktop ? 500 : 460),
                  decoration: BoxDecoration(
                    color: panelBg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: borderCol),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.12),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Header
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
                        child: Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: const Color(0xFF059669).withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(Icons.notifications_active_rounded, color: Color(0xFF059669), size: 18),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              'Notifications',
                              style: TextStyle(color: titleCol, fontSize: 15.5, fontWeight: FontWeight.w700),
                            ),
                            if (_unreadNotifCount > 0) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF059669).withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  '$_unreadNotifCount new',
                                  style: const TextStyle(color: Color(0xFF059669), fontSize: 11, fontWeight: FontWeight.w700),
                                ),
                              ),
                            ],
                            const Spacer(),
                            if (unreadList.isNotEmpty)
                              TextButton(
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  minimumSize: Size.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () async {
                                  try {
                                    final session = await SessionManager.getUserSession();
                                    final userId = session['userId'];
                                    final role = widget.role;
                                    final canApproveLeaves = _hasPermission('leaves_approve');

                                    final queryParts = <String>[];
                                    if (userId != null) queryParts.add('user_id=$userId');
                                    if (role.isNotEmpty) queryParts.add('role=${Uri.encodeComponent(role)}');
                                    queryParts.add('can_approve_leaves=$canApproveLeaves');

                                    String url = '$_apiHost/api/hr/notifications/mark-all-read';
                                    if (queryParts.isNotEmpty) {
                                      url += '?${queryParts.join('&')}';
                                    }

                                    await ApiClient.put(Uri.parse(url));
                                    await _fetchNotifications();
                                    setDialogState(() {});
                                  } catch (_) {}
                                },
                                child: const Text(
                                  'Mark all read',
                                  style: TextStyle(color: Color(0xFF059669), fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                              ),
                            IconButton(
                              icon: Icon(Icons.close_rounded, size: 18, color: subCol),
                              padding: const EdgeInsets.all(6),
                              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                              onPressed: () => Navigator.pop(ctx),
                            ),
                          ],
                        ),
                      ),

                      // Filter Pills (All / Unread)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        child: Row(
                          children: [
                            _notifFilterChip(
                              label: 'All (${_notifications.length})',
                              selected: filterTab == 'ALL',
                              onTap: () => setDialogState(() => filterTab = 'ALL'),
                              isDark: isDark,
                            ),
                            const SizedBox(width: 8),
                            _notifFilterChip(
                              label: 'Unread (${unreadList.length})',
                              selected: filterTab == 'UNREAD',
                              onTap: () => setDialogState(() => filterTab = 'UNREAD'),
                              isDark: isDark,
                            ),
                          ],
                        ),
                      ),
                      Divider(height: 1, color: borderCol),

                      // List
                      Flexible(
                        child: visibleList.isEmpty
                            ? Padding(
                                padding: const EdgeInsets.symmetric(vertical: 44, horizontal: 20),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 52,
                                      height: 52,
                                      decoration: BoxDecoration(
                                        color: isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(Icons.notifications_none_rounded, size: 26, color: subCol),
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      filterTab == 'UNREAD' ? 'All caught up!' : 'No notifications yet',
                                      style: TextStyle(color: titleCol, fontSize: 14, fontWeight: FontWeight.w600),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      filterTab == 'UNREAD'
                                          ? 'You have no unread notifications.'
                                          : 'New updates for tasks and leaves will appear here.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: subCol, fontSize: 12),
                                    ),
                                  ],
                                ),
                              )
                            : ListView.separated(
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                shrinkWrap: true,
                                itemCount: visibleList.length,
                                separatorBuilder: (_, _) => Divider(height: 1, color: borderCol),
                                itemBuilder: (ctx, i) {
                                  final n = visibleList[i];
                                  final isRead = n['is_read'] == 1 || n['is_read'] == true;
                                  final type = (n['type'] ?? 'GENERAL').toString();
                                  final dateStr = n['created_at'] != null
                                      ? n['created_at'].toString().split('T')[0]
                                      : '';
                                  final accent = colorForType(type);

                                  return InkWell(
                                    onTap: () async {
                                      try {
                                        await ApiClient.put(
                                          Uri.parse('$_apiHost/api/hr/notifications/${n['notification_id']}/read'),
                                        );
                                        _fetchNotifications();
                                        _fetchLiveStats();
                                      } catch (_) {}
                                      if (mounted) {
                                        Navigator.pop(ctx);
                                        if (type == 'LEAVE_REQUEST' || type == 'LEAVE_STATUS') {
                                          _openWorkspaceModule('HR & Employees', subMenu: 'Staff Leaves');
                                        } else if (type == 'ACCESS_REQUEST') {
                                          setState(() {
                                            _workspaceCustomScreen = null;
                                            _selectedMenu = 'Requests';
                                            _selectedSubMenu = '';
                                          });
                                        } else if (type == 'ACCESS_REQUEST_STATUS') {
                                          final isAdminUser = widget.role.trim().toLowerCase().contains('admin');
                                          setState(() {
                                            _workspaceCustomScreen = null;
                                            _selectedMenu = isAdminUser ? 'Requests' : 'My Portal';
                                            _selectedSubMenu = '';
                                          });
                                        } else if (type == 'TASK_REVIEW_REQUEST' ||
                                            type == 'TASK_REVIEW_ASSIGNED' ||
                                            type == 'TASK_REVIEW') {
                                          _openWorkspaceModule('Projects & Tasks', subMenu: 'Task Review');
                                        } else if (type == 'TASK_ASSIGNED' || type == 'TASK_APPROVED') {
                                          if (_hasPermission('tasks_view') ||
                                              _hasPermission('tasks_view_all_general') ||
                                              _hasPermission('tasks_create_assign')) {
                                            _openWorkspaceModule('General Tasks');
                                          } else {
                                            _openWorkspaceModule('Projects & Tasks');
                                          }
                                        } else if (type == 'PROJECT_ASSIGNED') {
                                          _openWorkspaceModule('Projects & Tasks');
                                        } else if (type == 'EXPENSE_CLAIM_REQUEST') {
                                          setState(() {
                                            _workspaceCustomScreen = null;
                                            _selectedMenu = 'Requests';
                                            _selectedSubMenu = '';
                                          });
                                        } else if (type == 'EXPENSE_CLAIM_STATUS') {
                                          setState(() {
                                            _workspaceCustomScreen = null;
                                            _selectedMenu = 'My Expense Claims';
                                            _selectedSubMenu = '';
                                          });
                                        }
                                      }
                                    },
                                    child: Container(
                                      color: isRead
                                          ? Colors.transparent
                                          : (isDark
                                              ? const Color(0xFF059669).withValues(alpha: 0.08)
                                              : const Color(0xFFF0FDF4)),
                                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Container(
                                            width: 36,
                                            height: 36,
                                            decoration: BoxDecoration(
                                              color: isRead
                                                  ? (isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F5F9))
                                                  : accent.withValues(alpha: 0.14),
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Icon(
                                              iconForType(type),
                                              color: isRead ? subCol : accent,
                                              size: 18,
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  crossAxisAlignment: CrossAxisAlignment.center,
                                                  children: [
                                                    Expanded(
                                                      child: Text(
                                                        '${n['title'] ?? ''}',
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: TextStyle(
                                                          color: isRead ? subCol : titleCol,
                                                          fontSize: 13,
                                                          fontWeight: isRead ? FontWeight.w500 : FontWeight.w700,
                                                        ),
                                                      ),
                                                    ),
                                                    if (dateStr.isNotEmpty) ...[
                                                      const SizedBox(width: 8),
                                                      Text(
                                                        dateStr,
                                                        style: TextStyle(color: subCol, fontSize: 10.5),
                                                      ),
                                                    ],
                                                    if (!isRead) ...[
                                                      const SizedBox(width: 6),
                                                      Container(
                                                        width: 7,
                                                        height: 7,
                                                        decoration: BoxDecoration(
                                                          color: accent,
                                                          shape: BoxShape.circle,
                                                        ),
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                                const SizedBox(height: 3),
                                                Text(
                                                  '${n['message'] ?? ''}',
                                                  maxLines: 2,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: isRead ? subCol : (isDark ? Colors.white70 : const Color(0xFF334155)),
                                                    fontSize: 12,
                                                    height: 1.35,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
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
            ),
          );
        },
      ),
    );
  }

  Widget _notifFilterChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    required bool isDark,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFF059669).withValues(alpha: 0.12)
              : (isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC)),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? const Color(0xFF059669).withValues(alpha: 0.4)
                : (isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? const Color(0xFF059669) : (isDark ? Colors.white70 : const Color(0xFF64748B)),
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  // 🔔 NOTIFICATION BELL BUTTON WITH RED BADGE WIDGET
  Widget _buildNotificationBell(bool isDark) {
    final badgeText = _unreadNotifCount > 99 ? '99+' : '$_unreadNotifCount';
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () {
              _fetchNotifications();
      _fetchLiveStats();
              _showNotificationsDialog();
            },
            borderRadius: BorderRadius.circular(10),
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: isDark ? Colors.white.withValues(alpha: 0.12) : Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isDark ? Colors.white.withValues(alpha: 0.18) : const Color(0xFFCBD5E1),
                ),
                boxShadow: isDark
                    ? null
                    : [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.04),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
              ),
              child: Icon(
                Icons.notifications_none_rounded,
                size: 20,
                color: isDark ? Colors.white : const Color(0xFF334155),
              ),
            ),
          ),
        ),
        if (_unreadNotifCount > 0)
          Positioned(
            top: -5,
            right: -5,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isDark ? const Color(0xFF0F172A) : Colors.white,
                    width: 1.5,
                  ),
                ),
                constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                child: Text(
                  badgeText,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    height: 1.1,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
      ],
    );
  }

  // 2. LOGOUT FUNCTION
  Future<void> _handleLogout() async {
    await SessionManager.clearSession();
    if (mounted) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen()),
      );
    }
  }

  // 3. MOBILE BOTTOM BAR INDEX (4 CLEAN TABS)
  int _getBottomNavIndex() {
    switch (_selectedMenu) {
      case 'Dashboard':
        return 0;
      case 'HR & Employees':
        return 1;
      case 'Accounts & Finance':
      case 'Inventory & Stock':
      case 'Manufacturing & BOM':
        return _hasAnyHrAccess ? 3 : 1;
      case 'Projects & Tasks':
      case 'General Tasks':
      case 'Personal Tasks':
      case 'Task Review':
        return 2;
      case 'My Expense Claims':
        return _hasAnyHrAccess ? 3 : 1;
      case 'My Portal':
      default:
        return 3;
    }
  }

  void _onBottomNavTapped(int index) {
    // Ignore extra taps while the outgoing screen is still blurring out.
    if (_tabBlurController.isAnimating) return;
    HapticFeedback.selectionClick();

    String target;
    switch (index) {
      case 0:
        target = 'Dashboard';
        break;
      case 1:
        if (_hasAnyHrAccess) {
          target = 'HR & Employees';
        } else if (_hasPermission('finance_view_reports') ||
            _hasPermission('finance_manage_accounts')) {
          target = 'Accounts & Finance';
        } else if (_hasPermission('inventory_view_stock')) {
          target = 'Inventory & Stock';
        } else if (_hasPermission('manufacturing_view_bom')) {
          target = 'Manufacturing & BOM';
        } else {
          target = 'HR & Employees';
        }
        break;
      case 2:
        if (_hasPermission('tasks_view')) {
          target = 'Projects & Tasks';
        } else if (_hasPermission('tasks_create_self')) {
          target = 'Personal Tasks';
        } else if (_hasPermission('tasks_review') || _hasPermission('tasks_approve')) {
          target = 'Task Review';
        } else {
          target = 'Projects & Tasks';
        }
        break;
      case 3:
      default:
        target = 'My Portal';
        break;
    }

    // Tapping the already-active tab should not replay the transition.
    if (target == _selectedMenu) return;

    // Keep the existing tab side effects: HR pulls fresh employees immediately
    // so the data is ready by the time the blur finishes.
    if (index == 0 || index == 1) _fetchLiveStats();

    // Only swap the screen after the blur-out completes (hard cut).
    _pendingMenu = target;
    _tabBlurController.forward(from: 0);
  }

  void _onTabBlurStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;

    final next = _pendingMenu;
    _pendingMenu = null;
    if (next != null) {
      _openWorkspaceModule(next);
    }
    // New screen starts fully sharp.
    _tabBlurController.value = 0;
  }
  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isDesktop = screenWidth >= 900;
    final isDashboard = _selectedMenu == 'Dashboard';
    final isMobileDevice = !kIsWeb && screenWidth < 900; // <-- Add this
    final isKeyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0; // <-- Add this

    return ValueListenableBuilder<bool>(
      valueListenable: ThemeController.isDarkMode,
      builder: (context, isDark, _) {
        final body = BotanicalBackground(
          showThemeToggle: false,
          cleanDesktop: isDesktop,
          child: ValueListenableBuilder<bool>(
            valueListenable: _hasPushedRoute,
            builder: (context, hasPushed, _) {
              final showMobileTopHeader =
                  !isDesktop && !isDashboard && !hasPushed && _selectedSubMenu == null;
              return Column(
                children: [
                  // Mobile top bar for root tabs except Dashboard and pushed inner screens.
                  if (showMobileTopHeader) _buildMobileHeader(isDark),

                  // Main body area
                  Expanded(
                    child: Row(
                      children: [
                        // Desktop / tablet: permission-driven sidebar for managers
                        // and employees. Super Admin keeps the original 270px panel.
                        if (isDesktop)
                          SizedBox(
                            width: _useDynamicSidebar
                                ? (screenWidth < 1100 ? 246.0 : 270.0)
                                : 270,
                            child: _useDynamicSidebar
                                ? PermissionSidebar(
                                    groups: _navGroups,
                                    companyName: _companyLabel,
                                    role: widget.role,
                                    userName: _effectiveUserName,
                                    hasGeneralTaskDot: _hasReviewTaskDot,
                                    hasLeaveDot: _hasLeaveDot,
                                    activeNavId: _activeNavId,
                                    activeMenu: _selectedMenu,
                                    onItemSelected: _onDynamicNavSelected,
                                    onLogout: _handleLogout,
                                  )
                                : _buildDesktopSidebar(),
                          ),

                        // Center workspace
                        Expanded(
                          child: Column(
                            children: [
                              if (isDesktop) _buildDesktopHeader(isDark),
                              Expanded(
                                child: NotificationListener<UserScrollNotification>(
                                  onNotification: (notification) {
                                    if (notification.metrics.axis != Axis.vertical) {
                                      return false;
                                    }
                                    if (notification.direction == ScrollDirection.reverse &&
                                        _isMobileNavVisible.value) {
                                      _isMobileNavVisible.value = false;
                                    } else if (notification.direction == ScrollDirection.forward &&
                                        !_isMobileNavVisible.value) {
                                      _isMobileNavVisible.value = true;
                                    }
                                    return false;
                                  },
                                  child: MediaQuery.removePadding(
                                    context: context,
                                    removeTop: showMobileTopHeader,
                                    child: Navigator(
                                      key: _contentNavigatorKey,
                                      observers: [_workspaceObserver],
                                      reportsRouteUpdateToEngine: false,
                                      onGenerateRoute: (_) => MaterialPageRoute(
                                        builder: (_) => ValueListenableBuilder<int>(
                                          valueListenable: _workspaceVersion,
                                          builder: (context, _, __) => _buildWorkspaceRoot(
                                            isDesktop: MediaQuery.sizeOf(context).width >= 900,
                                            isDashboard: _selectedMenu == 'Dashboard',
                                            isMobileDevice: !kIsWeb && MediaQuery.sizeOf(context).width < 900,
                                            isDark: ThemeController.isDarkMode.value,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        );

        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, result) async {
            if (didPop) return;

            final innerNav = _contentNavigatorKey.currentState;
            if (innerNav != null && innerNav.canPop()) {
              innerNav.pop();
              return;
            }

            if (_selectedSubMenu != null || _workspaceCustomScreen != null) {
              _openWorkspaceModule(_selectedMenu);
              return;
            }

            if (_selectedMenu != 'Dashboard') {
              _openWorkspaceModule('Dashboard');
              return;
            }

            // Agar dashboard tab par hain to exit confirm karo
            if (_selectedMenu == 'Dashboard') {
              final shouldExit = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  title: Text(
                    '	Do you want to close the app?',
                    style: TextStyle(
                      color: isDark ? Colors.white : const Color(0xFF18181B),
                      fontWeight: FontWeight.w700,
                      fontSize: 17,
                    ),
                  ),
                  content: Text(
                    'You will be logged out of the ERP system.',
                    style: TextStyle(
                      color: isDark ? Colors.white60 : Colors.black54,
                      fontSize: 14,
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('Stay', style: TextStyle(color: Colors.grey)),
                    ),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF16A34A),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('Yes, Exit'),
                    ),
                  ],
                ),
              );
              if (shouldExit == true && context.mounted) {
                SystemNavigator.pop();
              }
            } else {
              // Kisi aur tab par hain to Dashboard par wapas jao
              setState(() => _selectedMenu = 'Dashboard');
            }
          },
          child: Scaffold(
            extendBody: !isDesktop,
            backgroundColor: Colors.transparent,
            body: isDesktop ? body : _buildTabBlurWrapper(body),

            // 📱 Expandable floating nav bar (MOBILE ONLY: !kIsWeb && screenWidth < 900)
            floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
            floatingActionButton: (isMobileDevice && !isKeyboardOpen)
                ? ValueListenableBuilder<bool>(
                    valueListenable: _isMobileNavVisible,
                    builder: (context, visible, child) => IgnorePointer(
                      ignoring: !visible,
                      child: AnimatedSlide(
                        offset: visible ? Offset.zero : const Offset(0, 1.8),
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        child: AnimatedOpacity(
                          opacity: visible ? 1.0 : 0.0,
                          duration: const Duration(milliseconds: 180),
                          child: child,
                        ),
                      ),
                    ),
                    child: ExpandableNavBar(
                      key: const ValueKey('expandable_nav_bar'),
                      currentIndex: _getBottomNavIndex(),
                      onItemSelected: _onBottomNavTapped,
                    ),
                  )
                : null,

            // Keep existing bottomNavigationBar for web narrow screen,
            // hide on desktop (>= 900) and mobile device (!kIsWeb && < 900)
            bottomNavigationBar: (isDesktop || isMobileDevice)
                ? null
                : _buildMobileBottomNav(isDark),
          ),
        );
      },
    );
  }

  /// Blurs the outgoing mobile body (everything above the bottom nav) with an
  /// ease-in Gaussian blur, then lets the tab swap happen as a hard cut.
  Widget _buildTabBlurWrapper(Widget body) {
    return AnimatedBuilder(
      animation: _tabBlurController,
      child: body,
      builder: (context, child) {
        final sigma = _tabBlurController.value * _tabBlurSigma;
        return IgnorePointer(
          ignoring: _tabBlurController.isAnimating,
          child: sigma <= 0.01
              ? child!
              : ImageFiltered(
                  imageFilter: ImageFilter.blur(
                    sigmaX: sigma,
                    sigmaY: sigma,
                    tileMode: TileMode.decal,
                  ),
                  child: child,
                ),
        );
      },
    );
  }

  // ================= 📱 FLOATING GLASS BOTTOM NAV =================
  Widget _buildMobileBottomNav(bool isDark) {
    final tab1Label = _hasAnyHrAccess
        ? 'HR & Team'
        : (_hasPermission('finance_view_reports') ||
                _hasPermission('finance_manage_accounts')
            ? 'Finance'
            : (_hasPermission('inventory_view_stock')
                ? 'Inventory'
                : (_hasPermission('manufacturing_view_bom')
                    ? 'Production'
                    : 'HR & Team')));
    final tab2Label = _hasPermission('tasks_view')
        ? 'Projects'
        : (_hasPermission('tasks_create_self') ? 'My Tasks' : 'Projects');
    final labels = ['Home', tab1Label, tab2Label, 'Profile'];
    final tab1Icon = _hasAnyHrAccess
        ? Icons.groups_outlined
        : (_hasPermission('finance_view_reports') ||
                _hasPermission('finance_manage_accounts')
            ? Icons.account_balance_wallet_outlined
            : (_hasPermission('inventory_view_stock')
                ? Icons.inventory_2_outlined
                : (_hasPermission('manufacturing_view_bom')
                    ? Icons.factory_outlined
                    : Icons.groups_outlined)));
    final tab1ActiveIcon = _hasAnyHrAccess
        ? Icons.groups_rounded
        : (_hasPermission('finance_view_reports') ||
                _hasPermission('finance_manage_accounts')
            ? Icons.account_balance_wallet_rounded
            : (_hasPermission('inventory_view_stock')
                ? Icons.inventory_2_rounded
                : (_hasPermission('manufacturing_view_bom')
                    ? Icons.factory_rounded
                    : Icons.groups_rounded)));
    final icons = [
      Icons.home_outlined,
      tab1Icon,
      Icons.assignment_outlined,
      Icons.person_outline_rounded,
    ];
    final activeIcons = [
      Icons.home_rounded,
      tab1ActiveIcon,
      Icons.assignment_rounded,
      Icons.person_rounded,
    ];

    final currentIndex = _getBottomNavIndex();

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: Container(
        height: 66,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF111C2E) : Colors.white,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: MobilePalette.border(isDark),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.34 : 0.07),
              blurRadius: 22,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              children: List.generate(labels.length, (index) {
                final selected = currentIndex == index;
                final activeColor = isDark
                    ? MobilePalette.mint
                    : MobilePalette.emeraldDeep;
                final idleColor = MobilePalette.faint(isDark);

                return Expanded(
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => _onBottomNavTapped(index),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        decoration: BoxDecoration(
                          color: selected
                              ? MobilePalette.emerald.withValues(
                                  alpha: isDark ? 0.16 : 0.10,
                                )
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Icon(
                                  selected ? activeIcons[index] : icons[index],
                                  size: 20,
                                  color: selected ? activeColor : idleColor,
                                ),
                                if (index == 2 && _hasReviewTaskDot)
                                  Positioned(
                                    top: -2,
                                    right: -4,
                                    child: Container(
                                      width: 8,
                                      height: 8,
                                      decoration: const BoxDecoration(
                                        color: Color(0xFFEF4444),
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              labels[index],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: selected ? activeColor : idleColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
        ),
      ),
    );
  }

  // ================= 1. MOBILE TOP HEADER =================
  String _mobileTabTitle() {
    switch (_selectedMenu) {
      case 'HR & Employees':
        return 'HR & Team';
      case 'Projects & Tasks':
        return 'Projects & Tasks';
      case 'My Expense Claims':
        return 'My Expense Claims';
      case 'My Portal':
        return 'Profile & Settings';
      default:
        return _selectedMenu;
    }
  }

  IconData _mobileTabIcon() {
    switch (_selectedMenu) {
      case 'HR & Employees':
        return Icons.groups_rounded;
      case 'Projects & Tasks':
      case 'General Tasks':
      case 'Personal Tasks':
        return Icons.assignment_rounded;
      case 'My Expense Claims':
        return Icons.receipt_outlined;
      case 'My Portal':
        return Icons.person_rounded;
      case 'Inventory & Stock':
        return Icons.inventory_2_rounded;
      case 'Manufacturing & BOM':
        return Icons.precision_manufacturing_rounded;
      case 'Accounts & Finance':
        return Icons.account_balance_wallet_rounded;
      default:
        return Icons.dashboard_rounded;
    }
  }

  Widget _buildMobileHeader(bool isDark) {
    final textTitle = MobilePalette.title(isDark);

    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF0B1220).withValues(alpha: 0.88)
            : Colors.white.withValues(alpha: 0.88),
        border: Border(
          bottom: BorderSide(
            color: MobilePalette.border(isDark),
          ),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 10),
          child: Row(
            children: [
              MobileGradientIcon(
                icon: _mobileTabIcon(),
                color: isDark ? Colors.white : const Color(0xFF18181B),
                isDark: isDark,
                size: 36,
                iconSize: 17,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _mobileTabTitle(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textTitle,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      _companyLabel.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: MobilePalette.faint(isDark),
                        fontSize: 9.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.7,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              _buildNotificationBell(isDark),
              const SizedBox(width: 6),
              _buildMobileDashboardMenu(isDark),
            ],
          ),
        ),
      ),
    );
  }

  // ================= 2. DESKTOP OBSIDIAN SIDEBAR =================
  Widget _buildDesktopSidebar() {
    return Container(
          decoration: const BoxDecoration(
            color: EnterpriseColors.sidebar,
            border: Border(
              right: BorderSide(
                color: EnterpriseColors.sidebarDeep,
                width: 1,
              ),
            ),
          ),
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Brand Info
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(EnterpriseRadius.md),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x26000000),
                          blurRadius: 8,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Image.asset(
                      'assets/images/app_logo.png',
                      fit: BoxFit.contain,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _companyLabel.toUpperCase(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const Text(
                          'Plant Command Center',
                          style: TextStyle(color: Color(0xFF34D399), fontSize: 10.5, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 28),

              // Menu Items
              Expanded(
                child: ListView(
                  children: [
                    _buildNavItem(Icons.dashboard_outlined, 'Dashboard'),
                    _buildNavItem(Icons.inbox_outlined, 'Requests'),
                    if (_hasAnyHrAccess)
                      _buildExpandableNavGroup(
                        icon: Icons.people_alt_outlined,
                        title: 'HR & Employees',
                        showDot: _hasLeaveDot,
                        children: [
                          if (_hasPermission('hr_view_directory'))
                            _buildSubNavItem(
                              Icons.badge_outlined,
                              'Employee Directory',
                              isSelected: _selectedMenu == 'HR & Employees' && _selectedSubMenu == 'Employee Directory',
                              onTap: () => _openWorkspaceModule('HR & Employees', subMenu: 'Employee Directory'),
                            ),
                          if (_hasPermission('hr_manage_departments'))
                            _buildSubNavItem(
                              Icons.domain_rounded,
                              'Departments',
                              isSelected: _selectedMenu == 'HR & Employees' && _selectedSubMenu == 'Departments',
                              onTap: () => _openWorkspaceModule('HR & Employees', subMenu: 'Departments'),
                            ),
                          if (_hasPermission('attendance_view_logs') || _hasPermission('attendance_import_excel'))
                            _buildSubNavItem(
                              Icons.fingerprint_rounded,
                              'Biometric Import',
                              isSelected: _selectedMenu == 'HR & Employees' && _selectedSubMenu == 'Biometric Import',
                              onTap: () => _openWorkspaceModule('HR & Employees', subMenu: 'Biometric Import'),
                            ),
                          if (_hasPermission('leaves_apply') || _hasPermission('leaves_approve'))
                            _buildSubNavItem(
                              Icons.event_busy_rounded,
                              'Staff Leaves',
                              showDot: _hasLeaveDot,
                              isSelected: _selectedMenu == 'HR & Employees' && _selectedSubMenu == 'Staff Leaves',
                              onTap: () => _openWorkspaceModule('HR & Employees', subMenu: 'Staff Leaves'),
                            ),
                          if (_hasPermission('salary_manage_increment'))
                            _buildSubNavItem(
                              Icons.trending_up_rounded,
                              'Salary Increment',
                              isSelected: _selectedMenu == 'HR & Employees' && _selectedSubMenu == 'Salary Increment',
                              onTap: () => _openWorkspaceModule('HR & Employees', subMenu: 'Salary Increment'),
                            ),
                          if (_hasPermission('attendance_settings_manage') || _hasPermission('attendance_override'))
                            _buildSubNavItem(
                              Icons.tune_rounded,
                              'Attendance Setting',
                              isSelected: _selectedMenu == 'HR & Employees' && _selectedSubMenu == 'Attendance Setting',
                              onTap: () => _openWorkspaceModule('HR & Employees', subMenu: 'Attendance Setting'),
                            ),
                          if (_hasPermission('salary_templates_manage'))
                            _buildSubNavItem(
                              Icons.layers_outlined,
                              'Salary Templates',
                              isSelected: _selectedMenu == 'HR & Employees' && _selectedSubMenu == 'Salary Templates',
                              onTap: () => _openWorkspaceModule('HR & Employees', subMenu: 'Salary Templates'),
                            ),
                          if (_hasPermission('salary_components_manage'))
                            _buildSubNavItem(
                              Icons.tune_outlined,
                              'Salary Components',
                              isSelected: _selectedMenu == 'HR & Employees' && _selectedSubMenu == 'Salary Components',
                              onTap: () => _openWorkspaceModule('HR & Employees', subMenu: 'Salary Components'),
                            ),
                          /* HR Category disabled
                          if (_hasPermission('hr_manage_staff') || _hasPermission('hr_manage_departments'))
                            _buildSubNavItem(
                              Icons.badge_outlined,
                              'HR Category Master',
                              isSelected: _selectedMenu == 'HR & Employees' && _selectedSubMenu == 'HR Category Master',
                              onTap: () => _openWorkspaceModule('HR & Employees', subMenu: 'HR Category Master'),
                            ),
                          */
                        ],
                      ),
                    if (_hasPermission('tasks_view') ||
                        _hasPermission('tasks_view_all_general') ||
                        _hasPermission('tasks_create_assign') ||
                        _hasPermission('tasks_review') ||
                        _hasPermission('tasks_approve') ||
                        _hasPermission('tasks_create_self') ||
                        _hasPermission('employee_report'))

                      _buildExpandableNavGroup(
                        icon: Icons.assignment_outlined,
                        title: 'Projects & Tasks',
                        showDot: _hasReviewTaskDot,
                        children: [
                          if (_hasPermission('tasks_view'))
                            _buildSubNavItem(
                              Icons.view_kanban_outlined,
                              'Projects & Tasks',
                              isSelected: _selectedMenu == 'Projects & Tasks' &&
                                  _selectedSubMenu != 'Task Review' &&
                                  _selectedSubMenu != 'Employee Report',
                              onTap: () => _openWorkspaceModule('Projects & Tasks'),
                            ),
                          if (widget.role != 'Super Admin' &&
                              (_hasPermission('tasks_view') ||
                                  _hasPermission('tasks_view_all_general') ||
                                  _hasPermission('tasks_create_assign')))
                            _buildSubNavItem(
                              Icons.list_alt_rounded,
                              'General Tasks',
                              isSelected: _selectedMenu == 'General Tasks',
                              onTap: () => _openWorkspaceModule('General Tasks'),
                            ),
                          if (widget.role != 'Super Admin' &&
                              _hasPermission('tasks_create_self'))
                            _buildSubNavItem(
                              Icons.checklist_rounded,
                              'Personal Tasks',
                              isSelected: _selectedMenu == 'Personal Tasks',
                              onTap: () => _openWorkspaceModule('Personal Tasks'),
                            ),
                          if (_hasPermission('tasks_review') ||
                              _hasPermission('tasks_approve'))
                            _buildSubNavItem(
                              Icons.fact_check_outlined,
                              'Task Review',
                              isSelected: (_selectedMenu == 'Projects & Tasks' &&
                                      _selectedSubMenu == 'Task Review') ||
                                  _selectedMenu == 'Task Review',
                              showDot: _hasReviewTaskDot,
                              onTap: () => _openWorkspaceModule(
                                'Projects & Tasks',
                                subMenu: 'Task Review',
                              ),
                            ),
                          if (_hasPermission('employee_report'))
                            _buildSubNavItem(
                              Icons.assessment_outlined,
                              'Employee Report',
                              isSelected: (_selectedMenu == 'Projects & Tasks' &&
                                      _selectedSubMenu == 'Employee Report') ||
                                  _selectedMenu == 'Employee Report',
                              onTap: () => _openWorkspaceModule(
                                'Projects & Tasks',
                                subMenu: 'Employee Report',
                              ),
                            ),
                        ],
                      ),
                    if (_hasPermission('inventory_view_stock'))
                      _buildNavItem(Icons.inventory_2_outlined, 'Inventory & Stock'),
                    if (_hasPermission('manufacturing_view_bom'))
                      _buildNavItem(Icons.factory_outlined, 'Manufacturing & BOM'),
                    if (_hasPermission('finance_view_reports') ||
                        _hasPermission('chart_of_accounts_view') ||
                        _hasPermission('finance_manage_accounts') ||
                        _hasPermission('finance_create_voucher') ||
                        _hasPermission('salary_calc_view') ||
                        _hasPermission('payroll_approval_view') ||
                        _hasPermission('salary_payment_view') ||
                        _hasPermission('salary_rules_view') ||
                        _hasPermission('expense_claim_view_all'))
                      _buildExpandableNavGroup(
                        icon: Icons.account_balance_wallet_outlined,
                        title: 'Accounts & Finance',
                        children: [
                          if (_hasPermission('finance_view_reports') ||
                              _hasPermission('finance_manage_accounts') ||
                              _hasPermission('finance_create_voucher'))
                            _buildSubNavItem(
                              Icons.account_balance_outlined,
                              'Bank & Expenses',
                              isSelected: _selectedMenu == 'Accounts & Finance' && _selectedSubMenu == 'Bank & Expenses',
                              onTap: () => _openWorkspaceModule('Accounts & Finance', subMenu: 'Bank & Expenses'),
                            ),
                          if (_hasPermission('chart_of_accounts_view') ||
                              _hasPermission('finance_manage_accounts'))
                            _buildSubNavItem(
                              Icons.account_tree_outlined,
                              'Chart of Accounts',
                              isSelected: _selectedMenu == 'Accounts & Finance' &&
                                  _selectedSubMenu == 'Chart of Accounts',
                              onTap: () => _openWorkspaceModule(
                                'Accounts & Finance',
                                subMenu: 'Chart of Accounts',
                              ),
                            ),
                          if (_hasPermission('salary_calc_view'))
                            _buildSubNavItem(
                              Icons.calculate_outlined,
                              'Salary Calculation',
                              isSelected: _selectedMenu == 'Accounts & Finance' && _selectedSubMenu == 'Salary Calculation',
                              onTap: () => _openWorkspaceModule('Accounts & Finance', subMenu: 'Salary Calculation'),
                            ),
                          if (_hasPermission('payroll_approval_view'))
                            _buildSubNavItem(
                              Icons.verified_outlined,
                              'Payroll Approval',
                              isSelected: _selectedMenu == 'Accounts & Finance' && _selectedSubMenu == 'Payroll Approval',
                              onTap: () => _openWorkspaceModule('Accounts & Finance', subMenu: 'Payroll Approval'),
                            ),
                          if (_hasPermission('salary_payment_view'))
                            _buildSubNavItem(
                              Icons.payments_outlined,
                              'Salary Payments',
                              isSelected: _selectedMenu == 'Accounts & Finance' && _selectedSubMenu == 'Salary Payments',
                              onTap: () => _openWorkspaceModule('Accounts & Finance', subMenu: 'Salary Payments'),
                            ),
                          if (_hasPermission('salary_rules_view'))
                            _buildSubNavItem(
                              Icons.gavel_outlined,
                              'Salary Rules & Rates',
                              isSelected: _selectedMenu == 'Accounts & Finance' && _selectedSubMenu == 'Salary Rules & Rates',
                              onTap: () => _openWorkspaceModule('Accounts & Finance', subMenu: 'Salary Rules & Rates'),
                            ),
                          if (_hasPermission('expense_claim_view_all'))
                            _buildSubNavItem(
                              Icons.receipt_long_outlined,
                              'Expense Claims History',
                              isSelected: _selectedMenu == 'Accounts & Finance' && _selectedSubMenu == 'Expense Claims History',
                              onTap: () => _openWorkspaceModule('Accounts & Finance', subMenu: 'Expense Claims History'),
                            ),
                        ],
                      ),
                    if (_hasPermission('expense_claim_create'))
                      _buildNavItem(Icons.receipt_outlined, 'My Expense Claims'),
                    _buildNavItem(Icons.person_outline_rounded, 'My Portal'),
                  ],
                ),
              ),

              // Bottom Profile Card
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF1A3125),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFF2B4C3B)),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 17,
                      backgroundColor: const Color(0xFF059669),
                      child: Text(
                        _effectiveUserName.isNotEmpty ? _effectiveUserName[0].toUpperCase() : 'A',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _effectiveUserName,
                            style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.bold),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                          const SizedBox(height: 3),
                          _buildRoleBadge(widget.role, true, isSmall: true),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      icon: const Icon(Icons.logout_rounded, color: Colors.redAccent, size: 18),
                      tooltip: 'Logout',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      onPressed: _handleLogout,
                    ),
                  ],
                ),
              ),
            ],
          ),
    );
  }

  Widget _buildExpandableNavGroup({
    required IconData icon,
    required String title,
    required List<Widget> children,
    bool showDot = false,
  }) {
    final isExpanded = _expandedNavGroups.contains(title);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4.0),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              setState(() {
                if (isExpanded) {
                  _expandedNavGroups.remove(title);
                } else {
                  _expandedNavGroups.add(title);
                }
              });
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(EnterpriseRadius.md),
                border: Border.all(color: Colors.transparent),
              ),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 19,
                    color: EnterpriseColors.sidebarMuted,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: EnterpriseColors.sidebarMuted,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (showDot)
                    Container(
                      width: 8,
                      height: 8,
                      margin: const EdgeInsets.only(right: 6),
                      decoration: const BoxDecoration(
                        color: Color(0xFFEF4444),
                        shape: BoxShape.circle,
                      ),
                    ),
                  if (children.isNotEmpty)
                    Icon(
                      isExpanded
                          ? Icons.keyboard_arrow_down_rounded
                          : Icons.keyboard_arrow_right_rounded,
                      size: 18,
                      color: EnterpriseColors.sidebarMuted,
                    ),
                ],
              ),
            ),
          ),
        ),
        if (isExpanded && children.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 16, bottom: 6),
            child: Container(
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(
                    color: Colors.white.withValues(alpha: 0.12),
                    width: 1.2,
                  ),
                ),
              ),
              padding: const EdgeInsets.only(left: 10),
              child: Column(children: children),
            ),
          ),
      ],
    );
  }

  Widget _buildSubNavItem(
    IconData icon,
    String title, {
    required VoidCallback onTap,
    bool isSelected = false,
    bool showDot = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2.0),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: isSelected
                ? Colors.white.withValues(alpha: 0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 15,
                color: isSelected
                    ? const Color(0xFF34D399)
                    : EnterpriseColors.sidebarMuted,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                    color: isSelected
                        ? Colors.white
                        : EnterpriseColors.sidebarMuted,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (showDot)
                Container(
                  width: 7,
                  height: 7,
                  margin: const EdgeInsets.only(left: 6),
                  decoration: const BoxDecoration(
                    color: Color(0xFFEF4444),
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem(IconData icon, String title) {
    final isSelected = _selectedMenu == title;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6.0),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _openWorkspaceModule(title),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: isSelected
                ? EnterpriseColors.emerald
                : Colors.transparent,
            borderRadius: BorderRadius.circular(EnterpriseRadius.md),
            border: Border.all(
              color: isSelected
                  ? EnterpriseColors.emeraldDeep
                  : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 19,
                color: isSelected
                    ? Colors.white
                    : EnterpriseColors.sidebarMuted,
              ),
              const SizedBox(width: 12),
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected
                      ? Colors.white
                      : EnterpriseColors.sidebarMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ================= 3. DESKTOP HEADER =================
  Widget _buildDesktopHeader(bool isDark) {
    return Container(
      height: 68,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(
        color: isDark ? EnterpriseColors.sidebarDeep : EnterpriseColors.surface,
        border: Border(
          bottom: BorderSide(
            color: isDark
                ? EnterpriseColors.sidebarHover
                : EnterpriseColors.border,
          ),
        ),
      ),
      child: Row(
        children: [
          Text(
            _selectedMenu,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : EnterpriseColors.textPrimary,
            ),
          ),
          const Spacer(),
          // 🔔 Live Notification Bell (with unread badge)
          _buildNotificationBell(isDark),
        ],
      ),
    );
  }

  // ================= 4. DYNAMIC VIEW SWITCHER =================
  Widget _buildWorkspaceRoot({
    required bool isDesktop,
    required bool isDashboard,
    required bool isMobileDevice,
    required bool isDark,
  }) {
    if (_workspaceCustomScreen != null) {
      return _workspaceCustomScreen!;
    }
    if (_selectedMenu == 'Accounts & Finance' ||
        _selectedMenu == 'Requests' ||
        _selectedMenu == 'Task Review' ||
        _selectedMenu == 'Employee Report' ||
        _selectedMenu == 'My Expense Claims' ||
        (_selectedMenu == 'Projects & Tasks' &&
            (_selectedSubMenu == 'Task Review' ||
                _selectedSubMenu == 'Employee Report')) ||
        (_selectedMenu == 'HR & Employees' && _selectedSubMenu != null)) {
      return _buildSelectedTabContent(isDesktop);
    }
    return Container(
      color: (!isDark &&
              (_selectedMenu == 'Dashboard' ||
                  _selectedMenu == 'Projects & Tasks' ||
                  _selectedMenu == 'General Tasks' ||
                  _selectedMenu == 'Personal Tasks'))
          ? Colors.white
          : null,
      child: RefreshIndicator(
        color: isMobileDevice
            ? (isDark ? Colors.white : const Color(0xFF18181B))
            : MobilePalette.emerald,
        backgroundColor: isDark ? const Color(0xFF111C2E) : Colors.white,
        displacement: 26,
        onRefresh: () async {
          await Future.wait([
            _fetchLiveStats(),
            _fetchNotifications(),
          ]);
        },
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          padding: EdgeInsets.fromLTRB(
            isDesktop ? 22.0 : (isDashboard ? 0.0 : 16.0),
            isDesktop ? 22.0 : (isDashboard ? 0.0 : 8.0),
            isDesktop ? 22.0 : (isDashboard ? 0.0 : 16.0),
            isDesktop ? 22.0 : (isMobileDevice ? 96.0 : 126.0),
          ),
          child: _buildSelectedTabContent(isDesktop),
        ),
      ),
    );
  }

  Widget _buildSelectedTabContent(bool isDesktop) {
    if (_workspaceCustomScreen != null) {
      return _workspaceCustomScreen!;
    }
    switch (_selectedMenu) {
      case 'Dashboard':
        return isDesktop ? _buildDashboardOverview() : _buildMobileDashboardView();
      case 'HR & Employees':
        if (!_hasAnyHrAccess) {
          return _buildAccessDeniedView('HR & Employees');
        }
        switch (_selectedSubMenu) {
          case 'Employee Directory':
            return const EmployeeManagementScreen();
          case 'Departments':
            return const DepartmentsScreen();
          case 'Biometric Import':
            return const AttendanceScreen();
          case 'Staff Leaves':
            return const LeaveManagementScreen();
          case 'Salary Increment':
            return const SalaryIncrementScreen();
          case 'Attendance Setting':
            return const AttendanceSettingsScreen();
          case 'Salary Templates':
            return const SalaryTemplatesScreen();
          case 'Salary Components':
            return const SalaryComponentsScreen();
          default:
            if (!isDesktop) {
              return _buildMobileHrHub();
            }
            // Desktop hub page commented out — parent group only expands/collapses sub-items
            // return _buildHRHub();
            return const EmployeeManagementScreen();
        }
      case 'Projects & Tasks':
        if (_selectedSubMenu == 'Task Review') {
          if (!_hasPermission('tasks_review') && !_hasPermission('tasks_approve')) {
            return _buildAccessDeniedView('Task Review');
          }
          return TaskReviewScreen(onReviewChanged: _fetchNotifications);
        }
        if (_selectedSubMenu == 'Employee Report') {
          if (!_hasPermission('employee_report')) {
            return _buildAccessDeniedView('Employee Report');
          }
          return const EmployeeReportScreen();
        }
        if (!isDesktop) {
          final hasAnyProjectsAccess = _hasPermission('tasks_view') ||
              _hasPermission('tasks_create_assign') ||
              _hasPermission('tasks_create_self') ||
              _hasPermission('tasks_review') ||
              _hasPermission('tasks_approve') ||
              _hasPermission('employee_report');

          if (!hasAnyProjectsAccess) {
            return _buildAccessDeniedView('Projects & Tasks');
          }
          return _buildMobileProjectsHub();
        }
        if (!_hasPermission('tasks_view')) {
          return _buildAccessDeniedView('Projects & Tasks');
        }
        return const ProjectTasksScreen(
          key: ValueKey('project_tasks_projects_view'),
          initialTopView: 0,
        );
      case 'Task Review':
        if (!_hasPermission('tasks_review') && !_hasPermission('tasks_approve')) {
          return _buildAccessDeniedView('Task Review');
        }
        return TaskReviewScreen(onReviewChanged: _fetchNotifications);
      case 'Employee Report':
        if (!_hasPermission('employee_report')) {
          return _buildAccessDeniedView('Employee Report');
        }
        return const EmployeeReportScreen();
      case 'General Tasks':
        if (!_hasPermission('tasks_view') &&
            !_hasPermission('tasks_view_all_general') &&
            !_hasPermission('tasks_create_assign')) {
          return _buildAccessDeniedView('General Tasks');
        }
        // Same existing board, opened directly on its General Tasks tab.
        return const ProjectTasksScreen(
          key: ValueKey('project_tasks_general_view'),
          initialTopView: 1,
        );
      case 'Personal Tasks':
        if (!_hasPermission('tasks_create_self')) {
          return _buildAccessDeniedView('Personal Tasks');
        }
        return const ProjectTasksScreen(
          key: ValueKey('project_tasks_personal_view'),
          initialTopView: 2,
        );
      case 'Inventory & Stock':
        if (!_hasPermission('inventory_view_stock')) {
          return _buildAccessDeniedView('Inventory & Stock');
        }
        return _buildPlaceholderView('Raw Materials & Stock Levels', Icons.inventory_2_outlined);
      case 'Manufacturing & BOM':
        if (!_hasPermission('manufacturing_view_bom')) {
          return _buildAccessDeniedView('Manufacturing & BOM');
        }
        return _buildPlaceholderView('Production Floor & Bill of Materials', Icons.factory_outlined);
      case 'Accounts & Finance':
        if (!_hasPermission('finance_view_reports') &&
            !_hasPermission('chart_of_accounts_view') &&
            !_hasPermission('finance_manage_accounts') &&
            !_hasPermission('finance_create_voucher') &&
            !_hasPermission('salary_calc_view') &&
            !_hasPermission('payroll_approval_view') &&
            !_hasPermission('salary_payment_view') &&
            !_hasPermission('salary_rules_view') &&
            !_hasPermission('expense_claim_view_all')) {
          return _buildAccessDeniedView('Accounts & Finance');
        }
        switch (_selectedSubMenu) {
          case 'Bank & Expenses':
            return Scaffold(
              backgroundColor: EnterpriseColors.canvas,
              body: SafeArea(
                child: QuickBankExpenseTab(
                  canAddExpense: _hasPermission('finance_create_voucher'),
                  onExpenseAdded: () {},
                ),
              ),
            );
          case 'Chart of Accounts':
            return const ChartOfAccountsScreen();
          case 'Salary Calculation':
            if (!_hasPermission('salary_calc_view')) {
              return _buildAccessDeniedView('Salary Calculation');
            }
            return const PayrollProcessingScreen();
          case 'Payroll Approval':
            if (!_hasPermission('payroll_approval_view')) {
              return _buildAccessDeniedView('Payroll Approval');
            }
            return const PayrollApprovalScreen();
          case 'Salary Payments':
            if (!_hasPermission('salary_payment_view')) {
              return _buildAccessDeniedView('Salary Payments');
            }
            return const SalaryPaymentsScreen();
          case 'Salary Templates':
            return const SalaryTemplatesScreen();
          case 'Salary Components':
            return const SalaryComponentsScreen();
          case 'Salary Rules & Rates':
            return const SalaryRulesScreen();
          case 'Expense Claims History':
            return const ExpenseClaimsHistoryScreen();
          default:
            if (!isDesktop) {
              return const FinanceHubScreen();
            }
            if (_hasPermission('salary_calc_view')) {
              return const PayrollProcessingScreen();
            }
            if (_hasPermission('payroll_approval_view')) {
              return const PayrollApprovalScreen();
            }
            if (_hasPermission('salary_payment_view')) {
              return const SalaryPaymentsScreen();
            }
            return const SalaryRulesScreen();
        }
      case 'Requests':
        return RequestsScreen(
          onRequestUpdated: () {
            _fetchLiveStats();
            _fetchNotifications();
          },
        );
      case 'My Expense Claims':
        return const MyExpenseClaimsScreen();
      case 'My Portal':
        return _buildMyPortalView();
      default:
        return isDesktop ? _buildDashboardOverview() : _buildMobileDashboardView();
    }
  }

  Widget _buildAccessDeniedView(String moduleName) {
    final isDark = ThemeController.isDarkMode.value;
    return Center(
      child: Container(
        margin: const EdgeInsets.all(24),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF0F172A) : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.redAccent.withValues(alpha: 0.3)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.redAccent.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.lock_person_rounded, size: 48, color: Colors.redAccent),
            ),
            const SizedBox(height: 16),
            Text(
              'Access Restricted',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'You do not have permission to access $moduleName.\nPlease contact your administrator if you need access.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.white60 : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ================= 📱 ULTRA-SLEEK MOBILE DASHBOARD =================

  String _mobileDateLabel(DateTime date) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${days[date.weekday - 1]}, ${date.day} ${months[date.month - 1]}';
  }

  Widget _buildMobileDashboardView() {
    final isDark = ThemeController.isDarkMode.value;
    final now = DateTime.now();
    final greeting = now.hour < 12
        ? 'Good morning'
        : (now.hour < 17 ? 'Good afternoon' : 'Good evening');
    final rawName = widget.adminEmail.isNotEmpty
        ? widget.adminEmail.split('@')[0]
        : 'Admin';
    final adminName = rawName.isNotEmpty
        ? (rawName[0].toUpperCase() + rawName.substring(1))
        : 'Admin';
    final adminInitial = adminName.isNotEmpty ? adminName[0].toUpperCase() : 'A';
    final textTitle = MobilePalette.title(isDark);
    final textSub = MobilePalette.body(isDark);

    final totalTasks = _totalTasksCount;
    final doneTasks = (totalTasks - _pendingTasksCount).clamp(0, totalTasks);
    final taskProgress = totalTasks > 0 ? doneTasks / totalTasks : 0.0;
    final projectProgress =
        _totalProjects > 0 ? _completedProjects / _totalProjects : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. GREETING HEADER
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 12, 0),
            child: Row(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: MobilePalette.emerald,
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: Text(
                          adminInitial,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: MobilePalette.emerald,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isDark
                                ? const Color(0xFF0B1220)
                                : Colors.white,
                            width: 2.2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            greeting.toUpperCase(),
                            style: TextStyle(
                              color: isDark
                                  ? MobilePalette.mint
                                  : MobilePalette.emeraldDeep,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.9,
                            ),
                          ),
                          const Text(
                            '  👋',
                            style: TextStyle(fontSize: 11),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _effectiveUserName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: textTitle,
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.5,
                          height: 1.1,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          _buildRoleBadge(widget.role, isDark, isSmall: true),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              _mobileDateLabel(now),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: textSub,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                _buildNotificationBell(isDark),
                const SizedBox(width: 8),
                _buildMobileDashboardMenu(isDark),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),

        // 2. AUTO-SCROLLING HERO CAROUSEL (plant highlights)
        MobileReveal(
          child: MobileHeroCarousel(
            isDark: isDark,
            slides: _buildMobileHeroSlides(isDark),
          ),
        ),
        const SizedBox(height: 20),

        // 3. COMPACT LIVE COMMAND CENTER
        MobileReveal(
          delayMs: 80,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: MobileGlassCard(
              isDark: isDark,
              gradient: MobilePalette.heroGradient(isDark),
              radius: 20,
              padding: const EdgeInsets.fromLTRB(16, 13, 16, 14),
              border: Border.all(
                color: MobilePalette.border(isDark),
              ),
              boxShadow: MobilePalette.softShadow(isDark),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      MobileLivePill(label: 'LIVE', isDark: isDark),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Command Center',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: textTitle,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _buildMobileProgressRing(
                        value: taskProgress,
                        isDark: isDark,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    height: 1,
                    color: MobilePalette.hairline(isDark),
                  ),
                  const SizedBox(height: 11),
                  Row(
                    children: [
                      Expanded(
                        child: _buildMobileHeroStat(
                          icon: Icons.people_alt_rounded,
                          value: _isLoadingStats ? '—' : '$_totalEmployees',
                          label: 'Team',
                          color: MobilePalette.blue,
                          isDark: isDark,
                        ),
                      ),
                      _buildMobileHeroDivider(isDark),
                      Expanded(
                        child: _buildMobileHeroStat(
                          icon: Icons.task_alt_rounded,
                          value:
                              _isLoadingStats ? '—' : '$_pendingTasksCount',
                          label: 'Pending',
                          color: MobilePalette.sky,
                          isDark: isDark,
                        ),
                      ),
                      _buildMobileHeroDivider(isDark),
                      Expanded(
                        child: _buildMobileHeroStat(
                          icon: Icons.assignment_turned_in_rounded,
                          value: _isLoadingStats ? '—' : '$_totalProjects',
                          label: 'Projects',
                          color: MobilePalette.violet,
                          isDark: isDark,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 11),
                  Row(
                    children: [
                      Icon(
                        Icons.bolt_rounded,
                        size: 12,
                        color: isDark
                            ? MobilePalette.mint
                            : MobilePalette.emeraldDeep,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Task completion',
                        style: TextStyle(
                          color: textSub,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${(taskProgress * 100).round()}%',
                        style: TextStyle(
                          color: isDark
                              ? MobilePalette.mint
                              : MobilePalette.emeraldDeep,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: taskProgress,
                      minHeight: 5,
                      backgroundColor: isDark
                          ? Colors.white.withValues(alpha: 0.09)
                          : const Color(0xFFE2E8F0),
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        MobilePalette.emerald,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 22),

        // 4. QUICK LAUNCH GRID
        MobileSectionHeader(
          title: 'Quick Launch',
          subtitle: 'Your daily shortcuts, one tap away',
          isDark: isDark,
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _buildMobileQuickLaunch(isDark),
        ),
        const SizedBox(height: 22),

        // 5. MODULE IMAGE RAIL (horizontal image scrolling)
        // _buildMobileModuleRail(isDark),

        // 6. LIVE OVERVIEW
        MobileSectionHeader(
          title: 'Live Overview',
          subtitle: 'Synced with your plant right now',
          isDark: isDark,
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _buildMobileOverviewCard(
                  isDark: isDark,
                  title: 'Pending Tasks',
                  value: _isLoadingStats ? '—' : '$_pendingTasksCount',
                  countValue: _isLoadingStats ? null : _pendingTasksCount,
                  subtitle: totalTasks > 0
                      ? '$doneTasks of $totalTasks completed'
                      : 'No tasks created yet',
                  icon: Icons.pending_actions_rounded,
                  color: MobilePalette.sky,
                  progress: taskProgress,
                  onTap: () =>
                      setState(() => _selectedMenu = 'Projects & Tasks'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildMobileOverviewCard(
                  isDark: isDark,
                  title: 'Projects',
                  value: _isLoadingStats ? '—' : '$_totalProjects',
                  countValue: _isLoadingStats ? null : _totalProjects,
                  subtitle: _totalProjects > 0
                      ? '$_completedProjects delivered • $_pendingProjects active'
                      : 'No projects created yet',
                  icon: Icons.rocket_launch_rounded,
                  color: MobilePalette.violet,
                  progress: projectProgress,
                  onTap: () =>
                      setState(() => _selectedMenu = 'Projects & Tasks'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),

        // 5. TEAM SPOTLIGHT
        // if (_hasPermission('hr_view_directory')) ...[
        //   MobileSectionHeader(
        //     title: 'Team Spotlight',
        //     subtitle: _employees.isEmpty
        //         ? 'Build your workforce directory'
        //         : '${_employees.length} people across ${_departments.length} departments',
        //     actionLabel: 'See all',
        //     onAction: () => Navigator.push(
        //       context,
        //       MaterialPageRoute(
        //         builder: (_) => const EmployeeManagementScreen(),
        //       ),
        //     ).then((_) => _fetchLiveStats()),
        //     isDark: isDark,
        //   ),
        //   const SizedBox(height: 10),
        //   _buildMobileTeamStories(isDark),
        //   const SizedBox(height: 8),
        //   _buildMobileTeamSpotlight(isDark),
        //   const SizedBox(height: 22),
        // ],

        // 7. SECURITY / ROLE FOOTER
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: MobileGlassCard(
            isDark: isDark,
            radius: 18,
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
            onTap: () => setState(() => _selectedMenu = 'My Portal'),
            child: Row(
              children: [
                MobileGradientIcon(
                  icon: Icons.verified_user_rounded,
                  color: MobilePalette.emerald,
                  isDark: isDark,
                  size: 36,
                  iconSize: 17,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Workspace secured',
                        style: TextStyle(
                          color: textTitle,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Role-based access is active for ${widget.role}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: textSub, fontSize: 10),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: MobilePalette.faint(isDark),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildMobileDashboardMenu(bool isDark) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.10)
            : Colors.white.withValues(alpha: 0.82),
        shape: BoxShape.circle,
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.18)
              : Colors.white.withValues(alpha: 0.95),
        ),
      ),
      child: PopupMenuButton<String>(
        padding: EdgeInsets.zero,
        tooltip: 'More',
        icon: Icon(
          Icons.more_horiz_rounded,
          size: 18,
          color: isDark ? Colors.white : const Color(0xFF475569),
        ),
        onSelected: (value) {
          switch (value) {
            case 'personal_tasks':
              _openWorkspaceModule('Personal Tasks');
              break;
            case 'task_review':
              _openWorkspaceModule('Projects & Tasks', subMenu: 'Task Review');
              break;
            case 'finance':
              _openWorkspaceModule('Accounts & Finance');
              break;
            case 'salary_calc':
              _pushInWorkspace(const PayrollProcessingScreen());
              break;
            case 'payroll_approval':
              _pushInWorkspace(const PayrollApprovalScreen());
              break;
            case 'salary_payments':
              _pushInWorkspace(const SalaryPaymentsScreen());
              break;
            case 'salary_templates':
              _pushInWorkspace(const SalaryTemplatesScreen());
              break;
            case 'salary_components':
              _pushInWorkspace(const SalaryComponentsScreen());
              break;
            case 'inventory':
              _openWorkspaceModule('Inventory & Stock');
              break;
            case 'manufacturing':
              _openWorkspaceModule('Manufacturing & BOM');
              break;
            case 'settings':
              setState(() => _selectedMenu = 'My Portal');
              break;
            case 'logout':
              _handleLogout();
              break;
          }
        },
        itemBuilder: (context) => [
          if (_hasPermission('tasks_create_self'))
            const PopupMenuItem(
              value: 'personal_tasks',
              child: Row(
                children: [
                  Icon(Icons.checklist_outlined, size: 17, color: Color(0xFF059669)),
                  SizedBox(width: 10),
                  Text('Personal Tasks'),
                ],
              ),
            ),
          if (_hasPermission('tasks_review') || _hasPermission('tasks_approve'))
            PopupMenuItem(
              value: 'task_review',
              child: Row(
                children: [
                  const Icon(Icons.fact_check_outlined, size: 17, color: Color(0xFF7C3AED)),
                  const SizedBox(width: 10),
                  const Expanded(child: Text('Task Review')),
                  if (_hasReviewTaskDot)
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: Color(0xFFEF4444),
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
            ),
          if (_hasPermission('finance_view_reports') ||
              _hasPermission('finance_manage_accounts') ||
              _hasPermission('finance_create_voucher'))
            const PopupMenuItem(
              value: 'finance',
              child: Row(
                children: [
                  Icon(Icons.account_balance_wallet_outlined, size: 17, color: Color(0xFF059669)),
                  SizedBox(width: 10),
                  Text('Accounts & Finance'),
                ],
              ),
            ),
          if (_hasPermission('salary_calc_view'))
            const PopupMenuItem(
              value: 'salary_calc',
              child: Row(
                children: [
                  Icon(Icons.calculate_outlined, size: 17, color: Color(0xFF0284C7)),
                  SizedBox(width: 10),
                  Text('Salary Calculation'),
                ],
              ),
            ),
          if (_hasPermission('payroll_approval_view'))
            const PopupMenuItem(
              value: 'payroll_approval',
              child: Row(
                children: [
                  Icon(Icons.verified_outlined, size: 17, color: Color(0xFF0F766E)),
                  SizedBox(width: 10),
                  Text('Payroll Approval'),
                ],
              ),
            ),
          if (_hasPermission('salary_payment_view'))
            const PopupMenuItem(
              value: 'salary_payments',
              child: Row(
                children: [
                  Icon(Icons.payments_outlined, size: 17, color: Color(0xFF059669)),
                  SizedBox(width: 10),
                  Text('Salary Payments'),
                ],
              ),
            ),
          if (_hasPermission('salary_templates_manage'))
            const PopupMenuItem(
              value: 'salary_templates',
              child: Row(
                children: [
                  Icon(Icons.layers_outlined, size: 17, color: Color(0xFF0EA5E9)),
                  SizedBox(width: 10),
                  Text('Salary Templates'),
                ],
              ),
            ),
          if (_hasPermission('salary_components_manage'))
            const PopupMenuItem(
              value: 'salary_components',
              child: Row(
                children: [
                  Icon(Icons.tune_outlined, size: 17, color: Color(0xFF6366F1)),
                  SizedBox(width: 10),
                  Text('Salary Components'),
                ],
              ),
            ),
          if (_hasPermission('inventory_view_stock'))
            const PopupMenuItem(
              value: 'inventory',
              child: Row(
                children: [
                  Icon(Icons.inventory_2_outlined, size: 17, color: Color(0xFF0D9488)),
                  SizedBox(width: 10),
                  Text('Inventory & Stock'),
                ],
              ),
            ),
          if (_hasPermission('manufacturing_view_bom'))
            const PopupMenuItem(
              value: 'manufacturing',
              child: Row(
                children: [
                  Icon(Icons.factory_outlined, size: 17, color: Color(0xFFD97706)),
                  SizedBox(width: 10),
                  Text('Manufacturing & BOM'),
                ],
              ),
            ),
          if (_hasPermission('tasks_review') ||
              _hasPermission('tasks_approve') ||
              _hasPermission('finance_view_reports') ||
              _hasPermission('salary_calc_view') ||
              _hasPermission('payroll_approval_view') ||
              _hasPermission('salary_payment_view') ||
              _hasPermission('inventory_view_stock') ||
              _hasPermission('manufacturing_view_bom'))
            const PopupMenuDivider(),
          const PopupMenuItem(
            value: 'settings',
            child: Row(
              children: [
                Icon(Icons.tune_rounded, size: 17, color: Color(0xFF475569)),
                SizedBox(width: 10),
                Text('Settings & profile'),
              ],
            ),
          ),
          const PopupMenuDivider(),
          const PopupMenuItem(
            value: 'logout',
            child: Row(
              children: [
                Icon(Icons.logout_rounded, size: 17, color: Colors.redAccent),
                SizedBox(width: 10),
                Text(
                  'Logout',
                  style: TextStyle(
                    color: Colors.redAccent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ================= 🖼️ SWIPEABLE IMAGE HIGHLIGHTS =================
  List<MobileHeroSlide> _buildMobileHeroSlides(bool isDark) {
    final slides = <MobileHeroSlide>[];

    if (_hasPermission('tasks_view')) {
      slides.add(
        MobileHeroSlide(
          imageUrl: 'assets/images/projects_tasks.png',
          eyebrow: 'Live delivery',
          title: 'Projects in motion',
          subtitle:
              'Active builds, deadlines and field progress — updated the moment your team updates it.',
          metric: _isLoadingStats ? '—' : '$_pendingTasksCount',
          metricLabel: 'open tasks',
          icon: Icons.rocket_launch_rounded,
          accent: MobilePalette.sky,
          onTap: () => setState(() => _selectedMenu = 'Projects & Tasks'),
        ),
      );
    }

    if (_hasAnyHrAccess) {
      slides.add(
        MobileHeroSlide(
          imageUrl: 'assets/images/team_people.jpg',
          eyebrow: 'People pulse',
          title: 'Your team, connected',
          subtitle:
              'Rosters, attendance and appraisals living together in one calm workspace.',
          metric: _isLoadingStats ? '—' : '$_totalEmployees',
          metricLabel: 'on roster',
          icon: Icons.groups_rounded,
          accent: MobilePalette.blue,
          onTap: () => setState(() => _selectedMenu = 'HR & Employees'),
        ),
      );
    }

    if (_hasPermission('manufacturing_view_bom')) {
      slides.add(
        MobileHeroSlide(
          imageUrl: 'assets/images/manufacturing_robot.jpg',
          eyebrow: 'Shop floor',
          title: 'Production never sleeps',
          subtitle:
              'Bill of materials and work orders flowing through every line, in real time.',
          metric: _isLoadingStats ? '—' : '$_totalProjects',
          metricLabel: 'in build',
          icon: Icons.precision_manufacturing_rounded,
          accent: MobilePalette.amber,
          onTap: () =>
              setState(() => _selectedMenu = 'Manufacturing & BOM'),
        ),
      );
    }

    if (_hasPermission('inventory_view_stock')) {
      slides.add(
        MobileHeroSlide(
          imageUrl: 'assets/images/inventory_warehouse.jpg',
          eyebrow: 'Stock health',
          title: 'Warehouse at a glance',
          subtitle:
              'Raw materials, finished goods and reorder signals — synced across every shelf.',
          metric: 'LIVE',
          metricLabel: 'stock sync',
          icon: Icons.inventory_2_rounded,
          accent: const Color(0xFF0D9488),
          onTap: () => setState(() => _selectedMenu = 'Inventory & Stock'),
        ),
      );
    }

    if (_hasPermission('finance_view_reports')) {
      slides.add(
        MobileHeroSlide(
          imageUrl: 'assets/images/finance_accounting.jpg',
          eyebrow: 'Money flow',
          title: 'Spend with confidence',
          subtitle:
              'Live ledgers, invoices and margins distilled into decisions you can trust.',
          metric: _isLoadingStats ? '—' : '$_completedProjects',
          metricLabel: 'delivered',
          icon: Icons.account_balance_wallet_rounded,
          accent: MobilePalette.violet,
          onTap: () => setState(() => _selectedMenu = 'Accounts & Finance'),
        ),
      );
    }

    // Never leave the carousel empty for a brand-new workspace.
    if (slides.isEmpty) {
      slides.add(
        MobileHeroSlide(
          imageUrl:
              'https://images.unsplash.com/photo-1581092918056-0c4c3acd3789?auto=format&fit=crop&w=1000&q=70',
          eyebrow: 'Welcome aboard',
          title: 'Your plant, fully connected',
          subtitle:
              'Set up your team, projects and modules to unlock live highlights here.',
          metric: '24/7',
          metricLabel: 'visibility',
          icon: Icons.auto_awesome_rounded,
          accent: MobilePalette.emerald,
          onTap: () => setState(() => _selectedMenu = 'My Portal'),
        ),
      );
    }

    return slides.take(5).toList(growable: false);
  }

  // ================= 🧭 HORIZONTAL MODULE IMAGE RAIL =================
  Widget _buildMobileModuleRail(bool isDark) {
    final cards = <Widget>[];

    void addCard({
      required String imageUrl,
      required String title,
      required String subtitle,
      required IconData icon,
      required Color accent,
      required VoidCallback onTap,
    }) {
      cards.add(
        MobileImageRailCard(
          imageUrl: imageUrl,
          title: title,
          subtitle: subtitle,
          icon: icon,
          accent: accent,
          isDark: isDark,
          onTap: onTap,
        ),
      );
    }

    if (_hasAnyHrAccess) {
      addCard(
        imageUrl:
            'https://images.unsplash.com/photo-1556761175-b413da4baf72?auto=format&fit=crop&w=800&q=70',
        title: 'People & HR',
        subtitle: 'Roster, leave & appraisals',
        icon: Icons.groups_rounded,
        accent: MobilePalette.blue,
        onTap: () => setState(() => _selectedMenu = 'HR & Employees'),
      );
    }
    if (_hasPermission('tasks_view')) {
      addCard(
        imageUrl:
            'https://images.unsplash.com/photo-1504917595217-d4dc5ebe6122?auto=format&fit=crop&w=800&q=70',
        title: 'Projects',
        subtitle: 'Tasks, boards & deadlines',
        icon: Icons.assignment_rounded,
        accent: MobilePalette.sky,
        onTap: () => setState(() => _selectedMenu = 'Projects & Tasks'),
      );
    }
    if (_hasPermission('inventory_view_stock')) {
      addCard(
        imageUrl:
            'https://images.unsplash.com/photo-1586528116311-ad8dd3c8310d?auto=format&fit=crop&w=800&q=70',
        title: 'Inventory',
        subtitle: 'Stock, GRN & reorder points',
        icon: Icons.inventory_2_rounded,
        accent: const Color(0xFF0D9488),
        onTap: () => setState(() => _selectedMenu = 'Inventory & Stock'),
      );
    }
    if (_hasPermission('manufacturing_view_bom')) {
      addCard(
        imageUrl:
            'https://images.unsplash.com/photo-1518770660439-4636190af475?auto=format&fit=crop&w=800&q=70',
        title: 'Production',
        subtitle: 'BOM, lines & work orders',
        icon: Icons.precision_manufacturing_rounded,
        accent: const Color(0xFFF97316),
        onTap: () =>
            setState(() => _selectedMenu = 'Manufacturing & BOM'),
      );
    }
    if (_hasPermission('finance_view_reports')) {
      addCard(
        imageUrl:
            'https://images.unsplash.com/photo-1454165804606-c3d57bc86b40?auto=format&fit=crop&w=800&q=70',
        title: 'Finance',
        subtitle: 'Invoices, ledgers & margins',
        icon: Icons.account_balance_wallet_rounded,
        accent: MobilePalette.emerald,
        onTap: () => setState(() => _selectedMenu = 'Accounts & Finance'),
      );
    }
    addCard(
      imageUrl:
          'https://images.unsplash.com/photo-1497366216548-37526070297c?auto=format&fit=crop&w=800&q=70',
      title: 'Workspace',
      subtitle: 'Profile, theme & security',
      icon: Icons.tune_rounded,
      accent: MobilePalette.violet,
      onTap: () => setState(() => _selectedMenu = 'My Portal'),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MobileSectionHeader(
          title: 'Explore Modules',
          subtitle: 'Swipe through your connected workspace',
          actionLabel: 'All',
          onAction: () => setState(() => _selectedMenu = 'My Portal'),
          isDark: isDark,
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 136,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            physics: const BouncingScrollPhysics(),
            itemCount: cards.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) => cards[index],
          ),
        ),
        const SizedBox(height: 22),
      ],
    );
  }

  // ================= 🟢 ROUNDED TEAM STORIES =================
  Widget _buildMobileTeamStories(bool isDark) {
    if (_employees.isEmpty) return const SizedBox.shrink();

    const colors = [
      MobilePalette.emerald,
      MobilePalette.blue,
      MobilePalette.violet,
      MobilePalette.amber,
      MobilePalette.cyan,
      MobilePalette.rose,
    ];

    final stories = <MobileStoryItem>[
      MobileStoryItem(
        label: 'Add',
        initials: '+',
        color: MobilePalette.emerald,
        add: true,
        onTap: () => _pushInWorkspace(const EmployeeManagementScreen()).then((_) => _fetchLiveStats()),
      ),
    ];

    final count = _employees.length > 12 ? 12 : _employees.length;
    for (var i = 0; i < count; i++) {
      final raw = _employees[i];
      final emp = raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{};
      final name = (emp['full_name'] ?? 'Staff Member').toString().trim();
      final parts = name.split(RegExp(r'\s+'));
      final initials = parts
          .where((part) => part.isNotEmpty)
          .take(2)
          .map((part) => part[0].toUpperCase())
          .join();

      stories.add(
        MobileStoryItem(
          label: parts.isNotEmpty ? parts.first : 'Staff',
          initials: initials.isEmpty ? 'E' : initials,
          color: colors[i % colors.length],
          live: i < 2,
          onTap: () => _openEmployeeFromMobile(emp),
        ),
      );
    }

    return MobileStoryRail(items: stories, isDark: isDark);
  }

  Widget _buildMobileProgressRing({
    required double value,
    required bool isDark,
  }) {
    final pct = (value * 100).round().clamp(0, 100);
    return SizedBox(
      width: 64,
      height: 64,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox.expand(
            child: CircularProgressIndicator(
              value: value <= 0 ? 0.015 : value,
              strokeWidth: 6,
              strokeCap: StrokeCap.round,
              backgroundColor: isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : const Color(0xFFE2E8F0),
              valueColor: AlwaysStoppedAnimation<Color>(
                isDark ? MobilePalette.mint : MobilePalette.emeraldDeep,
              ),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$pct%',
                style: TextStyle(
                  color: MobilePalette.title(isDark),
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                ),
              ),
              Text(
                'done',
                style: TextStyle(
                  color: MobilePalette.faint(isDark),
                  fontSize: 9,
                  fontWeight: FontWeight.w500,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMobileHeroStat({
    required IconData icon,
    required String value,
    required String label,
    required Color color,
    required bool isDark,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: color.withValues(alpha: isDark ? 0.16 : 0.10),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 15, color: color),
        ),
        const SizedBox(width: 7),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              value,
              style: TextStyle(
                color: MobilePalette.title(isDark),
                fontSize: 15,
                fontWeight: FontWeight.w700,
                height: 1.05,
              ),
            ),
            Text(
              label,
              style: TextStyle(
                color: MobilePalette.faint(isDark),
                fontSize: 9.5,
                fontWeight: FontWeight.w500,
                height: 1.2,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildMobileHeroDivider(bool isDark) {
    return Container(
      width: 1,
      height: 30,
      color: isDark
          ? Colors.white.withValues(alpha: 0.08)
          : const Color(0xFFE2E8F0),
    );
  }

  Widget _buildMobileQuickLaunch(bool isDark) {
    final tiles = <Widget>[];

    if (_hasPermission('hr_view_directory')) {
      tiles.add(
        MobileActionTile(
          label: 'Team',
          icon: Icons.people_alt_rounded,
          color: MobilePalette.blue,
          isDark: isDark,
          onTap: () => setState(() => _selectedMenu = 'HR & Employees'),
        ),
      );
    }
    if (_hasPermission('attendance_view_logs') ||
        _hasPermission('attendance_import_excel')) {
      tiles.add(
        MobileActionTile(
          label: 'Attendance',
          icon: Icons.fingerprint_rounded,
          color: MobilePalette.rose,
          isDark: isDark,
          onTap: () => _pushInWorkspace(const AttendanceScreen()),
        ),
      );
    }
    if (_hasPermission('leaves_apply') || _hasPermission('leaves_approve')) {
      tiles.add(
        MobileActionTile(
          label: 'Leaves',
          icon: Icons.event_available_rounded,
          color: MobilePalette.violet,
          isDark: isDark,
          onTap: () => _pushInWorkspace(const LeaveManagementScreen()),
        ),
      );
    }
    if (_hasPermission('tasks_view')) {
      tiles.add(
        MobileActionTile(
          label: 'Projects',
          icon: Icons.assignment_rounded,
          color: MobilePalette.sky,
          isDark: isDark,
          badge: _pendingTasksCount > 0
              ? (_pendingTasksCount > 99 ? '99+' : '$_pendingTasksCount')
              : null,
          onTap: () => _pushInWorkspace(
            const ProjectTasksScreen(
              key: ValueKey('project_tasks_projects_view'),
              initialTopView: 0,
            ),
          ),
        ),
      );
    }
    if (_hasPermission('tasks_view') ||
        _hasPermission('tasks_view_all_general') ||
        _hasPermission('tasks_create_assign')) {
      tiles.add(
        MobileActionTile(
          label: 'General Tasks',
          icon: Icons.list_alt_rounded,
          color: const Color(0xFF0284C7),
          isDark: isDark,
          onTap: () => _pushInWorkspace(
            const ProjectTasksScreen(
              key: ValueKey('project_tasks_general_view'),
              initialTopView: 1,
            ),
          ),
        ),
      );
    }
    if (widget.role != 'Super Admin' && _hasPermission('tasks_create_self')) {
      tiles.add(
        MobileActionTile(
          label: 'Personal Tasks',
          icon: Icons.checklist_rounded,
          color: const Color(0xFF059669),
          isDark: isDark,
          onTap: () => _pushInWorkspace(
            const ProjectTasksScreen(
              key: ValueKey('project_tasks_personal_view'),
              initialTopView: 2,
            ),
          ),
        ),
      );
    }
    if (_hasPermission('tasks_review') || _hasPermission('tasks_approve')) {
      tiles.add(
        MobileActionTile(
          label: 'Task Review',
          icon: Icons.fact_check_rounded,
          color: const Color(0xFF7C3AED),
          isDark: isDark,
          badge: _hasReviewTaskDot ? '•' : null,
          onTap: () => _pushInWorkspace(
            TaskReviewScreen(onReviewChanged: _fetchNotifications),
          ),
        ),
      );
    }
    if (_hasPermission('employee_report')) {
      tiles.add(
        MobileActionTile(
          label: 'Employee Report',
          icon: Icons.assessment_outlined,
          color: const Color(0xFF0F6F68),
          isDark: isDark,
          onTap: () => _pushInWorkspace(const EmployeeReportScreen()),
        ),
      );
    }
    if (_hasPermission('hr_manage_departments')) {
      tiles.add(
        MobileActionTile(
          label: 'Departments',
          icon: Icons.account_tree_outlined,
          color: const Color(0xFF8B5CF6),
          isDark: isDark,
          onTap: () => _pushInWorkspace(const DepartmentsScreen()),
        ),
      );
    }
    if (_hasPermission('inventory_view_stock')) {
      tiles.add(
        MobileActionTile(
          label: 'Inventory',
          icon: Icons.inventory_2_rounded,
          color: const Color(0xFF0D9488),
          isDark: isDark,
          onTap: () => setState(() => _selectedMenu = 'Inventory & Stock'),
        ),
      );
    }
    if (_hasPermission('manufacturing_view_bom')) {
      tiles.add(
        MobileActionTile(
          label: 'Production',
          icon: Icons.precision_manufacturing_rounded,
          color: const Color(0xFFF97316),
          isDark: isDark,
          onTap: () =>
              setState(() => _selectedMenu = 'Manufacturing & BOM'),
        ),
      );
    }
    if (_hasPermission('salary_calc_view') &&
        !_hasPermission('finance_view_reports')) {
      tiles.add(
        MobileActionTile(
          label: 'Calculation',
          icon: Icons.calculate_rounded,
          color: MobilePalette.emerald,
          isDark: isDark,
          onTap: () => _pushInWorkspace(const PayrollProcessingScreen()),
        ),
      );
    }
    if (_hasPermission('payroll_approval_view') &&
        !_hasPermission('finance_view_reports')) {
      tiles.add(
        MobileActionTile(
          label: 'Approval',
          icon: Icons.verified_rounded,
          color: const Color(0xFF0F766E),
          isDark: isDark,
          onTap: () => _pushInWorkspace(const PayrollApprovalScreen()),
        ),
      );
    }
    if (_hasPermission('salary_payment_view') &&
        !_hasPermission('finance_view_reports')) {
      tiles.add(
        MobileActionTile(
          label: 'Payments',
          icon: Icons.payments_rounded,
          color: const Color(0xFF059669),
          isDark: isDark,
          onTap: () => _pushInWorkspace(const SalaryPaymentsScreen()),
        ),
      );
    }
    if (_hasPermission('finance_view_reports')) {
      tiles.add(
        MobileActionTile(
          label: 'Finance',
          icon: Icons.account_balance_wallet_rounded,
          color: MobilePalette.emerald,
          isDark: isDark,
          onTap: () => setState(() => _selectedMenu = 'Accounts & Finance'),
        ),
      );
    }
    tiles.add(
      MobileActionTile(
        label: 'More',
        icon: Icons.grid_view_rounded,
        color: const Color(0xFF64748B),
        isDark: isDark,
        onTap: () => setState(() => _selectedMenu = 'My Portal'),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        const columns = 4;
        const gap = 8.0;
        final available = constraints.maxWidth.isFinite &&
                constraints.maxWidth > 0
            ? constraints.maxWidth
            : 360.0;
        final rawTileWidth = (available - gap * (columns - 1)) / columns;
        // Shave a fraction of a pixel so floating-point rounding can never
        // push the 4th tile onto a new row.
        final tileWidth = rawTileWidth > 0 ? rawTileWidth - 0.05 : 64.0;

        // Wrap sizes each row to its content, so there is no leftover space
        // under the icon/label inside the tiles.
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final tile in tiles)
              SizedBox(width: tileWidth, child: tile),
          ],
        );
      },
    );
  }

  Widget _buildMobileOverviewCard({
    required bool isDark,
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
    required double progress,
    required VoidCallback onTap,
    int? countValue,
  }) {
    final textTitle = MobilePalette.title(isDark);
    final textSub = MobilePalette.body(isDark);
    final valueStyle = TextStyle(
      color: textTitle,
      fontSize: 26,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.8,
      height: 1.0,
    );

    return MobileGlassCard(
      isDark: isDark,
      radius: 18,
      padding: const EdgeInsets.all(14),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              MobileGradientIcon(
                icon: icon,
                color: color,
                isDark: isDark,
                size: 34,
                iconSize: 16,
              ),
              const Spacer(),
              Icon(
                Icons.arrow_outward_rounded,
                size: 14,
                color: MobilePalette.faint(isDark),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (countValue != null)
            MobileCountUp(value: countValue, style: valueStyle)
          else
            Text(value, style: valueStyle),
          const SizedBox(height: 3),
          Text(
            title,
            style: TextStyle(
              color: textTitle,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: textSub,
              fontSize: 10,
              height: 1.35,
              fontWeight: FontWeight.w400,
            ),
          ),
          const SizedBox(height: 11),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 4,
              backgroundColor: MobilePalette.hairline(isDark),
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileTeamSpotlight(bool isDark) {
    if (_employees.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: MobileGlassCard(
          isDark: isDark,
          radius: 20,
          padding: const EdgeInsets.all(16),
          onTap: () => _pushInWorkspace(const EmployeeManagementScreen()).then((_) => _fetchLiveStats()),
          child: Row(
            children: [
              MobileGradientIcon(
                icon: Icons.person_add_alt_1_rounded,
                color: MobilePalette.blue,
                isDark: isDark,
                size: 42,
                iconSize: 19,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Add your first team member',
                      style: TextStyle(
                        color: MobilePalette.title(isDark),
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Onboard staff to unlock rosters, attendance and payroll insights.',
                      style: TextStyle(
                        color: MobilePalette.body(isDark),
                        fontSize: 10.5,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_rounded,
                size: 17,
                color: MobilePalette.faint(isDark),
              ),
            ],
          ),
        ),
      );
    }

    const avatarColors = [
      MobilePalette.emerald,
      MobilePalette.blue,
      MobilePalette.violet,
      MobilePalette.amber,
      MobilePalette.cyan,
      MobilePalette.rose,
    ];

    final count = _employees.length > 8 ? 8 : _employees.length;

    return SizedBox(
      height: 146,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        physics: const BouncingScrollPhysics(),
        itemCount: count,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final raw = _employees[index];
          final emp = raw is Map
              ? Map<String, dynamic>.from(raw)
              : <String, dynamic>{};
          final name = (emp['full_name'] ?? 'Staff Member').toString();
          final code = (emp['emp_code'] ?? 'EMP').toString();
          final desig = (emp['designation'] ?? 'Team Member').toString();
          final initial = name.isNotEmpty ? name[0].toUpperCase() : 'E';
          final color = avatarColors[index % avatarColors.length];
          final isTopPerformer = index < 3;

          return SizedBox(
            width: 168,
            child: MobileGlassCard(
              isDark: isDark,
              radius: 20,
              padding: const EdgeInsets.all(13),
              onTap: () => _openEmployeeFromMobile(emp),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: isDark ? 0.20 : 0.12),
                          shape: BoxShape.circle,
                        ),
                        child: Center(
                          child: Text(
                            initial,
                            style: TextStyle(
                              color: isDark
                                  ? Color.lerp(color, Colors.white, 0.35)
                                  : color,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      if (isTopPerformer)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: MobilePalette.amber.withValues(
                              alpha: isDark ? 0.20 : 0.14,
                            ),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.star_rounded,
                                size: 9,
                                color: MobilePalette.amber,
                              ),
                              SizedBox(width: 2),
                              Text(
                                'A+',
                                style: TextStyle(
                                  color: Color(0xFFB45309),
                                  fontSize: 8,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: MobilePalette.title(isDark),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    desig,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: MobilePalette.body(isDark),
                      fontSize: 9.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const Spacer(),
                  Row(
                    children: [
                      Container(
                        width: 5,
                        height: 5,
                        decoration: const BoxDecoration(
                          color: MobilePalette.emerald,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          code,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: MobilePalette.faint(isDark),
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.2,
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
      ),
    );
  }

  Future<void> _openEmployeeFromMobile(Map<String, dynamic> emp) async {
    final session = await SessionManager.getUserSession();
    final isOwnProfile =
        session['userId'] != null && session['userId'] == emp['user_id'];
    final canViewLifecycle = _hasPermission('hr_view_lifecycle');

    if (!mounted) return;

    if (canViewLifecycle || isOwnProfile) {
      _pushInWorkspace(EmployeeDetailsScreen(employeeId: emp['employee_id']));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '🔒 Access denied: you cannot view another staff member\'s profile.',
          ),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  // ================= 📊 EXECUTIVE COMMAND DASHBOARD OVERVIEW (FROSTED GLASS) =================
  Widget _buildEmployeesByDepartmentCard(
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
    bool isDark,
  ) {
    final counts = <String, int>{};
    for (final raw in _employees) {
      if (raw is! Map) continue;
      final deptRaw = (raw['department_name'] ?? raw['department'] ?? '').toString().trim();
      final dept = deptRaw.isEmpty ? 'Other' : deptRaw;
      counts[dept] = (counts[dept] ?? 0) + 1;
    }

    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    const palette = [
      Color(0xFF0B6E4F), // Deep Emerald
      Color(0xFF2563EB), // Royal Blue
      Color(0xFF7C3AED), // Violet
      Color(0xFFD97706), // Amber
      Color(0xFF0EA5E9), // Sky
      Color(0xFFEC4899), // Pink
    ];

    final totalStaff = _employees.length;
    final segments = sorted.isEmpty
        ? [
            ChartSegment(
              label: 'No staff',
              value: 1,
              color: isDark ? Colors.white24 : const Color(0xFFE2E8F0),
            ),
          ]
        : [
            for (int i = 0; i < sorted.length; i++)
              ChartSegment(
                label: sorted[i].key,
                value: sorted[i].value.toDouble(),
                color: palette[i % palette.length],
              ),
          ];

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: cardBorder, width: 1),
        boxShadow: const [
          BoxShadow(color: Color(0x0D000000), blurRadius: 4, offset: Offset(0, 1)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Employees by department',
                style: TextStyle(
                  color: textTitle,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Active headcount',
                style: TextStyle(color: textSub, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Center(
            child: AnimatedDonutChart(
              centerTitle: '$totalStaff',
              centerSubtitle: 'staff',
              size: 160,
              strokeWidth: 22,
              showLegend: false,
              segments: segments,
            ),
          ),
          const SizedBox(height: 18),
          if (sorted.isEmpty)
            Center(
              child: Text(
                'No employees yet',
                style: TextStyle(color: textSub, fontSize: 12),
              ),
            )
          else
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: Column(
                  children: [
                    for (int i = 0; i < (sorted.length > 5 ? 5 : sorted.length); i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                color: palette[i % palette.length],
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                sorted[i].key,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: textSub,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            Text(
                              '${sorted[i].value}',
                              style: TextStyle(
                                color: textTitle,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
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

  Widget _buildAppraisalOverviewSection(
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
    bool isDark,
  ) {
    final donutCard = Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: cardBorder, width: 1),
        boxShadow: const [
          BoxShadow(color: Color(0x0D000000), blurRadius: 4, offset: Offset(0, 1)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Appraisal Index',
                      style: TextStyle(
                        color: textTitle,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Live workforce attendance, tasks & quality',
                      style: TextStyle(color: textSub, fontSize: 12),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF059669).withValues(alpha: isDark ? 0.2 : 0.10),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  'Live Score',
                  style: TextStyle(
                    color: Color(0xFF059669),
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Center(
            child: AnimatedDonutChart(
              centerTitle: _hasPerformanceData ? '${_appraisalIndex.toStringAsFixed(1)}%' : '0%',
              centerSubtitle: 'Appraisal Index',
              size: 184,
              strokeWidth: 22,
              segments: [
                ChartSegment(
                  label: 'Attendance (${_attendanceRate.toStringAsFixed(0)}%)',
                  value: _hasPerformanceData ? (_attendanceRate > 0 ? _attendanceRate : 1.0) : 33.3,
                  color: const Color(0xFF22C55E),
                ),
                ChartSegment(
                  label: 'Tasks (${_taskRate.toStringAsFixed(0)}%)',
                  value: _hasPerformanceData ? (_taskRate > 0 ? _taskRate : 1.0) : 33.3,
                  color: const Color(0xFF0284C7),
                ),
                ChartSegment(
                  label: 'Quality (${_qualityRate.toStringAsFixed(0)}%)',
                  value: _hasPerformanceData ? (_qualityRate > 0 ? _qualityRate : 1.0) : 33.3,
                  color: const Color(0xFFF59E0B),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final breakdownColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 10),
          child: Text(
            'Performance Breakdown',
            style: TextStyle(
              color: textTitle,
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        _buildBreakdownCard(
          icon: Icons.fingerprint_rounded,
          title: 'Attendance & Punctuality',
          subtitle: _hasPerformanceData
              ? '${_attendanceRate.toStringAsFixed(0)}% on-time shift record'
              : 'No biometric check-in data yet',
          percentText: '${_attendanceRate.toStringAsFixed(0)}%',
          trendText: _attendanceRate >= 90 ? '+2.4%' : (_attendanceRate > 0 ? 'Normal' : '0%'),
          progressValue: (_attendanceRate / 100.0).clamp(0.0, 1.0),
          progressColor: const Color(0xFF22C55E),
          cardBg: cardBg,
          cardBorder: cardBorder,
          textTitle: textTitle,
          textSub: textSub,
          isDark: isDark,
        ),
        const SizedBox(height: 12),
        _buildBreakdownCard(
          icon: Icons.assignment_turned_in_rounded,
          title: 'Production Tasks Done',
          subtitle: _hasPerformanceData
              ? '${_taskRate.toStringAsFixed(0)}% work orders completed'
              : 'No tasks assigned yet',
          percentText: '${_taskRate.toStringAsFixed(0)}%',
          trendText: _taskRate >= 80 ? '+3.1%' : (_taskRate > 0 ? 'Active' : '0%'),
          progressValue: (_taskRate / 100.0).clamp(0.0, 1.0),
          progressColor: const Color(0xFF0284C7),
          cardBg: cardBg,
          cardBorder: cardBorder,
          textTitle: textTitle,
          textSub: textSub,
          isDark: isDark,
        ),
        const SizedBox(height: 12),
        _buildBreakdownCard(
          icon: Icons.verified_rounded,
          title: 'Quality & Zero Defects',
          subtitle: _hasPerformanceData
              ? '${_qualityRate.toStringAsFixed(0)}% defect-free QA output'
              : 'No QA logs recorded yet',
          percentText: '${_qualityRate.toStringAsFixed(0)}%',
          trendText: _qualityRate >= 90 ? 'Top' : (_qualityRate > 0 ? 'Good' : '0%'),
          progressValue: (_qualityRate / 100.0).clamp(0.0, 1.0),
          progressColor: const Color(0xFFF59E0B),
          cardBg: cardBg,
          cardBorder: cardBorder,
          textTitle: textTitle,
          textSub: textSub,
          isDark: isDark,
        ),
      ],
    );

    final deptCard = _buildEmployeesByDepartmentCard(
      cardBg,
      cardBorder,
      textTitle,
      textSub,
      isDark,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 980) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              deptCard,
              const SizedBox(height: 16),
              donutCard,
              const SizedBox(height: 16),
              breakdownColumn,
            ],
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 4, child: deptCard),
              const SizedBox(width: 16),
              Expanded(flex: 4, child: donutCard),
              const SizedBox(width: 16),
              Expanded(flex: 4, child: breakdownColumn),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDashboardOverview() {
    final isDark = ThemeController.isDarkMode.value;

    // Clean enterprise desktop surface: opaque white card, 1px slate border.
    final cardBg = isDark ? EnterpriseColors.sidebarDeep : EnterpriseColors.surface;
    final textTitle = isDark ? Colors.white : EnterpriseColors.textPrimary;
    final textSub = isDark
        ? EnterpriseColors.sidebarMuted
        : EnterpriseColors.textSecondary;
    final cardBorder = isDark
        ? EnterpriseColors.sidebarHover
        : EnterpriseColors.border;

    final adminName = _effectiveUserName;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. WELCOME HEADER (Direct on background, no card box)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF059669).withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.3)),
                    ),
                    child: const Icon(Icons.waving_hand_rounded, color: Color(0xFF059669), size: 24),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 10,
                          runSpacing: 6,
                          children: [
                            Text(
                              'Welcome back, $adminName 👋',
                              style: TextStyle(color: textTitle, fontSize: 18.5, fontWeight: FontWeight.bold),
                            ),
                            _buildRoleBadge(widget.role, isDark),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Row(
                          children: [
                            Text(
                              widget.adminEmail,
                              style: TextStyle(color: textSub, fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                            Text('  •  ', style: TextStyle(color: textSub.withValues(alpha: 0.5), fontSize: 12)),
                            Container(
                              width: 6,
                              height: 6,
                              decoration: const BoxDecoration(
                                color: Color(0xFF10B981),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              'Workspace Active',
                              style: TextStyle(color: const Color(0xFF059669), fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                            Text('  •  ', style: TextStyle(color: textSub.withValues(alpha: 0.5), fontSize: 12)),
                            Flexible(
                              child: Text(
                                'Everything is running smoothly today.',
                                style: TextStyle(color: textSub, fontSize: 12),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const EnterpriseStatusChip(
                    'System Online',
                    status: EnterpriseStatus.active,
                  ),
                ],
              ),
        ),
        const SizedBox(height: 16),

        // 2. 4 LUXURY FROSTED GLASS KPI CARDS
        LayoutBuilder(
          builder: (context, constraints) {
            final crossAxisCount = constraints.maxWidth > 950 ? 4 : (constraints.maxWidth > 550 ? 2 : 1);
            return GridView.count(
              crossAxisCount: crossAxisCount,
              shrinkWrap: true,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
              childAspectRatio: crossAxisCount == 1 ? 2.6 : 1.7,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                // 1. Total Employees Card
                _buildGlassKpiCard(
                  'Total Employees',
                  _isLoadingStats ? '...' : '$_totalEmployees Active',
                  Icons.people_outline,
                  const Color(0xFF2563EB),
                  'Active Staff Verified',
                  cardBg, cardBorder, textTitle, textSub, isDark,
                ),

                // 2. Assigned Tasks Card (Ab Clickable hai & "/" ke sath dikhega)
                InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: () => setState(() => _selectedMenu = 'Projects & Tasks'),
                  child: _buildGlassKpiCard(
                    'Assigned Tasks',
                    _isLoadingStats ? '...' : '$_pendingTasksCount / $_totalTasksCount Pending',
                    Icons.assignment_turned_in_outlined,
                    const Color(0xFFD97706),
                    'Click to View Tasks • In-Progress',
                    cardBg, cardBorder, textTitle, textSub, isDark,
                  ),
                ),

                // 3. Departments Card (Clickable)
                InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: _openDepartmentManagementDialog,
                  child: _buildGlassKpiCard(
                    'Departments',
                    _isLoadingStats ? '...' : '${_departments.length} Units',
                    Icons.domain_rounded,
                    const Color(0xFF7C3AED),
                    'Click to Manage • Allocations',
                    cardBg, cardBorder, textTitle, textSub, isDark,
                  ),
                ),

                // 4. Pending Projects Card (Ab "/" ke sath: 2 / 2 In-Progress)
                InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: () => setState(() => _selectedMenu = 'Projects & Tasks'),
                  child: _buildGlassKpiCard(
                    'Pending Projects',
                    _isLoadingStats ? '...' : '$_pendingProjects / $_totalProjects In-Progress',
                    Icons.pending_actions_rounded,
                    const Color(0xFF059669),
                    _completedProjects > 0 ? '$_completedProjects Completed' : 'Active & Planning',
                    cardBg, cardBorder, textTitle, textSub, isDark,
                  ),
                ),

                // Note: Agar aap "Completed Projects" ka 5th card alag se rakhna chahte hain toh rakh sakte hain,
                // warna upar ke 4 cards ek perfect single row banayenge!
              ],
            );
          },
        ),
        const SizedBox(height: 22),

        // 3. APPRAISAL INDEX DONUT & PERFORMANCE BREAKDOWN
        _buildAppraisalOverviewSection(cardBg, cardBorder, textTitle, textSub, isDark),
        const SizedBox(height: 22),

        // 4. PENDING APPROVALS & QUICK ACTIONS
        LayoutBuilder(
          builder: (context, constraints) {
            final isNarrow = constraints.maxWidth < 900;
            return isNarrow
                ? Column(
              children: [
                _buildPendingApprovalsPanel(cardBg, cardBorder, textTitle, textSub, isDark),
                const SizedBox(height: 18),
                _buildQuickOperationsPanel(cardBg, cardBorder, textTitle, textSub, isDark),
              ],
            )
                : IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 6,
                    child: _buildPendingApprovalsPanel(cardBg, cardBorder, textTitle, textSub, isDark),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 5,
                    child: _buildQuickOperationsPanel(cardBg, cardBorder, textTitle, textSub, isDark),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }


  // ================= 🏢 DEPARTMENT MANAGEMENT SCREEN (VIEW, ADD, EDIT, DELETE, MEMBERS) =================
  void _openDepartmentManagementDialog() {
    _pushGuarded(
      const DepartmentsScreen(),
      permissionKey: 'hr_manage_departments',
      moduleTitle: 'Department Management',
    ).then((_) {
      _fetchLiveStats();
    });
  }

  // Add / Edit Department Sub-Dialog with Real-Time Staff Member Assignment
//   void _openAddEditDeptDialog(Map<String, dynamic>? deptToEdit, StateSetter setParentModalState) async {
//     if (!_hasPermission('hr_manage_departments')) return;
    // 1. Fetch latest employees from backend to ensure up-to-date staff list
//     try {
//       final empRes = await ApiClient.get(Uri.parse('$_apiHost/api/hr/employees'));
//       if (empRes.statusCode == 200) {
//         final empData = jsonDecode(empRes.body);
//         if (empData['success'] == true && empData['data'] is List) {
//           _employees = empData['data'];
//         }
//       }
//     } catch (_) {}
// 
//     if (!mounted) return;
// 
//     final isEditing = deptToEdit != null;
//     final nameCtrl = TextEditingController(text: isEditing ? (deptToEdit['name'] ?? '') : '');
//     final searchCtrl = TextEditingController();
// 
//     final targetDeptId = isEditing ? int.tryParse(deptToEdit['department_id']?.toString() ?? '') : null;
//     final targetDeptName = isEditing ? (deptToEdit['name'] ?? '').toString().trim().toLowerCase() : '';
// 
    // Pre-populate selected members currently assigned to this department
//     final Set<int> selectedMemberIds = {};
//     if (isEditing) {
//       for (var emp in _employees) {
//         final empId = int.tryParse(emp['employee_id']?.toString() ?? '');
//         final empDeptId = int.tryParse(emp['department_id']?.toString() ?? '');
//         final empDeptName = (emp['department_name'] ?? '').toString().trim().toLowerCase();
// 
//         if (empId != null) {
//           if (targetDeptId != null && empDeptId == targetDeptId) {
//             selectedMemberIds.add(empId);
//           } else if (targetDeptName.isNotEmpty && empDeptName == targetDeptName) {
//             selectedMemberIds.add(empId);
//           }
//         }
//       }
//     }
// 
//     bool isSaving = false;
//     String filterQuery = '';
// 
//     showDialog(
//       context: context,
//       barrierDismissible: false,
//       builder: (ctx) => StatefulBuilder(
//         builder: (dialogCtx, setDialogState) {
//           final isDark = ThemeController.isDarkMode.value;
//           final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
//           final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);
//           final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
//           final textSub = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
//           final listBg = isDark ? Colors.black.withValues(alpha: 0.25) : const Color(0xFFF8FAFC);
// 
//           final filteredEmployees = _employees.where((emp) {
//             if (filterQuery.isEmpty) return true;
//             final q = filterQuery.toLowerCase();
//             final name = (emp['full_name'] ?? '').toString().toLowerCase();
//             final code = (emp['emp_code'] ?? '').toString().toLowerCase();
//             final desig = (emp['designation'] ?? '').toString().toLowerCase();
//             return name.contains(q) || code.contains(q) || desig.contains(q);
//           }).toList();
// 
//           final allFilteredSelected = filteredEmployees.isNotEmpty &&
//               filteredEmployees.every((e) => selectedMemberIds.contains(int.tryParse(e['employee_id']?.toString() ?? '')));
// 
//           return Dialog(
//             backgroundColor: Colors.transparent,
//             insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
//             child: Container(
//               width: 540,
//               constraints: const BoxConstraints(maxHeight: 680),
//               padding: const EdgeInsets.all(22),
//               decoration: BoxDecoration(
//                 color: dialogBg,
//                 borderRadius: BorderRadius.circular(20),
//                 border: Border.all(color: cardBorder, width: 1.2),
//                 boxShadow: [
//                   BoxShadow(
//                     color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.1),
//                     blurRadius: 26,
//                     offset: const Offset(0, 10),
//                   ),
//                 ],
//               ),
//               child: Column(
//                 mainAxisSize: MainAxisSize.min,
//                 crossAxisAlignment: CrossAxisAlignment.start,
//                 children: [
                  // Dialog Header
//                   Row(
//                     children: [
//                       Container(
//                         padding: const EdgeInsets.all(10),
//                         decoration: BoxDecoration(
//                           color: const Color(0xFF059669).withValues(alpha: 0.15),
//                           borderRadius: BorderRadius.circular(12),
//                         ),
//                         child: Icon(
//                           isEditing ? Icons.edit_note_rounded : Icons.domain_add_rounded,
//                           color: const Color(0xFF059669),
//                           size: 24,
//                         ),
//                       ),
//                       const SizedBox(width: 14),
//                       Expanded(
//                         child: Column(
//                           crossAxisAlignment: CrossAxisAlignment.start,
//                           children: [
//                             Text(
//                               isEditing ? 'Edit Department & Staff' : 'Create New Department',
//                               style: TextStyle(color: textTitle, fontSize: 17, fontWeight: FontWeight.bold),
//                             ),
//                             const SizedBox(height: 2),
//                             Text(
//                               isEditing
//                                   ? 'Update department name and allocate team members'
//                                   : 'Name the department and assign initial team members',
//                               style: TextStyle(color: textSub, fontSize: 11.5),
//                             ),
//                           ],
//                         ),
//                       ),
//                       IconButton(
//                         icon: Icon(Icons.close_rounded, color: textSub, size: 20),
//                         onPressed: isSaving ? null : () => Navigator.pop(dialogCtx),
//                       ),
//                     ],
//                   ),
//                   const SizedBox(height: 18),
//                   const Divider(height: 1),
//                   const SizedBox(height: 16),
// 
                  // Department Name Input
//                   Text(
//                     'Department Name',
//                     style: TextStyle(color: textTitle, fontSize: 13, fontWeight: FontWeight.w600),
//                   ),
//                   const SizedBox(height: 6),
//                   TextField(
//                     controller: nameCtrl,
//                     enabled: !isSaving,
//                     decoration: InputDecoration(
//                       hintText: 'e.g. Quality Control, Finance, R&D',
//                       hintStyle: TextStyle(color: textSub.withValues(alpha: 0.7), fontSize: 13),
//                       prefixIcon: const Icon(Icons.apartment_rounded, color: Color(0xFF7C3AED), size: 19),
//                       filled: true,
//                       fillColor: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF1F5F9),
//                       contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
//                       border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
//                       enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
//                       focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF059669), width: 1.5)),
//                     ),
//                   ),
//                   const SizedBox(height: 16),
// 
                  // Members Header & Quick Select
//                   Row(
//                     children: [
//                       const Icon(Icons.people_alt_rounded, color: Color(0xFF2563EB), size: 18),
//                       const SizedBox(width: 8),
//                       Text(
//                         'Assigned Staff Members',
//                         style: TextStyle(color: textTitle, fontSize: 13, fontWeight: FontWeight.w600),
//                       ),
//                       const SizedBox(width: 8),
//                       Container(
//                         padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
//                         decoration: BoxDecoration(
//                           color: const Color(0xFF2563EB).withValues(alpha: 0.12),
//                           borderRadius: BorderRadius.circular(12),
//                         ),
//                         child: Text(
//                           '${selectedMemberIds.length} Selected',
//                           style: const TextStyle(color: Color(0xFF2563EB), fontSize: 11, fontWeight: FontWeight.bold),
//                         ),
//                       ),
//                       const Spacer(),
//                       if (filteredEmployees.isNotEmpty)
//                         TextButton(
//                           style: TextButton.styleFrom(
//                             padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
//                             minimumSize: Size.zero,
//                             tapTargetSize: MaterialTapTargetSize.shrinkWrap,
//                           ),
//                           onPressed: isSaving
//                               ? null
//                               : () {
//                                   setDialogState(() {
//                                     if (allFilteredSelected) {
//                                       for (var e in filteredEmployees) {
//                                         final eid = int.tryParse(e['employee_id']?.toString() ?? '');
//                                         if (eid != null) selectedMemberIds.remove(eid);
//                                       }
//                                     } else {
//                                       for (var e in filteredEmployees) {
//                                         final eid = int.tryParse(e['employee_id']?.toString() ?? '');
//                                         if (eid != null) selectedMemberIds.add(eid);
//                                       }
//                                     }
//                                   });
//                                 },
//                           child: Text(
//                             allFilteredSelected ? 'Clear All' : 'Select All',
//                             style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF2563EB)),
//                           ),
//                         ),
//                     ],
//                   ),
//                   const SizedBox(height: 8),
// 
                  // Mini Search Bar for Staff
//                   TextField(
//                     controller: searchCtrl,
//                     enabled: !isSaving,
//                     onChanged: (val) => setDialogState(() => filterQuery = val.trim()),
//                     decoration: InputDecoration(
//                       hintText: 'Search staff by name, code or designation...',
//                       hintStyle: TextStyle(color: textSub.withValues(alpha: 0.6), fontSize: 12),
//                       prefixIcon: Icon(Icons.search_rounded, color: textSub, size: 18),
//                       isDense: true,
//                       filled: true,
//                       fillColor: isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8FAFC),
//                       contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
//                       border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: cardBorder)),
//                       enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: cardBorder)),
//                       focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.2)),
//                     ),
//                   ),
//                   const SizedBox(height: 8),
// 
                  // Scrollable Member Checklist
//                   Flexible(
//                     child: Container(
//                       constraints: const BoxConstraints(maxHeight: 250, minHeight: 120),
//                       decoration: BoxDecoration(
//                         color: listBg,
//                         borderRadius: BorderRadius.circular(12),
//                         border: Border.all(color: cardBorder),
//                       ),
//                       child: _employees.isEmpty
//                           ? Center(
//                               child: Padding(
//                                 padding: const EdgeInsets.all(16.0),
//                                 child: Text('No active employees found in system.\nAdd employees in HR Management first.',
//                                     textAlign: TextAlign.center,
//                                     style: TextStyle(color: textSub, fontSize: 12)),
//                               ),
//                             )
//                           : filteredEmployees.isEmpty
//                               ? Center(
//                                   child: Padding(
//                                     padding: const EdgeInsets.all(16.0),
//                                     child: Text('No employees match "$filterQuery"',
//                                         style: TextStyle(color: textSub, fontSize: 12)),
//                                   ),
//                                 )
//                               : ListView.separated(
//                                   shrinkWrap: true,
//                                   padding: const EdgeInsets.symmetric(vertical: 4),
//                                   itemCount: filteredEmployees.length,
//                                   separatorBuilder: (_, __) => Divider(height: 1, color: cardBorder.withValues(alpha: 0.4)),
//                                   itemBuilder: (context, idx) {
//                                     final emp = filteredEmployees[idx];
//                                     final empId = int.tryParse(emp['employee_id']?.toString() ?? '') ?? 0;
//                                     final isSelected = selectedMemberIds.contains(empId);
//                                     final empDeptName = (emp['department_name'] ?? '').toString().trim();
//                                     final isCurrentlyInThisDept = isEditing &&
//                                         ((targetDeptId != null && int.tryParse(emp['department_id']?.toString() ?? '') == targetDeptId) ||
//                                             (targetDeptName.isNotEmpty && empDeptName.toLowerCase() == targetDeptName));
// 
//                                     return InkWell(
//                                       borderRadius: BorderRadius.circular(8),
//                                       onTap: isSaving
//                                           ? null
//                                           : () {
//                                               setDialogState(() {
//                                                 if (isSelected) {
//                                                   selectedMemberIds.remove(empId);
//                                                 } else {
//                                                   selectedMemberIds.add(empId);
//                                                 }
//                                               });
//                                             },
//                                       child: Padding(
//                                         padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
//                                         child: Row(
//                                           children: [
                                            // Avatar
//                                             CircleAvatar(
//                                               radius: 16,
//                                               backgroundColor: isSelected
//                                                   ? const Color(0xFF059669).withValues(alpha: 0.18)
//                                                   : const Color(0xFF64748B).withValues(alpha: 0.12),
//                                               child: Text(
//                                                 (emp['full_name'] != null && emp['full_name'].toString().isNotEmpty)
//                                                     ? emp['full_name'].toString()[0].toUpperCase()
//                                                     : 'E',
//                                                 style: TextStyle(
//                                                   color: isSelected ? const Color(0xFF059669) : textSub,
//                                                   fontWeight: FontWeight.bold,
//                                                   fontSize: 12,
//                                                 ),
//                                               ),
//                                             ),
//                                             const SizedBox(width: 10),
                                            // Name & designation
//                                             Expanded(
//                                               child: Column(
//                                                 crossAxisAlignment: CrossAxisAlignment.start,
//                                                 children: [
//                                                   Text(
//                                                     emp['full_name'] ?? 'Staff',
//                                                     style: TextStyle(
//                                                       color: textTitle,
//                                                       fontSize: 13,
//                                                       fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
//                                                     ),
//                                                   ),
//                                                   const SizedBox(height: 2),
//                                                   Row(
//                                                     children: [
//                                                       Text(
//                                                         '${emp['emp_code'] ?? 'EMP'} • ${emp['designation'] ?? 'Staff'}',
//                                                         style: TextStyle(color: textSub, fontSize: 11),
//                                                       ),
//                                                       if (empDeptName.isNotEmpty) ...[
//                                                         const SizedBox(width: 6),
//                                                         Container(
//                                                           padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
//                                                           decoration: BoxDecoration(
//                                                             color: isCurrentlyInThisDept
//                                                                 ? const Color(0xFF059669).withValues(alpha: 0.12)
//                                                                 : Colors.amber.withValues(alpha: 0.15),
//                                                             borderRadius: BorderRadius.circular(4),
//                                                           ),
//                                                           child: Text(
//                                                             isCurrentlyInThisDept ? 'This Dept' : empDeptName,
//                                                             style: TextStyle(
//                                                               color: isCurrentlyInThisDept ? const Color(0xFF059669) : Colors.amber.shade800,
//                                                               fontSize: 9.5,
//                                                               fontWeight: FontWeight.bold,
//                                                             ),
//                                                           ),
//                                                         ),
//                                                       ],
//                                                     ],
//                                                   ),
//                                                 ],
//                                               ),
//                                             ),
                                            // Checkbox
//                                             Checkbox(
//                                               value: isSelected,
//                                               activeColor: const Color(0xFF059669),
//                                               shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
//                                               onChanged: isSaving
//                                                   ? null
//                                                   : (val) {
//                                                       setDialogState(() {
//                                                         if (val == true) {
//                                                           selectedMemberIds.add(empId);
//                                                         } else {
//                                                           selectedMemberIds.remove(empId);
//                                                         }
//                                                       });
//                                                     },
//                                             ),
//                                           ],
//                                         ),
//                                       ),
//                                     );
//                                   },
//                                 ),
//                     ),
//                   ),
//                   const SizedBox(height: 18),
// 
                  // Dialog Footer Buttons
//                   Row(
//                     mainAxisAlignment: MainAxisAlignment.end,
//                     children: [
//                       OutlinedButton(
//                         style: OutlinedButton.styleFrom(
//                           foregroundColor: textSub,
//                           side: BorderSide(color: cardBorder),
//                           shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
//                           padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
//                         ),
//                         onPressed: isSaving ? null : () => Navigator.pop(dialogCtx),
//                         child: const Text('Cancel'),
//                       ),
//                       const SizedBox(width: 10),
//                       ElevatedButton(
//                         style: ElevatedButton.styleFrom(
//                           backgroundColor: const Color(0xFF059669),
//                           foregroundColor: Colors.white,
//                           shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
//                           padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
//                         ),
//                         onPressed: isSaving
//                             ? null
//                             : () async {
//                                 final name = nameCtrl.text.trim();
//                                 if (name.isEmpty) {
//                                   ScaffoldMessenger.of(context).showSnackBar(
//                                     const SnackBar(content: Text('Please enter a department name'), backgroundColor: Colors.orangeAccent),
//                                   );
//                                   return;
//                                 }
// 
//                                 setDialogState(() => isSaving = true);
// 
//                                 if (isEditing) {
//                                   final deptId = deptToEdit['department_id'];
//                                   try {
//                                     final res = await ApiClient.put(
//                                       Uri.parse('$_apiHost/api/hr/departments/$deptId'),
//                                       headers: {'Content-Type': 'application/json'},
//                                       body: jsonEncode({
//                                         'name': name,
//                                         'member_ids': selectedMemberIds.toList(),
//                                       }),
//                                     );
// 
//                                     if (res.statusCode == 200) {
                                      // Update in-memory employee list
//                                       for (var e in _employees) {
//                                         final eid = int.tryParse(e['employee_id']?.toString() ?? '');
//                                         if (eid != null) {
//                                           if (selectedMemberIds.contains(eid)) {
//                                             e['department_id'] = deptId;
//                                             e['department_name'] = name;
//                                           } else if (e['department_id']?.toString() == deptId.toString() ||
//                                               e['department_name'] == deptToEdit['name']) {
//                                             e['department_id'] = null;
//                                             e['department_name'] = null;
//                                           }
//                                         }
//                                       }
// 
//                                       deptToEdit['name'] = name;
//                                       deptToEdit['member_count'] = selectedMemberIds.length;
//                                       setParentModalState(() {});
//                                       if (mounted) setState(() {});
// 
//                                       Navigator.pop(dialogCtx);
//                                       _fetchLiveStats(); // background re-sync
// 
//                                       ScaffoldMessenger.of(context).showSnackBar(
//                                         SnackBar(
//                                           content: Text('Department "$name" and ${selectedMemberIds.length} members updated!'),
//                                           backgroundColor: const Color(0xFF059669),
//                                         ),
//                                       );
//                                     } else {
//                                       setDialogState(() => isSaving = false);
//                                       final err = jsonDecode(res.body)['message'] ?? 'Failed to update department';
//                                       ScaffoldMessenger.of(context).showSnackBar(
//                                         SnackBar(content: Text('Database Error: $err'), backgroundColor: Colors.redAccent),
//                                       );
//                                     }
//                                   } catch (_) {
//                                     setDialogState(() => isSaving = false);
//                                     ScaffoldMessenger.of(context).showSnackBar(
//                                       const SnackBar(content: Text('⚠️ Backend Server ya MySQL band hai! Please check connection.'), backgroundColor: Colors.redAccent),
//                                     );
//                                   }
//                                 } else {
                                  // Create New Department
//                                   try {
//                                     final res = await ApiClient.post(
//                                       Uri.parse('$_apiHost/api/hr/departments'),
//                                       headers: {'Content-Type': 'application/json'},
//                                       body: jsonEncode({
//                                         'name': name,
//                                         'member_ids': selectedMemberIds.toList(),
//                                       }),
//                                     );
// 
//                                     if (res.statusCode == 201) {
//                                       final data = jsonDecode(res.body)['data'];
//                                       final newDeptId = data['department_id'];
// 
//                                       for (var e in _employees) {
//                                         final eid = int.tryParse(e['employee_id']?.toString() ?? '');
//                                         if (eid != null && selectedMemberIds.contains(eid)) {
//                                           e['department_id'] = newDeptId;
//                                           e['department_name'] = name;
//                                         }
//                                       }
// 
//                                       setParentModalState(() => _departments.add(data));
//                                       if (mounted) setState(() {});
// 
//                                       Navigator.pop(dialogCtx);
//                                       _fetchLiveStats(); // background re-sync
// 
//                                       ScaffoldMessenger.of(context).showSnackBar(
//                                         SnackBar(
//                                           content: Text('Department "$name" created with ${selectedMemberIds.length} members!'),
//                                           backgroundColor: const Color(0xFF059669),
//                                         ),
//                                       );
//                                     } else {
//                                       setDialogState(() => isSaving = false);
//                                       final err = jsonDecode(res.body)['message'] ?? 'Failed to create department';
//                                       ScaffoldMessenger.of(context).showSnackBar(
//                                         SnackBar(content: Text('Database Error: $err'), backgroundColor: Colors.redAccent),
//                                       );
//                                     }
//                                   } catch (_) {
//                                     setDialogState(() => isSaving = false);
//                                     ScaffoldMessenger.of(context).showSnackBar(
//                                       const SnackBar(content: Text('⚠️ Backend Server ya MySQL band hai! Please check connection.'), backgroundColor: Colors.redAccent),
//                                     );
//                                   }
//                                 }
//                               },
//                         child: isSaving
//                             ? const SizedBox(
//                                 width: 16,
//                                 height: 16,
//                                 child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
//                               )
//                             : Text(isEditing ? 'Save Changes' : 'Create Department'),
//                       ),
//                     ],
//                   ),
//                 ],
//               ),
//             ),
//           );
//         },
//       ),
//     );
//   }

  // Deactivate / Reactivate Department Confirmation
//   void _confirmDeleteDept(Map<String, dynamic> dept, StateSetter setParentModalState) {
//     if (!_hasPermission('hr_manage_departments')) return;
//     final isActive = dept['is_active'] == null || dept['is_active'] == 1 || dept['is_active'] == true;
//     final actionLabel = isActive ? 'Deactivate' : 'Reactivate';
//     showDialog(
//       context: context,
//       builder: (ctx) => AlertDialog(
//         title: Text('$actionLabel Department?'),
//         content: Text(
//           isActive
//               ? 'Deactivate "${dept['name']}"? It can be reactivated anytime.'
//               : 'Reactivate "${dept['name']}"?',
//         ),
//         actions: [
//           TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
//           ElevatedButton(
//             style: ElevatedButton.styleFrom(
//               backgroundColor: isActive ? const Color(0xFFD97706) : const Color(0xFF059669),
//               foregroundColor: Colors.white,
//             ),
//             onPressed: () async {
//               try {
//                 final res = await ApiClient.delete(Uri.parse('$_apiHost/api/hr/departments/${dept['department_id']}'));
//                 if (res.statusCode == 200) {
//                   setParentModalState(() {
//                     dept['is_active'] = isActive ? 0 : 1;
//                   });
//                   if (mounted) setState(() {});
//                   Navigator.pop(ctx);
//                   ScaffoldMessenger.of(context).showSnackBar(
//                     SnackBar(
//                       content: Text('Department "${dept['name']}" ${isActive ? 'deactivated' : 'reactivated'}.'),
//                       backgroundColor: isActive ? const Color(0xFFD97706) : const Color(0xFF059669),
//                     ),
//                   );
//                 } else {
//                   final err = jsonDecode(res.body)['message'] ?? 'Failed to update status';
//                   Navigator.pop(ctx);
//                   ScaffoldMessenger.of(context).showSnackBar(
//                     SnackBar(content: Text(err), backgroundColor: Colors.orangeAccent),
//                   );
//                 }
//               } catch (_) {
//                 Navigator.pop(ctx);
//               }
//             },
//             child: Text(actionLabel),
//           ),
//         ],
//       ),
//     );
//   }

  // 🪟 REAL FROSTED GLASS KPI CARD (Blur + Translucent)
  Widget _buildGlassKpiCard(
      String label,
      String value,
      IconData icon,
      Color color,
      String subtext,
      Color bg,
      Color border,
      Color textTitle,
      Color textSub,
      bool isDark,
      ) {
    return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: border, width: 1),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0D000000),
                blurRadius: 3,
                offset: Offset(0, 1),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(label, style: TextStyle(color: textSub, fontSize: 13, fontWeight: FontWeight.w600)),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, color: color, size: 20),
                  ),
                ],
              ),
              Text(value, style: TextStyle(color: textTitle, fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
              Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 6),
                  Text(subtext, style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w600)),
                ],
              ),
            ],
          ),
    );
  }
  Future<void> _handlePendingApprovalAction(Map<String, dynamic> item, bool approve) async {
    final kind = (item['kind'] ?? 'access').toString();
    final id = item['id'];
    final status = kind == 'leave'
        ? (approve ? 'APPROVED' : 'REJECTED')
        : (approve ? 'Approved' : 'Rejected');
    final url = kind == 'leave'
        ? '$_apiHost/api/hr/leaves/$id/status'
        : '$_apiHost/api/hr/access-requests/$id/status';

    setState(() {
      _pendingApprovals.removeWhere((e) => e is Map && e['kind'] == kind && e['id'] == id);
    });

    try {
      final res = await ApiClient.put(
        Uri.parse(url),
        body: jsonEncode({
          'status': status,
          if (kind == 'leave' && _sessionUserId != null) 'approved_by': _sessionUserId,
        }),
      );
      _fetchNotifications();
      _fetchLiveStats();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              res.statusCode == 200
                  ? '${item['name'] ?? 'Request'} ${status.toLowerCase()}'
                  : 'Failed to update request',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {}
  }

  // 📋 PANEL 1: PENDING APPROVALS (LEAVES & MODULE ACCESS)
  Widget _buildPendingApprovalsPanel(Color bg, Color border, Color textTitle, Color textSub, bool isDark) {
    final visible = _pendingApprovals.take(4).toList();
    final softBg = isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF3F4F1);

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: border),
        boxShadow: const [
          BoxShadow(color: Color(0x0D000000), blurRadius: 4, offset: Offset(0, 1)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Pending approvals', style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text('Leaves and module access', style: TextStyle(color: textSub, fontSize: 12.5)),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFDCF58A),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${_pendingApprovals.length} new',
                  style: const TextStyle(color: Color(0xFF101714), fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (visible.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 28),
              decoration: BoxDecoration(
                color: softBg,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                children: [
                  Icon(Icons.check_circle_outline_rounded, size: 28, color: textSub),
                  const SizedBox(height: 8),
                  Text(
                    'All caught up! No pending approvals.',
                    style: TextStyle(color: textSub, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            )
          else
            Column(
              children: [
                for (int i = 0; i < visible.length; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  _buildPendingApprovalRow(
                    Map<String, dynamic>.from(visible[i] as Map),
                    softBg,
                    textTitle,
                    textSub,
                    isDark,
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildPendingApprovalRow(
    Map<String, dynamic> item,
    Color softBg,
    Color textTitle,
    Color textSub,
    bool isDark,
  ) {
    final name = (item['name'] ?? 'Staff').toString().trim();
    final initial = name.isNotEmpty ? name[0].toUpperCase() : 'S';
    final subtitle = (item['subtitle'] ?? '').toString();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: softBg,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: const BoxDecoration(
              color: Color(0xFFDFF3EA),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text(
              initial,
              style: const TextStyle(color: Color(0xFF0F766E), fontWeight: FontWeight.w700, fontSize: 14),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: textTitle, fontSize: 14, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: textSub, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () => _handlePendingApprovalAction(item, false),
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: isDark ? Colors.white10 : Colors.white,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.close_rounded, size: 17, color: Color(0xFFE5483B)),
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () => _handlePendingApprovalAction(item, true),
            child: Container(
              width: 34,
              height: 34,
              decoration: const BoxDecoration(
                color: Color(0xFF0F9D58),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.check_rounded, size: 18, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  // ⚡ PANEL 2: QUICK ACTIONS (2x2 GRID)
  Widget _buildQuickOperationsPanel(Color bg, Color border, Color textTitle, Color textSub, bool isDark) {
    final softBg = isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF3F4F1);

    Widget quickTile({
      required String title,
      required IconData icon,
      required VoidCallback onTap,
    }) {
      bool isHovered = false;
      return StatefulBuilder(
        builder: (context, setTileState) {
          final tileBg = isHovered ? const Color(0xFFDCF58A) : softBg;
          final fg = isHovered ? const Color(0xFF101714) : textTitle;
          return MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setTileState(() => isHovered = true),
            onExit: (_) => setTileState(() => isHovered = false),
            child: GestureDetector(
              onTap: onTap,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: tileBg,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: isHovered ? const Color(0xFF101714).withValues(alpha: 0.25) : Colors.transparent,
                    width: 1.5,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: isHovered
                            ? Colors.white
                            : (isDark ? Colors.white10 : Colors.white),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(icon, size: 19, color: fg),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: fg, fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: border),
        boxShadow: const [
          BoxShadow(color: Color(0x0D000000), blurRadius: 4, offset: Offset(0, 1)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Quick actions', style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text('Jump straight in', style: TextStyle(color: textSub, fontSize: 12.5)),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: quickTile(
                  title: 'Add employee',
                  icon: Icons.person_add_alt_1_outlined,
                  onTap: () {
                    if (_hasPermission('hr_manage_staff')) {
                      _pushInWorkspace(
                        EmployeeOnboardingScreen(
                          departments: _departments,
                          onEmployeeAdded: _fetchLiveStats,
                        ),
                      );
                    } else {
                      _pushInWorkspace(const AccessDeniedScreen(moduleTitle: 'Onboard Employee'));
                    }
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: quickTile(
                  title: 'Upload biometric',
                  icon: Icons.upload_rounded,
                  onTap: () {
                    if (_hasPermission('attendance_import_excel')) {
                      _pushInWorkspace(const BiometricImportScreen());
                    } else {
                      _pushInWorkspace(const AccessDeniedScreen(moduleTitle: 'Biometric Attendance Upload'));
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: quickTile(
                  title: 'Approve leaves',
                  icon: Icons.calendar_today_outlined,
                  onTap: () {
                    if (_hasPermission('leaves_approve')) {
                      _pushInWorkspace(const LeaveManagementScreen());
                    } else {
                      _pushInWorkspace(const AccessDeniedScreen(moduleTitle: 'Staff Leave Approvals'));
                    }
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: quickTile(
                  title: 'New project',
                  icon: Icons.check_box_outlined,
                  onTap: () {
                    if (_hasPermission('projects_create')) {
                      _pushInWorkspace(
                        ProjectEditScreen(
                          onProjectUpdated: _fetchLiveStats,
                        ),
                      );
                    } else {
                      _pushInWorkspace(const AccessDeniedScreen(moduleTitle: 'Create Deliverable Project'));
                    }
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
// 
//   Widget _buildShortcutTile({
//     required String title,
//     required String subtitle,
//     required IconData icon,
//     required Color color,
//     required bool isDark,
//     required Color textTitle,
//     required Color textSub,
//     required VoidCallback onTap,
//   }) {
//     return InkWell(
//       borderRadius: BorderRadius.circular(12),
//       onTap: onTap,
//       child: Container(
//         padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
//         decoration: BoxDecoration(
//           color: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC),
//           borderRadius: BorderRadius.circular(12),
//           border: Border.all(color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06)),
//         ),
//         child: Row(
//           children: [
//             Container(
//               padding: const EdgeInsets.all(8),
//               decoration: BoxDecoration(
//                 color: color.withValues(alpha: 0.15),
//                 borderRadius: BorderRadius.circular(8),
//               ),
//               child: Icon(icon, color: color, size: 18),
//             ),
//             const SizedBox(width: 12),
//             Expanded(
//               child: Column(
//                 crossAxisAlignment: CrossAxisAlignment.start,
//                 children: [
//                   Text(title, style: TextStyle(color: textTitle, fontSize: 13.5, fontWeight: FontWeight.bold)),
//                   Text(subtitle, style: TextStyle(color: textSub, fontSize: 11.5)),
//                 ],
//               ),
//             ),
//             Icon(Icons.chevron_right, color: textSub, size: 18),
//           ],
//         ),
//       ),
//     );
//   }

  // ================= 5. LUXURY HR & TEAM PERFORMANCE (IMAGE 2 STYLE) =================
  // ================= 📱 MOBILE HR HUB (AURORA GLASS) =================
  Widget _buildMobileProjectsHub() {
    final isDark = ThemeController.isDarkMode.value;
    final tiles = <Widget>[];

    if (_hasPermission('tasks_view')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'Projects',
          subtitle: 'Projects & Kanban boards',
          icon: Icons.view_kanban_outlined,
          color: MobilePalette.sky,
          onTap: () => _pushInWorkspace(
            const ProjectTasksScreen(
              key: ValueKey('project_tasks_projects_view'),
              initialTopView: 0,
            ),
          ),
        ),
      );
    }
    if (_hasPermission('tasks_view') ||
        _hasPermission('tasks_view_all_general') ||
        _hasPermission('tasks_create_assign')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'General Tasks',
          subtitle: 'Assigned standalone tasks',
          icon: Icons.list_alt_rounded,
          color: const Color(0xFF0284C7),
          onTap: () => _pushInWorkspace(
            const ProjectTasksScreen(
              key: ValueKey('project_tasks_general_view'),
              initialTopView: 1,
            ),
          ),
        ),
      );
    }
    if (widget.role != 'Super Admin' && _hasPermission('tasks_create_self')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'Personal Tasks',
          subtitle: 'My private tasks',
          icon: Icons.checklist_rounded,
          color: const Color(0xFF059669),
          onTap: () => _pushInWorkspace(
            const ProjectTasksScreen(
              key: ValueKey('project_tasks_personal_view'),
              initialTopView: 2,
            ),
          ),
        ),
      );
    }
    if (_hasPermission('tasks_review') || _hasPermission('tasks_approve')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'Task Review',
          subtitle: 'Review & approve tasks',
          icon: Icons.fact_check_outlined,
          color: const Color(0xFF7C3AED),
          onTap: () => _pushInWorkspace(
            TaskReviewScreen(onReviewChanged: _fetchNotifications),
          ),
        ),
      );
    }
    if (_hasPermission('employee_report')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'Employee Report',
          subtitle: 'Attendance, leaves, tasks & projects',
          icon: Icons.assessment_outlined,
          color: const Color(0xFF0F6F68),
          onTap: () => _pushInWorkspace(const EmployeeReportScreen()),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (tiles.isEmpty) {
            return MobileGlassCard(
              isDark: isDark,
              radius: 20,
              padding: const EdgeInsets.all(18),
              child: Text(
                'No project modules are enabled for your role yet.',
                style: TextStyle(color: MobilePalette.body(isDark), fontSize: 12),
              ),
            );
          }
          final isWide = constraints.maxWidth >= 560;
          final isNarrow = constraints.maxWidth < 330;
          return GridView.count(
            crossAxisCount: isWide ? 3 : 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: isWide ? 1.35 : (isNarrow ? 1.05 : 1.24),
            children: tiles,
          );
        },
      ),
    );
  }

  Widget _buildMobileHrHub() {
    final isDark = ThemeController.isDarkMode.value;
    final textTitle = MobilePalette.title(isDark);
    final textSub = MobilePalette.body(isDark);

    final tiles = <Widget>[];

    if (_hasPermission('hr_manage_departments')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'Departments',
          subtitle: 'Units & hierarchy',
          icon: Icons.account_tree_outlined,
          color: const Color(0xFF8B5CF6),
          onTap: () => _pushInWorkspace(const DepartmentsScreen()),
        ),
      );
    }


    if (_hasPermission('hr_view_directory')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'Employee Directory',
          subtitle: '${_employees.length} staff enrolled',
          icon: Icons.badge_outlined,
          color: MobilePalette.blue,
          onTap: () => _pushInWorkspace(const EmployeeManagementScreen()).then((_) => _fetchLiveStats()),
        ),
      );
    }




    if (_hasPermission('attendance_view_logs') ||
        _hasPermission('attendance_import_excel')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'Biometric Logs',
          subtitle: 'Daily machine punches',
          icon: Icons.fingerprint_rounded,
          color: MobilePalette.emerald,
          onTap: () => _pushInWorkspace(const AttendanceScreen()),
        ),
      );
    }
    if (_hasPermission('leaves_apply') || _hasPermission('leaves_approve')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'Staff Leaves',
          subtitle: 'Apply & approvals',
          icon: Icons.event_busy_rounded,
          color: MobilePalette.amber,
          onTap: () => _pushInWorkspace(const LeaveManagementScreen()),
        ),
      );
    }

    if (_hasPermission('attendance_settings_manage') || _hasPermission('attendance_override')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'Attendance Setting',
          subtitle: 'Rules & cutoffs',
          icon: Icons.tune_rounded,
          color: MobilePalette.sky,
          onTap: () => _pushInWorkspace(const AttendanceSettingsScreen()),
        ),
      );
    }

    if (_hasPermission('salary_components_manage') ||
        _hasPermission('salary_calc_edit') ||
        _hasPermission('finance_view_reports')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'Salary Components',
          subtitle: 'Earnings & deductions',
          icon: Icons.tune_outlined,
          color: const Color(0xFF6366F1),
          onTap: () => _pushInWorkspace(const SalaryComponentsScreen()),
        ),
      );
    }

    if (_hasPermission('salary_templates_manage') ||
        _hasPermission('salary_manage_increment') ||
        _hasPermission('hr_manage_staff')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'Salary Templates',
          subtitle: 'Templates & members',
          icon: Icons.layers_outlined,
          color: const Color(0xFF0EA5E9),
          onTap: () => _pushInWorkspace(const SalaryTemplatesScreen()),
        ),
      );
    }



    if (_hasPermission('salary_manage_increment')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'Salary Increment',
          subtitle: 'Hike & appraisals',
          icon: Icons.trending_up_rounded,
          color: MobilePalette.violet,
          onTap: () => _pushInWorkspace(const SalaryIncrementScreen()),
        ),
      );
    }



    if (_hasPermission('salary_calc_view')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'Salary Calculation',
          subtitle: 'Calculate monthly runs',
          icon: Icons.calculate_outlined,
          color: MobilePalette.emerald,
          onTap: () => _pushInWorkspace(const PayrollProcessingScreen()),
        ),
      );
    }
    if (_hasPermission('payroll_approval_view')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'Payroll Approval',
          subtitle: 'Review & approve runs',
          icon: Icons.verified_outlined,
          color: const Color(0xFF0F766E),
          onTap: () => _pushInWorkspace(const PayrollApprovalScreen()),
        ),
      );
    }
    if (_hasPermission('salary_payment_view')) {
      tiles.add(
        _buildMobileHrTile(
          isDark: isDark,
          title: 'Salary Payments',
          subtitle: 'Disburse & payment status',
          icon: Icons.payments_outlined,
          color: const Color(0xFF059669),
          onTap: () => _pushInWorkspace(const SalaryPaymentsScreen()),
        ),
      );
    }


    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Team Performance',
                      style: TextStyle(
                        color: textTitle,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.35,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Roster, biometric logs & appraisals in one place',
                      style: TextStyle(
                        color: textSub,
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              MobileLivePill(label: 'LIVE', isDark: isDark),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Appraisal hero
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: MobileGlassCard(
            isDark: isDark,
            gradient: MobilePalette.heroGradient(isDark),
            radius: 20,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
            border: Border.all(
              color: MobilePalette.border(isDark),
            ),
            boxShadow: MobilePalette.softShadow(isDark),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Appraisal Index',
                            style: TextStyle(
                              color: textTitle,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Rolling 30-day workforce score',
                            style: TextStyle(
                              color: textSub,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: MobilePalette.emerald.withValues(
                          alpha: isDark ? 0.16 : 0.10,
                        ),
                        borderRadius: BorderRadius.circular(30),
                      ),
                      child: Text(
                        'Top 5%',
                        style: TextStyle(
                          color: isDark
                              ? MobilePalette.mint
                              : MobilePalette.emeraldDeep,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                AnimatedDonutChart(
                  centerTitle: _hasPerformanceData ? '${_appraisalIndex.toStringAsFixed(1)}%' : '0%',
                  centerSubtitle: 'Appraisal Index',
                  size: 152,
                  strokeWidth: 19,
                  segments: [
                    ChartSegment(
                      label: 'Attendance',
                      value: _hasPerformanceData ? (_attendanceRate > 0 ? _attendanceRate : 1.0) : 33.3,
                      color: const Color(0xFF22C55E),
                    ),
                    ChartSegment(
                      label: 'Tasks',
                      value: _hasPerformanceData ? (_taskRate > 0 ? _taskRate : 1.0) : 33.3,
                      color: const Color(0xFF0284C7),
                    ),
                    ChartSegment(
                      label: 'Quality',
                      value: _hasPerformanceData ? (_qualityRate > 0 ? _qualityRate : 1.0) : 33.3,
                      color: const Color(0xFFF59E0B),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: MobileMetricPill(
                        icon: Icons.people_alt_rounded,
                        label: 'TEAM',
                        value: '${_employees.length}',
                        color: MobilePalette.blue,
                        isDark: isDark,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: MobileMetricPill(
                        icon: Icons.apartment_rounded,
                        label: 'DEPTS',
                        value: '${_departments.length}',
                        color: MobilePalette.violet,
                        isDark: isDark,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: MobileMetricPill(
                        icon: Icons.fingerprint_rounded,
                        label: 'ON-TIME',
                        value: '${_attendanceRate.toStringAsFixed(0)}%',
                        color: MobilePalette.emerald,
                        isDark: isDark,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 22),

        // HR operations
        MobileSectionHeader(
          title: 'HR Operations',
          subtitle: 'One tap to every people workflow',
          isDark: isDark,
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (tiles.isEmpty) {
                return MobileGlassCard(
                  isDark: isDark,
                  radius: 20,
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    'No HR modules are enabled for your role yet.',
                    style: TextStyle(color: textSub, fontSize: 12),
                  ),
                );
              }
              final isWide = constraints.maxWidth >= 560;
              final isNarrow = constraints.maxWidth < 330;
              return GridView.count(
                crossAxisCount: isWide ? 3 : 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: isWide ? 1.35 : (isNarrow ? 1.05 : 1.24),
                children: tiles,
              );
            },
          ),
        ),
        const SizedBox(height: 22),

        // Team spotlight
        // if (_hasPermission('hr_view_directory')) ...[
        //   MobileSectionHeader(
        //     title: 'Team Members',
        //     subtitle: _employees.isEmpty
        //         ? 'Add your first employee'
        //         : '${_employees.length} people in your plant',
        //     actionLabel: 'See all',
        //     onAction: () => Navigator.push(
        //       context,
        //       MaterialPageRoute(
        //         builder: (_) => const EmployeeManagementScreen(),
        //       ),
        //     ).then((_) => _fetchLiveStats()),
        //     isDark: isDark,
        //   ),
        //   const SizedBox(height: 10),
        //   _buildMobileTeamStories(isDark),
        //   const SizedBox(height: 8),
        //   _buildMobileTeamSpotlight(isDark),
        //   const SizedBox(height: 24),
        // ],
      ],
    );
  }

  Widget _buildMobileHrTile({
    required bool isDark,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return MobileGlassCard(
      isDark: isDark,
      radius: 18,
      padding: const EdgeInsets.all(13),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              MobileGradientIcon(
                icon: icon,
                color: color,
                isDark: isDark,
                size: 36,
                iconSize: 17,
              ),
              const Spacer(),
              Icon(
                Icons.arrow_outward_rounded,
                size: 14,
                color: MobilePalette.faint(isDark),
              ),
            ],
          ),
          const Spacer(),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: MobilePalette.title(isDark),
              fontSize: 13,
              fontWeight: FontWeight.w700,
              height: 1.2,
              letterSpacing: -0.15,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: MobilePalette.body(isDark),
              fontSize: 10,
              fontWeight: FontWeight.w400,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHRHub() {
    final isDark = ThemeController.isDarkMode.value;
    // Solid background taaki leaves text ke beech na aayin
    final cardBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? Colors.white.withValues(alpha: 0.6) : const Color(0xFF64748B);
    final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. TOP HEADER + ZERO-OVERFLOW SCROLLABLE ACTIONS
        Text(
          'Team Performance',
          style: TextStyle(color: textTitle, fontSize: 20, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 3),
        Text(
          'Workforce roster, biometric machine records & appraisals',
          style: TextStyle(color: textSub, fontSize: 12),
        ),
        const SizedBox(height: 14),




        // 2. HERO DONUT RING CARD (Exact Image 2 Vibe)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: cardBorder),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.04),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Center(
            child: AnimatedDonutChart(
              centerTitle: _hasPerformanceData ? '${_appraisalIndex.toStringAsFixed(1)}%' : '0%',
              centerSubtitle: 'Appraisal Index',
              size: 190,
              strokeWidth: 24,
              // Real-time dynamic segments: Attendance, Tasks, Quality!
              segments: [
                ChartSegment(
                  label: 'Attendance (${_attendanceRate.toStringAsFixed(0)}%)',
                  value: _hasPerformanceData ? (_attendanceRate > 0 ? _attendanceRate : 1.0) : 33.3,
                  color: const Color(0xFF22C55E),
                ),
                ChartSegment(
                  label: 'Tasks (${_taskRate.toStringAsFixed(0)}%)',
                  value: _hasPerformanceData ? (_taskRate > 0 ? _taskRate : 1.0) : 33.3,
                  color: const Color(0xFF0284C7),
                ),
                ChartSegment(
                  label: 'Quality (${_qualityRate.toStringAsFixed(0)}%)',
                  value: _hasPerformanceData ? (_qualityRate > 0 ? _qualityRate : 1.0) : 33.3,
                  color: const Color(0xFFF59E0B),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),

        // 3. SECTION TITLE: "Performance Breakdown"
        Text(
          'Performance Breakdown',
          style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 14),

        // 4. INDIVIDUAL BREAKDOWN CARDS (Side-by-Side 3 Compact Cards)
        LayoutBuilder(
          builder: (context, constraints) {
            final isDesktop = constraints.maxWidth > 850;
            return isDesktop
                ? Row(
              children: [
                // Card 1: Attendance
                Expanded(
                  child: _buildBreakdownCard(
                    icon: Icons.fingerprint_rounded,
                    title: 'Attendance & Punctuality',
                    subtitle: _hasPerformanceData ? '${_attendanceRate.toStringAsFixed(0)}% on-time shift record' : 'No biometric check-in data yet',
                    percentText: '${_attendanceRate.toStringAsFixed(0)}%',
                    trendText: _attendanceRate >= 90 ? '+2.4%' : (_attendanceRate > 0 ? 'Normal' : '0%'),
                    progressValue: (_attendanceRate / 100.0).clamp(0.0, 1.0),
                    progressColor: const Color(0xFF22C55E),
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textTitle: textTitle,
                    textSub: textSub,
                    isDark: isDark,
                  ),
                ),
                const SizedBox(width: 14),

                // Card 2: Tasks
                Expanded(
                  child: _buildBreakdownCard(
                    icon: Icons.assignment_turned_in_rounded,
                    title: 'Production Tasks Done',
                    subtitle: _hasPerformanceData ? '${_taskRate.toStringAsFixed(0)}% work orders completed' : 'No tasks assigned yet',
                    percentText: '${_taskRate.toStringAsFixed(0)}%',
                    trendText: _taskRate >= 80 ? '+3.1%' : (_taskRate > 0 ? 'Active' : '0%'),
                    progressValue: (_taskRate / 100.0).clamp(0.0, 1.0),
                    progressColor: const Color(0xFF0284C7),
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textTitle: textTitle,
                    textSub: textSub,
                    isDark: isDark,
                  ),
                ),
                const SizedBox(width: 14),

                // Card 3: Quality
                Expanded(
                  child: _buildBreakdownCard(
                    icon: Icons.verified_user_rounded,
                    title: 'Quality & Zero Defects',
                    subtitle: _hasPerformanceData ? '${_qualityRate.toStringAsFixed(0)}% defect-free QA output' : 'Ready for inspection logs',
                    percentText: '${_qualityRate.toStringAsFixed(0)}%',
                    trendText: _qualityRate >= 90 ? '+1.5%' : (_qualityRate > 0 ? 'Good' : '0%'),
                    progressValue: (_qualityRate / 100.0).clamp(0.0, 1.0),
                    progressColor: const Color(0xFFF59E0B),
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textTitle: textTitle,
                    textSub: textSub,
                    isDark: isDark,
                  ),
                ),
              ],
            )
                : Column(
              children: [
                _buildBreakdownCard(
                  icon: Icons.fingerprint_rounded,
                  title: 'Attendance & Punctuality',
                  subtitle: _hasPerformanceData ? '${_attendanceRate.toStringAsFixed(0)}% on-time shift record' : 'No biometric check-in data yet',
                  percentText: '${_attendanceRate.toStringAsFixed(0)}%',
                  trendText: _attendanceRate >= 90 ? '+2.4%' : (_attendanceRate > 0 ? 'Normal' : '0%'),
                  progressValue: (_attendanceRate / 100.0).clamp(0.0, 1.0),
                  progressColor: const Color(0xFF22C55E),
                  cardBg: cardBg,
                  cardBorder: cardBorder,
                  textTitle: textTitle,
                  textSub: textSub,
                  isDark: isDark,
                ),
                const SizedBox(height: 12),
                _buildBreakdownCard(
                  icon: Icons.assignment_turned_in_rounded,
                  title: 'Production Tasks Done',
                  subtitle: _hasPerformanceData ? '${_taskRate.toStringAsFixed(0)}% work orders completed' : 'No tasks assigned yet',
                  percentText: '${_taskRate.toStringAsFixed(0)}%',
                  trendText: _taskRate >= 80 ? '+3.1%' : (_taskRate > 0 ? 'Active' : '0%'),
                  progressValue: (_taskRate / 100.0).clamp(0.0, 1.0),
                  progressColor: const Color(0xFF0284C7),
                  cardBg: cardBg,
                  cardBorder: cardBorder,
                  textTitle: textTitle,
                  textSub: textSub,
                  isDark: isDark,
                ),
                const SizedBox(height: 12),
                _buildBreakdownCard(
                  icon: Icons.verified_user_rounded,
                  title: 'Quality & Zero Defects',
                  subtitle: _hasPerformanceData ? '${_qualityRate.toStringAsFixed(0)}% defect-free QA output' : 'Ready for inspection logs',
                  percentText: '${_qualityRate.toStringAsFixed(0)}%',
                  trendText: _qualityRate >= 90 ? '+1.5%' : (_qualityRate > 0 ? 'Good' : '0%'),
                  progressValue: (_qualityRate / 100.0).clamp(0.0, 1.0),
                  progressColor: const Color(0xFFF59E0B),
                  cardBg: cardBg,
                  cardBorder: cardBorder,
                  textTitle: textTitle,
                  textSub: textSub,
                  isDark: isDark,
                ),
              ],
            );
          },
        ),

        const SizedBox(height: 24),

        // 🏷️ SECTION TITLE: HR OPERATIONS & MANAGEMENT
        Text(
          'HR Operations & Management',
          style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),

        // 🎴 3 LUXURY ACTION CARDS (Desktop pe 3 Columns, Mobile pe 1 Column)
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = 14.0;
            final columns = constraints.maxWidth > 1000
                ? 4
                : (constraints.maxWidth > 560 ? 2 : 1);
            final cardWidth =
                (constraints.maxWidth - gap * (columns - 1)) / columns;
            // Fixed visual height per row so content never gets clipped.
            final cardHeight = columns == 1 ? 172.0 : 176.0;
            return GridView.count(
              crossAxisCount: columns,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: gap,
              mainAxisSpacing: gap,
              childAspectRatio: cardWidth / cardHeight,
              children: [
                // 1. Sirf tab dikhega jab View Directory ON ho
                if (_hasPermission('hr_view_directory'))
                  _buildHrFeatureCard(
                    title: 'Employee Directory',
                    badgeText: '${_employees.length} Staff Enrolled',
                    subtitle: 'Manage staff profiles, designations, contacts & onboarding.',
                    icon: Icons.badge_outlined,
                    color: const Color(0xFF2563EB),
                    onTap: () => _pushInWorkspace(const EmployeeManagementScreen()),
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textTitle: textTitle,
                    textSub: textSub,
                    isDark: isDark,
                  ),

                // 2. Sirf tab dikhega jab Attendance Logs ya Import ON ho
                if (_hasPermission('attendance_view_logs') || _hasPermission('attendance_import_excel'))
                  _buildHrFeatureCard(
                    title: 'Biometric Import',
                    badgeText: 'Daily Machine Logs',
                    subtitle: 'Upload Excel biometric punch dumps & track staff punctuality.',
                    icon: Icons.fingerprint_rounded,
                    color: const Color(0xFF059669),
                    onTap: () => _pushInWorkspace(const AttendanceScreen()),
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textTitle: textTitle,
                    textSub: textSub,
                    isDark: isDark,
                  ),

                // 3. Sirf tab dikhega jab Apply ya Approve Leaves ON ho
                if (_hasPermission('leaves_apply') || _hasPermission('leaves_approve'))
                  _buildHrFeatureCard(
                    title: 'Staff Leaves',
                    badgeText: 'Apply & Approvals',
                    subtitle: 'Submit leave requests & view time-off status.',
                    icon: Icons.event_busy_rounded,
                    color: const Color(0xFFD97706),
                    onTap: () => _pushInWorkspace(const LeaveManagementScreen()),
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textTitle: textTitle,
                    textSub: textSub,
                    isDark: isDark,
                  ),

                // 4. Salary Increment & Appraisal Card (Sirf permission walon ko dikhega)
                if (_hasPermission('salary_manage_increment'))
                  _buildHrFeatureCard(
                    title: 'Salary Increment',
                    badgeText: 'Hike & Appraisal',
                    subtitle: 'Manage salary increments, performance appraisals & promotion letters.',
                    icon: Icons.trending_up_rounded,
                    color: const Color(0xFF8B5CF6),
                    onTap: () => _pushInWorkspace(const SalaryIncrementScreen()),
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textTitle: textTitle,
                    textSub: textSub,
                    isDark: isDark,
                  ),
                // 5. Attendance Setting Card (Admin Rules & Biometric Sync)
                if (_hasPermission('attendance_settings_manage') || _hasPermission('attendance_override'))
                  _buildHrFeatureCard(
                    title: 'Attendance Setting',
                    badgeText: 'Rules & Cutoffs',
                    subtitle: 'Configure late warning quota, missing punch & OT calculation.',
                    icon: Icons.tune_rounded,
                    color: const Color(0xFF0EA5E9),
                    onTap: () => _pushInWorkspace(const AttendanceSettingsScreen()),
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textTitle: textTitle,
                    textSub: textSub,
                    isDark: isDark,
                  ),
                // 7. Salary Templates Card (Shared with Accounts & Finance)
                if (_hasPermission('salary_templates_manage') || _hasPermission('salary_manage_increment') || _hasPermission('hr_manage_staff'))
                  _buildHrFeatureCard(
                    title: 'Salary Templates',
                    badgeText: 'HR & Accounts',
                    subtitle: 'Create company salary templates and assign breakup in 1 click.',
                    icon: Icons.layers_outlined,
                    color: const Color(0xFF0EA5E9),
                    onTap: () => _pushInWorkspace(const SalaryTemplatesScreen()),
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textTitle: textTitle,
                    textSub: textSub,
                    isDark: isDark,
                  ),
                /* 8. HR Category Master Card (disabled)
                if (_hasPermission('hr_manage_staff') || _hasPermission('hr_manage_departments'))
                  _buildHrFeatureCard(
                    title: 'HR Category Master',
                    badgeText: 'Job Categories',
                    subtitle: 'Manage role categories like Junior Developer, Senior Developer & Team Leader.',
                    icon: Icons.badge_outlined,
                    color: const Color(0xFF0F766E),
                    onTap: () => _pushInWorkspace(const HrCategoryMasterScreen()),
                    cardBg: cardBg,
                    cardBorder: cardBorder,
                    textTitle: textTitle,
                    textSub: textSub,
                    isDark: isDark,
                  ),
                */
              ],
            );
          },
        ),
        const SizedBox(height: 24),

        // 5. REAL WORKFORCE MEMBERS ROSTER + VIEW ALL STAFF BUTTON
        if (_hasPermission('hr_view_directory')) ...[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                'Active Team Members (${_employees.length})',
                style: TextStyle(color: textTitle, fontSize: 16, fontWeight: FontWeight.bold),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton.icon(
              onPressed: () => _pushInWorkspace(const EmployeeManagementScreen()),
              icon: const Icon(Icons.arrow_forward_rounded, size: 14, color: Color(0xFF10B981)),
              label: const Text('View All Staff', style: TextStyle(color: Color(0xFF10B981), fontSize: 12, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        const SizedBox(height: 10),

        if (_employees.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: cardBorder),
            ),
            child: Center(
              child: Text('No employees found. Click "View All Staff" to add employees.', style: TextStyle(color: textSub, fontSize: 12)),
            ),
          )
        else
          ..._employees.take(4).map((emp) {
            final name = emp['full_name'] ?? 'Staff Member';
            final code = emp['emp_code'] ?? 'EMP';
            final dept = emp['department_name'] ?? 'Operations';
            final desig = emp['designation'] ?? 'Staff';
            final initial = name.isNotEmpty ? name[0].toUpperCase() : 'E';

            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: cardBorder),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.03),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  // 👈 Staff member click - Guarded with hr_view_lifecycle
                  onTap: () async {
                    final session = await SessionManager.getUserSession();
                    final isOwnProfile = session['userId'] != null && session['userId'] == emp['user_id'];
                    final canViewLifecycle = _hasPermission('hr_view_lifecycle');

                    if (canViewLifecycle || isOwnProfile) {
                      _pushInWorkspace(EmployeeDetailsScreen(employeeId: emp['employee_id']));
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('🔒 Access Denied: Aapke paas dusre staff ki profile & lifecycle dekhne ki permission nahi hai.'),
                          backgroundColor: Colors.redAccent,
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 20,
                          backgroundColor: const Color(0xFF059669).withValues(alpha: 0.15),
                          child: Text(initial, style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 15)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(name, style: TextStyle(color: textTitle, fontSize: 14, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 2),
                              Text('$code • $desig • $dept', style: TextStyle(color: textSub, fontSize: 11)),
                            ],
                          ),
                        ),
                        const EnterpriseStatusChip(
                          'Grade A+',
                          status: EnterpriseStatus.active,
                        ),
                        const SizedBox(width: 6),
                        Icon(Icons.chevron_right_rounded, size: 20, color: textSub),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
        ],
        const SizedBox(height: 20),
      ],
    );
  }

  // ================= 👤 EMPLOYEE PERSONAL PERFORMANCE & LIVE DATA MODAL =================
//   void _openEmployeePerformanceDialog(Map<String, dynamic> emp) {
//     showDialog(
//       context: context,
//       builder: (ctx) {
//         final isDark = ThemeController.isDarkMode.value;
//         final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
//         final cardBg = isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC);
//         final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);
//         final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
//         final textSub = isDark ? Colors.white.withValues(alpha: 0.6) : const Color(0xFF64748B);
// 
//         final name = emp['full_name'] ?? 'Staff Member';
//         final initial = name.isNotEmpty ? name[0].toUpperCase() : 'E';
//         final code = emp['emp_code'] ?? 'EMP';
//         final dept = emp['department_name'] ?? 'Operations';
//         final desig = emp['designation'] ?? 'Staff';
//         final branch = emp['branch_name'] ?? 'Main Plant';
// 
//         return FutureBuilder<http.Response>(
          // 👈 Backend se is employee ka live performance data manga rahe hain
//           future: ApiClient.get(Uri.parse('$_apiHost/api/hr/employees/${emp['employee_id']}/performance')),
//           builder: (context, snapshot) {
//             Map<String, dynamic> perf = {};
//             bool isLoading = snapshot.connectionState == ConnectionState.waiting;
// 
//             if (snapshot.hasData && snapshot.data!.statusCode == 200) {
//               final json = jsonDecode(snapshot.data!.body);
//               if (json['success'] == true && json['data'] != null) {
//                 perf = json['data'];
//               }
//             }
// 
            // Real Data Extract (With safe defaults agar load ho raha ho)
//             final ratingStars = (perf['rating_stars'] ?? '4.8').toString();
//             final grade = (perf['grade'] ?? 'Grade A+').toString();
//             final attRate = double.tryParse((perf['attendance_rate'] ?? '98.0').toString()) ?? 98.0;
//             final taskRate = double.tryParse((perf['task_rate'] ?? '100.0').toString()) ?? 100.0;
//             final completedTasks = perf['completed_tasks'] ?? 0;
//             final totalTasks = perf['total_tasks'] ?? 0;
//             final presentDays = perf['present_days'] ?? 0;
//             final totalDays = perf['total_days'] ?? 0;
//             final qualityScore = double.tryParse((perf['quality_score'] ?? '96.0').toString()) ?? 96.0;
//             final safetyScore = double.tryParse((perf['safety_score'] ?? '99.0').toString()) ?? 99.0;
// 
//             return Dialog(
//               backgroundColor: Colors.transparent,
//               insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
//               child: Container(
//                 width: 520,
//                 decoration: BoxDecoration(
//                   color: dialogBg,
//                   borderRadius: BorderRadius.circular(24),
//                   border: Border.all(color: cardBorder),
//                   boxShadow: [
//                     BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 35, offset: const Offset(0, 15)),
//                   ],
//                 ),
//                 child: ClipRRect(
//                   borderRadius: BorderRadius.circular(24),
//                   child: SingleChildScrollView(
//                     child: Column(
//                       mainAxisSize: MainAxisSize.min,
//                       children: [
                        // 1. TOP GRADIENT BANNER
//                         Container(
//                           padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
//                           decoration: const BoxDecoration(
//                             gradient: LinearGradient(
//                               colors: [Color(0xFF047857), Color(0xFF10B981)],
//                               begin: Alignment.topLeft,
//                               end: Alignment.bottomRight,
//                             ),
//                           ),
//                           child: Row(
//                             children: [
//                               CircleAvatar(
//                                 radius: 26,
//                                 backgroundColor: Colors.white.withValues(alpha: 0.25),
//                                 child: Text(initial, style: const TextStyle(fontSize: 22, color: Colors.white, fontWeight: FontWeight.bold)),
//                               ),
//                               const SizedBox(width: 14),
//                               Expanded(
//                                 child: Column(
//                                   crossAxisAlignment: CrossAxisAlignment.start,
//                                   children: [
//                                     Text(name, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
//                                     const SizedBox(height: 2),
//                                     Text('$desig • $dept', style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 12)),
//                                   ],
//                                 ),
//                               ),
//                               InkWell(
//                                 onTap: () => Navigator.pop(ctx),
//                                 borderRadius: BorderRadius.circular(20),
//                                 child: Container(
//                                   padding: const EdgeInsets.all(6),
//                                   decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.25), shape: BoxShape.circle),
//                                   child: const Icon(Icons.close, color: Colors.white, size: 18),
//                                 ),
//                               ),
//                             ],
//                           ),
//                         ),
// 
                        // 2. MODAL BODY
//                         Padding(
//                           padding: const EdgeInsets.all(20),
//                           child: Column(
//                             crossAxisAlignment: CrossAxisAlignment.start,
//                             children: [
//                               if (isLoading)
//                                 const Padding(
//                                   padding: EdgeInsets.symmetric(vertical: 20),
//                                   child: Center(child: CircularProgressIndicator(color: Color(0xFF10B981))),
//                                 )
//                               else ...[
                                // 3 Live Real KPI Badges
//                                 Row(
//                                   children: [
//                                     _buildEmpKpiBadge('Rating', '$ratingStars ★', grade, const Color(0xFFF59E0B), cardBg, cardBorder, textTitle, textSub),
//                                     const SizedBox(width: 8),
//                                     _buildEmpKpiBadge('Attendance', '$attRate%', totalDays > 0 ? '$presentDays / $totalDays Days' : 'On-Time', const Color(0xFF10B981), cardBg, cardBorder, textTitle, textSub),
//                                     const SizedBox(width: 8),
//                                     _buildEmpKpiBadge('Tasks Done', '$taskRate%', totalTasks > 0 ? '$completedTasks / $totalTasks' : 'All Clear', const Color(0xFF0284C7), cardBg, cardBorder, textTitle, textSub),
//                                   ],
//                                 ),
//                                 const SizedBox(height: 18),
// 
                                // Personal Performance Breakdown Bars (Real Values)
//                                 Text('Personal Performance Analysis', style: TextStyle(color: textTitle, fontSize: 14, fontWeight: FontWeight.bold)),
//                                 const SizedBox(height: 12),
// 
//                                 _buildEmpBarItem('Shift Punctuality', (attRate / 100).clamp(0.0, 1.0), '$attRate%', const Color(0xFF10B981), textTitle, textSub, isDark),
//                                 const SizedBox(height: 10),
//                                 _buildEmpBarItem('Production Tasks Done', (taskRate / 100).clamp(0.0, 1.0), '$taskRate%', const Color(0xFF0284C7), textTitle, textSub, isDark),
//                                 const SizedBox(height: 10),
//                                 _buildEmpBarItem('QA & Zero Defects Output', (qualityScore / 100).clamp(0.0, 1.0), '$qualityScore%', const Color(0xFFF59E0B), textTitle, textSub, isDark),
//                                 const SizedBox(height: 10),
//                                 _buildEmpBarItem('Safety & Machine Protocols', (safetyScore / 100).clamp(0.0, 1.0), '$safetyScore%', const Color(0xFF047857), textTitle, textSub, isDark),
//                                 const SizedBox(height: 20),
// 
                                // Employment Details Box (Real Database Data)
//                                 Text('Workforce Records', style: TextStyle(color: textTitle, fontSize: 14, fontWeight: FontWeight.bold)),
//                                 const SizedBox(height: 10),
//                                 Container(
//                                   padding: const EdgeInsets.all(14),
//                                   decoration: BoxDecoration(
//                                     color: cardBg,
//                                     borderRadius: BorderRadius.circular(14),
//                                     border: Border.all(color: cardBorder),
//                                   ),
//                                   child: Column(
//                                     children: [
//                                       _buildEmpDetailRow('Employee Code', code, textTitle, textSub),
//                                       const Divider(height: 16),
//                                       _buildEmpDetailRow('Plant / Branch', branch, textTitle, textSub),
//                                       const Divider(height: 16),
//                                       _buildEmpDetailRow('Lifecycle Status', 'Active Staff', const Color(0xFF10B981), textSub, isStatus: true),
//                                     ],
//                                   ),
//                                 ),
//                                 const SizedBox(height: 22),
//                               ],
// 
                              // Action Buttons
//                               Row(
//                                 children: [
//                                   Expanded(
//                                     child: OutlinedButton(
//                                       style: OutlinedButton.styleFrom(
//                                         padding: const EdgeInsets.symmetric(vertical: 12),
//                                         shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
//                                       ),
//                                       onPressed: () => Navigator.pop(ctx),
//                                       child: Text('Close', style: TextStyle(color: textTitle)),
//                                     ),
//                                   ),
//                                   const SizedBox(width: 10),
//                                   Expanded(
//                                     child: ElevatedButton.icon(
//                                       style: ElevatedButton.styleFrom(
//                                         backgroundColor: const Color(0xFF059669),
//                                         foregroundColor: Colors.white,
//                                         padding: const EdgeInsets.symmetric(vertical: 12),
//                                         shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
//                                         elevation: 0,
//                                       ),
//                                       onPressed: () {
//                                         Navigator.pop(ctx);
//                                         _pushInWorkspace(const EmployeeManagementScreen());
//                                       },
//                                       icon: const Icon(Icons.person_search_rounded, size: 16),
//                                       label: const Text('Full Profile', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
//                                     ),
//                                   ),
//                                 ],
//                               ),
//                             ],
//                           ),
//                         ),
//                       ],
//                     ),
//                   ),
//                 ),
//               ),
//             );
//           },
//         );
//       },
//     );
//   }

  // Helper: Mini KPI Badge inside modal
  Widget _buildEmpKpiBadge(String title, String value, String sub, Color color, Color bg, Color border, Color textTitle, Color textSub) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: border)),
        child: Column(
          children: [
            Text(title, style: TextStyle(color: textSub, fontSize: 10.5, fontWeight: FontWeight.bold)),
            const SizedBox(height: 3),
            Text(value, style: TextStyle(color: color, fontSize: 14, fontWeight: FontWeight.bold)),
            const SizedBox(height: 2),
            Text(sub, style: TextStyle(color: textSub, fontSize: 9.5)),
          ],
        ),
      ),
    );
  }

  // Helper: Progress bar row inside modal
  Widget _buildEmpBarItem(String label, double val, String percent, Color color, Color textTitle, Color textSub, bool isDark) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: TextStyle(color: textTitle, fontSize: 12, fontWeight: FontWeight.w500)),
            Text(percent, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.bold)),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: val,
            minHeight: 5,
            backgroundColor: isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE2E8F0),
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }

  // Helper: Key-Value row inside modal
  Widget _buildEmpDetailRow(String label, String value, Color valueColor, Color textSub, {bool isStatus = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: TextStyle(color: textSub, fontSize: 12)),
        isStatus
            ? Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(color: valueColor.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(5)),
          child: Text(value, style: TextStyle(color: valueColor, fontSize: 11, fontWeight: FontWeight.bold)),
        )
            : Text(value, style: TextStyle(color: valueColor, fontSize: 12.5, fontWeight: FontWeight.bold)),
      ],
    );
  }

  // 🎴 HELPER 1: IMAGE 2 STYLE INDIVIDUAL BREAKDOWN CARD
  Widget _buildBreakdownCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required String percentText,
    required String trendText,
    required double progressValue,
    required Color progressColor,
    required Color cardBg,
    required Color cardBorder,
    required Color textTitle,
    required Color textSub,
    required bool isDark,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: cardBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              // Left Soft Rounded Icon Box (Image 2 style)
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: progressColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: progressColor, size: 22),
              ),
              const SizedBox(width: 14),
              // Title & Subtitle
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: TextStyle(color: textTitle, fontSize: 13.5, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 3),
                    Text(subtitle, style: TextStyle(color: textSub, fontSize: 11)),
                  ],
                ),
              ),
              // Right: Value + Upward Trend Badge
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(percentText, style: TextStyle(color: textTitle, fontSize: 15, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 3),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.trending_up_rounded, size: 14, color: progressColor),
                      const SizedBox(width: 2),
                      Text(trendText, style: TextStyle(color: progressColor, fontSize: 11, fontWeight: FontWeight.bold)),
                    ],
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Bottom Rounded Mini Progress Bar
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progressValue,
              minHeight: 5.5,
              backgroundColor: isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFF1F5F9),
              valueColor: AlwaysStoppedAnimation<Color>(progressColor),
            ),
          ),
        ],
      ),
    );
  }

  // 🎴 LUXURY HR FEATURE CARD (Clean, Modern & Interactive)
  Widget _buildHrFeatureCard({
    required String title,
    required String badgeText,
    required String subtitle,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
    required Color cardBg,
    required Color cardBorder,
    required Color textTitle,
    required Color textSub,
    required bool isDark,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cardBorder),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: isDark ? 0.2 : 0.05),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: isDark ? 0.25 : 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(icon, color: color, size: 22),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: color.withValues(alpha: 0.3)),
                      ),
                      child: Text(
                        badgeText,
                        style: TextStyle(color: color, fontSize: 10.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(color: textTitle, fontSize: 20, fontWeight: FontWeight.bold),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(color: textSub, fontSize: 11.5, height: 1.3),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
                Row(
                  children: [
                    Text(
                      'Open Console',
                      style: TextStyle(color: color, fontSize: 15, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.arrow_forward_rounded, color: color, size: 13),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // 🏷️ HELPER 2: ACTION CHIP FOR TOP HEADER
//   Widget _buildHrActionChip(String label, IconData icon, Color color, VoidCallback onTap, bool isDark) {
//     return InkWell(
//       onTap: onTap,
//       borderRadius: BorderRadius.circular(8),
//       child: Container(
//         padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
//         decoration: BoxDecoration(
//           color: color.withValues(alpha: 0.1),
//           borderRadius: BorderRadius.circular(8),
//           border: Border.all(color: color.withValues(alpha: 0.3)),
//         ),
//         child: Row(
//           mainAxisSize: MainAxisSize.min,
//           children: [
//             Icon(icon, size: 15, color: color),
//             const SizedBox(width: 6),
//             Text(label, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.bold)),
//           ],
//         ),
//       ),
//     );
//   }

  // 🍩 CARD 1: ANIMATED CIRCULAR DONUT GRAPH (Exact Reference Image Style)
//   Widget _buildPerformanceGraphCard(Color bg, Color border, Color textTitle, Color textSub) {
//     return ClipRRect(
//       borderRadius: BorderRadius.circular(16),
//       child: BackdropFilter(
//         filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
//         child: Container(
//           padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
//           decoration: BoxDecoration(
//             color: bg,
//             borderRadius: BorderRadius.circular(16),
//             border: Border.all(color: border),
//           ),
//           child: Column(
//             children: [
//               Row(
//                 mainAxisAlignment: MainAxisAlignment.spaceBetween,
//                 children: [
//                   Text('Performance Distribution', style: TextStyle(color: textTitle, fontSize: 15, fontWeight: FontWeight.bold)),
//                   Container(
//                     padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
//                     decoration: BoxDecoration(
//                       color: const Color(0xFF059669).withValues(alpha: 0.15),
//                       borderRadius: BorderRadius.circular(6),
//                     ),
//                     child: const Text('Overall: 94.8%', style: TextStyle(color: Color(0xFF10B981), fontSize: 12, fontWeight: FontWeight.bold)),
//                   ),
//                 ],
//               ),
//               const SizedBox(height: 20),
// 
              // 🍩 ANIMATED SEGMENTED DONUT CHART
//               const AnimatedDonutChart(
//                 centerTitle: '94.8%',
//                 centerSubtitle: 'Appraisal Score',
//                 size: 200,
//                 strokeWidth: 32,
//                 segments: [
//                   ChartSegment(label: 'Punctuality', value: 30, color: Color(0xFF10B981)),
//                   ChartSegment(label: 'Task Execution', value: 25, color: Color(0xFF059669)),
//                   ChartSegment(label: 'Assembly Quality', value: 20, color: Color(0xFF047857)),
//                   ChartSegment(label: 'Zero Defects', value: 15, color: Color(0xFF065F46)),
//                   ChartSegment(label: 'Machine Safety', value: 10, color: Color(0xFF064E3B)),
//                 ],
//               ),
//             ],
//           ),
//         ),
//       ),
//     );
//   }

  // ⭐ CARD 2: EMPLOYEE APPRAISAL SCORECARD
//   Widget _buildAppraisalScorecard(Color bg, Color border, Color textTitle, Color textSub) {
//     final isDark = ThemeController.isDarkMode.value; // Clean isDark definition
// 
//     return ClipRRect(
//       borderRadius: BorderRadius.circular(16),
//       child: BackdropFilter(
//         filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
//         child: Container(
//           padding: const EdgeInsets.all(22),
//           decoration: BoxDecoration(
//             color: bg,
//             borderRadius: BorderRadius.circular(16),
//             border: Border.all(color: border),
//           ),
//           child: Column(
//             crossAxisAlignment: CrossAxisAlignment.start,
//             children: [
//               Row(
//                 mainAxisAlignment: MainAxisAlignment.spaceBetween,
//                 children: [
//                   Text('Appraisal Breakdown', style: TextStyle(color: textTitle, fontSize: 15, fontWeight: FontWeight.bold)),
//                   Row(
//                     children: const [
//                       Icon(Icons.star_rounded, color: Color(0xFFFBBF24), size: 18),
//                       SizedBox(width: 4),
//                       Text('4.8 / 5.0', style: TextStyle(color: Color(0xFFFBBF24), fontSize: 13, fontWeight: FontWeight.bold)),
//                     ],
//                   ),
//                 ],
//               ),
//               const SizedBox(height: 20),
// 
              // Progress Bar 1: Attendance
//               _buildMetricProgressBar('Attendance Punctuality', 0.98, '98%', const Color(0xFF10B981), textTitle, textSub),
//               const SizedBox(height: 16),
// 
              // Progress Bar 2: Task Completion
//               _buildMetricProgressBar('Production Tasks Done', 0.94, '94%', const Color(0xFF0284C7), textTitle, textSub),
//               const SizedBox(height: 16),
// 
              // Progress Bar 3: Quality Check
//               _buildMetricProgressBar('Quality & Zero Defects', 0.96, '96%', const Color(0xFF8B5CF6), textTitle, textSub),
//               const SizedBox(height: 24),
// 
              // Feedback Note
//               Container(
//                 padding: const EdgeInsets.all(12),
//                 decoration: BoxDecoration(
//                   color: const Color(0xFF059669).withValues(alpha: 0.1),
//                   borderRadius: BorderRadius.circular(10),
//                   border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.3)),
//                 ),
//                 child: Row(
//                   children: [
//                     const Icon(Icons.verified_outlined, color: Color(0xFF10B981), size: 20),
//                     const SizedBox(width: 10),
//                     Expanded(
//                       child: Text(
//                         'Quarter Appraisal: Eligible for Performance Incentive',
//                         style: TextStyle(
//                           color: isDark ? const Color(0xFFA7F3D0) : const Color(0xFF065F46),
//                           fontSize: 11.5,
//                           fontWeight: FontWeight.w600,
//                         ),
//                       ),
//                     ),
//                   ],
//                 ),
//               ),
//             ],
//           ),
//         ),
//       ),
//     );
//   }
// 
//   Widget _buildChartBar(String month, double heightFraction, String label, bool isPeak, Color textSub) {
//     return Column(
//       mainAxisAlignment: MainAxisAlignment.end,
//       children: [
//         Text(label, style: TextStyle(color: isPeak ? const Color(0xFF10B981) : textSub, fontSize: 10.5, fontWeight: FontWeight.bold)),
//         const SizedBox(height: 6),
//         Container(
//           width: 34,
//           height: 120 * heightFraction,
//           decoration: BoxDecoration(
//             gradient: LinearGradient(
//               begin: Alignment.bottomCenter,
//               end: Alignment.topCenter,
//               colors: isPeak
//                   ? const [Color(0xFF059669), Color(0xFF34D399)]
//                   : [const Color(0xFF0284C7).withValues(alpha: 0.6), const Color(0xFF38BDF8)],
//             ),
//             borderRadius: BorderRadius.circular(6),
//           ),
//         ),
//         const SizedBox(height: 8),
//         Text(month, style: TextStyle(color: textSub, fontSize: 12, fontWeight: FontWeight.w600)),
//       ],
//     );
//   }


  Widget _buildMetricProgressBar(String title, double fraction, String percentText, Color color, Color textTitle, Color textSub) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(title, style: TextStyle(color: textTitle, fontSize: 12.5, fontWeight: FontWeight.w500)),
            Text(percentText, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.bold)),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 7,
            backgroundColor: Colors.black.withValues(alpha: 0.1),
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
  // Helper Widget: Mini Stat Card
//   Widget _buildHrMiniStat(String label, String value, IconData icon, Color color, Color bg, Color border, Color textTitle, Color textSub) {
//     return ClipRRect(
//       borderRadius: BorderRadius.circular(14),
//       child: BackdropFilter(
//         filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
//         child: Container(
//           padding: const EdgeInsets.all(14),
//           decoration: BoxDecoration(
//             color: bg,
//             borderRadius: BorderRadius.circular(14),
//             border: Border.all(color: border),
//           ),
//           child: Row(
//             children: [
//               Container(
//                 padding: const EdgeInsets.all(8),
//                 decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
//                 child: Icon(icon, color: color, size: 20),
//               ),
//               const SizedBox(width: 12),
//               Expanded(
//                 child: Column(
//                   crossAxisAlignment: CrossAxisAlignment.start,
//                   mainAxisAlignment: MainAxisAlignment.center,
//                   children: [
//                     Text(label, style: TextStyle(color: textSub, fontSize: 11.5)),
//                     Text(value, style: TextStyle(color: textTitle, fontSize: 15, fontWeight: FontWeight.bold)),
//                   ],
//                 ),
//               ),
//             ],
//           ),
//         ),
//       ),
//     );
//   }

  // Helper Widget: Big Action Card
//   Widget _buildHrActionCard({
//     required String title,
//     required String subtitle,
//     required IconData icon,
//     required Color color,
//     required Color cardBg,
//     required Color cardBorder,
//     required Color textTitle,
//     required Color textSub,
//     required VoidCallback onTap,
//   }) {
//     return InkWell(
//       borderRadius: BorderRadius.circular(16),
//       onTap: onTap,
//       child: ClipRRect(
//         borderRadius: BorderRadius.circular(16),
//         child: BackdropFilter(
//           filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
//           child: Container(
//             padding: const EdgeInsets.all(18),
//             decoration: BoxDecoration(
//               color: cardBg,
//               borderRadius: BorderRadius.circular(16),
//               border: Border.all(color: cardBorder),
//             ),
//             child: Column(
//               crossAxisAlignment: CrossAxisAlignment.start,
//               mainAxisAlignment: MainAxisAlignment.spaceBetween,
//               children: [
//                 Row(
//                   mainAxisAlignment: MainAxisAlignment.spaceBetween,
//                   children: [
//                     Container(
//                       padding: const EdgeInsets.all(10),
//                       decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
//                       child: Icon(icon, color: color, size: 22),
//                     ),
//                     Icon(Icons.arrow_forward_rounded, color: textSub, size: 18),
//                   ],
//                 ),
//                 Column(
//                   crossAxisAlignment: CrossAxisAlignment.start,
//                   children: [
//                     Text(title, style: TextStyle(color: textTitle, fontSize: 15, fontWeight: FontWeight.bold)),
//                     const SizedBox(height: 4),
//                     Text(subtitle, style: TextStyle(color: textSub, fontSize: 11.5), maxLines: 2, overflow: TextOverflow.ellipsis),
//                   ],
//                 ),
//               ],
//             ),
//           ),
//         ),
//       ),
//     );
//   }

  Widget _buildPlaceholderView(String title, IconData icon) {
    final isDark = ThemeController.isDarkMode.value;
    final cleanDesktop = MediaQuery.sizeOf(context).width >= 900;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: MobileGlassCard(
        isDark: isDark,
        radius: 24,
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 36),
        child: Column(
          children: [
            MobileGradientIcon(
              icon: icon,
              color: MobilePalette.emerald,
              isDark: isDark,
              size: 64,
              iconSize: 28,
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: cleanDesktop
                    ? (isDark ? Colors.white : EnterpriseColors.textPrimary)
                    : MobilePalette.title(isDark),
                fontSize: 16,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'This module is being calibrated for launch. Everything else keeps running as usual.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: cleanDesktop
                    ? (isDark
                        ? EnterpriseColors.sidebarMuted
                        : EnterpriseColors.textSecondary)
                    : MobilePalette.body(isDark),
                fontSize: 11.5,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 18),
            MobileLivePill(
              label: 'COMING SOON',
              isDark: isDark,
              color: MobilePalette.amber,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMyPortalView() {
    final profile = currentEmployeeFrom(
      _employees,
      employeeId: _sessionEmployeeId,
      userId: _sessionUserId,
      email: widget.adminEmail,
    );
    final roleFallback = widget.role.trim().isNotEmpty ? widget.role : 'Employee';
    final roleLabel = niceNameLabel(profile?['role_name'], roleFallback);
    final designation = designationLabel(profile, roleLabel);

    return MyPortalScreen(
      displayName: _effectiveUserName,
      email: widget.adminEmail,
      roleLabel: roleLabel,
      designation: designation,
      companyName: _companyLabel,
      initialProfile: profile,
      onSignOut: _handleLogout,
      onOpenSection: (sectionKey) {
        setState(() {
          _workspaceCustomScreen = null;
          if (sectionKey == 'leaves') {
            _selectedMenu = 'HR & Employees';
            _selectedSubMenu = 'Staff Leaves';
          } else if (sectionKey == 'tasks') {
            _selectedMenu = 'Projects & Tasks';
            _selectedSubMenu = '';
          } else if (sectionKey == 'requests') {
            _selectedMenu = 'Requests';
            _selectedSubMenu = '';
          }
        });
      },
      onPermissionsUpdated: (perms) {
        if (!mounted) return;
        setState(() {
          _permissions = perms;
        });
      },
      onDataChanged: () {
        _fetchLiveStats();
        _fetchNotifications();
      },
    );
  }

  // ⚙️ PROFILE & SETTINGS (Adaptive, mobile-first)
//   Widget _buildSettingsAndMoreView() {
//     final isDark = ThemeController.isDarkMode.value;
//     final cleanDesktop = MediaQuery.sizeOf(context).width >= 900;
//     final textTitle = cleanDesktop
//         ? (isDark ? Colors.white : EnterpriseColors.textPrimary)
//         : MobilePalette.title(isDark);
//     final textSub = cleanDesktop
//         ? (isDark
//             ? EnterpriseColors.sidebarMuted
//             : EnterpriseColors.textSecondary)
//         : MobilePalette.body(isDark);
// 
//     final profile = currentEmployeeFrom(
//       _employees,
//       employeeId: _sessionEmployeeId,
//       userId: _sessionUserId,
//       email: widget.adminEmail,
//     );
//     final roleFallback = widget.role.trim().isNotEmpty ? widget.role : 'Employee';
//     final roleLabel = niceNameLabel(profile?['role_name'], roleFallback);
//     final designation = designationLabel(profile, roleLabel);
//     final displayName = _effectiveUserName;
//     final initial = displayName.isNotEmpty ? displayName[0].toUpperCase() : 'A';
// 
//     return Align(
//       alignment: Alignment.topCenter,
//       child: ConstrainedBox(
//         constraints: const BoxConstraints(maxWidth: 720),
//         child: Column(
//           crossAxisAlignment: CrossAxisAlignment.start,
//           children: [
            // Profile hero
//             MobileGlassCard(
//               isDark: isDark,
//               gradient: MobilePalette.heroGradient(isDark),
//               radius: 20,
//               padding: const EdgeInsets.all(17),
//               border: Border.all(
//                 color: MobilePalette.border(isDark),
//               ),
//               boxShadow: MobilePalette.softShadow(isDark),
//               child: Row(
//                 children: [
//                   Stack(
//                     clipBehavior: Clip.none,
//                     children: [
//                       Container(
//                         width: 60,
//                         height: 60,
//                         decoration: BoxDecoration(
//                           color: MobilePalette.emerald,
//                           shape: BoxShape.circle,
//                         ),
//                         child: Center(
//                           child: Text(
//                             initial,
//                             style: const TextStyle(
//                               color: Colors.white,
//                               fontSize: 23,
//                               fontWeight: FontWeight.w700,
//                             ),
//                           ),
//                         ),
//                       ),
//                       Positioned(
//                         bottom: 2,
//                         right: 2,
//                         child: Container(
//                           width: 14,
//                           height: 14,
//                           decoration: BoxDecoration(
//                             color: MobilePalette.emerald,
//                             shape: BoxShape.circle,
//                             border: Border.all(
//                               color: isDark
//                                   ? const Color(0xFF111C2E)
//                                   : Colors.white,
//                               width: 2.4,
//                             ),
//                           ),
//                         ),
//                       ),
//                     ],
//                   ),
//                   const SizedBox(width: 14),
//                   Expanded(
//                     child: Column(
//                       crossAxisAlignment: CrossAxisAlignment.start,
//                       children: [
//                         Text(
//                           displayName,
//                           maxLines: 1,
//                           overflow: TextOverflow.ellipsis,
//                           style: TextStyle(
//                             color: textTitle,
//                             fontSize: 20,
//                             fontWeight: FontWeight.w700,
//                             letterSpacing: -0.5,
//                           ),
//                         ),
//                         const SizedBox(height: 2),
//                         Text(
//                           widget.adminEmail,
//                           maxLines: 1,
//                           overflow: TextOverflow.ellipsis,
//                           style: TextStyle(
//                             color: textSub,
//                             fontSize: 11,
//                             fontWeight: FontWeight.w400,
//                           ),
//                         ),
//                         const SizedBox(height: 7),
//                         MobileLivePill(
//                           label: designation,
//                           isDark: isDark,
//                           color: MobilePalette.violet,
//                         ),
//                       ],
//                     ),
//                   ),
//                 ],
//               ),
//             ),
//             const SizedBox(height: 22),
// 
            // Workspace
//             MobileSectionHeader(title: 'Workspace', isDark: isDark),
//             const SizedBox(height: 10),
//             MobileGlassCard(
//               isDark: isDark,
//               radius: 20,
//               padding: const EdgeInsets.symmetric(
//                 horizontal: 14,
//                 vertical: 4,
//               ),
//               child: Column(
//                 children: [
//                   _buildMobileInfoRow(
//                     icon: Icons.business_rounded,
//                     label: 'COMPANY',
//                     value: _companyLabel,
//                     isDark: isDark,
//                   ),
//                   Divider(color: MobilePalette.hairline(isDark), height: 1),
//                   _buildMobileInfoRow(
//                     icon: Icons.alternate_email_rounded,
//                     label: 'SIGNED IN AS',
//                     value: widget.adminEmail,
//                     isDark: isDark,
//                   ),
//                   Divider(color: MobilePalette.hairline(isDark), height: 1),
//                   _buildMobileInfoRow(
//                     icon: Icons.badge_outlined,
//                     label: 'DESIGNATION',
//                     value: designation,
//                     isDark: isDark,
//                   ),
//                   Divider(color: MobilePalette.hairline(isDark), height: 1),
//                   _buildMobileInfoRow(
//                     icon: Icons.shield_rounded,
//                     label: 'ACCESS ROLE',
//                     value: roleLabel,
//                     isDark: isDark,
//                   ),
//                 ],
//               ),
//             ),
//             const SizedBox(height: 22),
// 
            // Session
//             MobileSectionHeader(title: 'Session', isDark: isDark),
//             const SizedBox(height: 10),
//             MobileGlassCard(
//               isDark: isDark,
//               radius: 20,
//               padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
//               onTap: _handleLogout,
//               child: Row(
//                 children: [
//                   Container(
//                     width: 40,
//                     height: 40,
//                     decoration: BoxDecoration(
//                       color: Colors.redAccent.withValues(
//                         alpha: isDark ? 0.18 : 0.10,
//                       ),
//                       borderRadius: BorderRadius.circular(12),
//                       border: Border.all(
//                         color: Colors.redAccent.withValues(alpha: 0.25),
//                       ),
//                     ),
//                     child: const Icon(
//                       Icons.logout_rounded,
//                       color: Colors.redAccent,
//                       size: 18,
//                     ),
//                   ),
//                   const SizedBox(width: 12),
//                   Expanded(
//                     child: Column(
//                       crossAxisAlignment: CrossAxisAlignment.start,
//                       children: [
//                         Text(
//                           'Sign out',
//                           style: TextStyle(
//                             color: textTitle,
//                             fontSize: 13,
//                             fontWeight: FontWeight.w700,
//                           ),
//                         ),
//                         const SizedBox(height: 2),
//                         Text(
//                           'End this session on this device',
//                           style: TextStyle(
//                             color: textSub,
//                             fontSize: 10,
//                           ),
//                         ),
//                       ],
//                     ),
//                   ),
//                   Icon(
//                     Icons.chevron_right_rounded,
//                     size: 18,
//                     color: MobilePalette.faint(isDark),
//                   ),
//                 ],
//               ),
//             ),
//             const SizedBox(height: 18),
//             Center(
//               child: Text(
//                 'APEX ERP  •  MOBILE BUILD 1.0.0',
//                 style: TextStyle(
//                   color: MobilePalette.faint(isDark),
//                   fontSize: 8.5,
//                   fontWeight: FontWeight.w800,
//                   letterSpacing: 1.1,
//                 ),
//               ),
//             ),
//             const SizedBox(height: 12),
//           ],
//         ),
//       ),
//     );
//   }

  Widget _buildMobileInfoRow({
    required IconData icon,
    required String label,
    required String value,
    required bool isDark,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        children: [
          Icon(
            icon,
            size: 17,
            color: isDark
                ? Colors.white.withValues(alpha: 0.55)
                : const Color(0xFF64748B),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: MobilePalette.faint(isDark),
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.7,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: MobilePalette.title(isDark),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _workspaceVersion.value++;
  }

  @override
  void dispose() {
    _notifTimer?.cancel();
    _tabBlurController.dispose();
    _workspaceVersion.dispose();
    _hasPushedRoute.dispose();
    _isMobileNavVisible.dispose();
    super.dispose();
  }
}

class _WorkspaceNavObserver extends NavigatorObserver {
  _WorkspaceNavObserver({required this.onChanged});

  final ValueChanged<bool> onChanged;

  void _sync() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      onChanged(navigator?.canPop() ?? false);
    });
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _sync();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _sync();

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _sync();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => _sync();
}

// ================= 🚫 ACCESS DENIED FULL SCREEN =================
class AccessDeniedScreen extends StatelessWidget {
  final String moduleTitle;

  const AccessDeniedScreen({super.key, required this.moduleTitle});

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeController.isDarkMode.value;
    final cleanDesktop = MediaQuery.sizeOf(context).width >= 900;
    final cardBg = cleanDesktop
        ? (isDark ? EnterpriseColors.sidebarDeep : EnterpriseColors.surface)
        : (isDark ? const Color(0xFF0F172A) : Colors.white);
    final textTitle = cleanDesktop
        ? (isDark ? Colors.white : EnterpriseColors.textPrimary)
        : (isDark ? Colors.white : const Color(0xFF0F172A));
    final textSub = cleanDesktop
        ? (isDark
            ? EnterpriseColors.sidebarMuted
            : EnterpriseColors.textSecondary)
        : (isDark
            ? Colors.white.withValues(alpha: 0.6)
            : const Color(0xFF64748B));

    return Scaffold(
      body: BotanicalBackground(
        showThemeToggle: false,
        cleanDesktop: cleanDesktop,
        child: SafeArea(
          child: Center(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 460),
              margin: const EdgeInsets.all(24),
              padding: const EdgeInsets.all(32),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(
                  cleanDesktop ? EnterpriseRadius.lg : 24,
                ),
                border: Border.all(
                  color: cleanDesktop
                      ? (isDark
                          ? EnterpriseColors.sidebarHover
                          : EnterpriseColors.border)
                      : Colors.redAccent.withValues(alpha: 0.3),
                ),
                boxShadow: cleanDesktop
                    ? const [
                        BoxShadow(
                          color: Color(0x0D000000),
                          blurRadius: 3,
                          offset: Offset(0, 1),
                        ),
                      ]
                    : [
                        BoxShadow(
                          color:
                              Colors.black.withValues(alpha: isDark ? 0.3 : 0.08),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.lock_person_rounded, size: 54, color: Colors.redAccent),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Permission Denied',
                    style: TextStyle(color: textTitle, fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'You do not have permission to access "$moduleTitle".\nPlease contact your System Administrator to request access.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: textSub, fontSize: 13, height: 1.5),
                  ),
                  const SizedBox(height: 24),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.arrow_back_rounded, size: 18),
                    label: const Text('Back to Dashboard', style: TextStyle(fontWeight: FontWeight.bold)),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}


