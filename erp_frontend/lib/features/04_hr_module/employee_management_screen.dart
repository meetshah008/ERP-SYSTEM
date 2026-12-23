import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../core/theme/theme_controller.dart';
import '../../core/widgets/botanical_background.dart';
import 'employee_details_screen.dart';
import 'employee_onboarding_screen.dart';
import 'widgets/custom_role_permissions_dialog.dart';
import '../../core/network/session_manager.dart';
import '../../core/network/api_client.dart';

/// Employees with only "Employee Directory" access should land directly on
/// their own profile. HR/Admin users keep the full lifecycle directory.
bool shouldShowOwnEmployeeProfileOnly({
  required String role,
  required bool canManageStaff,
  required bool canViewLifecycle,
}) {
  final normalized = role.trim().toLowerCase();
  final isAdmin =
      normalized.contains('admin') || normalized.contains('executive');
  return !isAdmin && !canManageStaff && !canViewLifecycle;
}

class EmployeeManagementScreen extends StatefulWidget {
  const EmployeeManagementScreen({super.key});

  @override
  State<EmployeeManagementScreen> createState() =>
      _EmployeeManagementScreenState();
}

class _EmployeeManagementScreenState extends State<EmployeeManagementScreen> {
  bool _canManageStaff = false;
  bool _canViewLifecycle = false;
  bool _selfProfileOnly = false;
  int? _currentUserId;
  String _currentUserEmail = '';
  int? _ownEmployeeId;
  List<dynamic> _employees = [];
  List<dynamic> _departments = [];
  bool _isLoading = true;
  String _selectedFilter = 'ALL'; // 'ALL', 'active', 'suspended', 'terminated'
  int? _selectedDepartmentId; // null = All Departments, -1 = Unassigned
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    await _checkPermissions();
    await _fetchEmployees();
  }

  Future<void> _checkPermissions() async {
    final allowedStaff = await SessionManager.hasPermission('hr_manage_staff');
    final allowedLifecycle = await SessionManager.hasPermission(
      'hr_view_lifecycle',
    );
    final session = await SessionManager.getUserSession();
    if (mounted) {
      final role = (session['role'] ?? '').toString();
      setState(() {
        _canManageStaff = allowedStaff;
        _canViewLifecycle = allowedLifecycle;
        _currentUserId = session['userId'];
        _currentUserEmail = (session['email'] ?? '').toString();
        _ownEmployeeId = session['employeeId'] != null
            ? int.tryParse(session['employeeId'].toString())
            : null;
        _selfProfileOnly = shouldShowOwnEmployeeProfileOnly(
          role: role,
          canManageStaff: allowedStaff,
          canViewLifecycle: allowedLifecycle,
        );
      });
    }
  }

  int? _resolveOwnEmployeeId() {
    if (_ownEmployeeId != null) return _ownEmployeeId;

    final email = _currentUserEmail.trim().toLowerCase();
    for (final emp in _employees) {
      final empUserId = int.tryParse(emp['user_id']?.toString() ?? '');
      if (_currentUserId != null && empUserId == _currentUserId) {
        return int.tryParse(emp['employee_id']?.toString() ?? '');
      }
      final empEmail = emp['email']?.toString().trim().toLowerCase() ?? '';
      if (email.isNotEmpty && empEmail == email) {
        return int.tryParse(emp['employee_id']?.toString() ?? '');
      }
    }
    return null;
  }

  // 1. Fetch All Employees & Departments from Backend
  Future<void> _fetchEmployees() async {
    setState(() => _isLoading = true);
    try {
      final res = await ApiClient.get(
        Uri.parse('${ApiClient.apiHost}/api/hr/employees'),
      );
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        _employees = data['data'] ?? [];
        if (_selfProfileOnly) _ownEmployeeId = _resolveOwnEmployeeId();
      }
      try {
        final deptRes = await ApiClient.get(
          Uri.parse('${ApiClient.apiHost}/api/hr/departments'),
        );
        if (deptRes.statusCode == 200) {
          final deptData = jsonDecode(deptRes.body);
          _departments = deptData['data'] ?? [];
        }
      } catch (_) {}
      setState(() => _isLoading = false);
    } catch (_) {
      setState(() => _isLoading = false);
    }
  }

  // 1.1 Unique Dynamic Departments List
  List<Map<String, dynamic>> get _availableDepartments {
    final Map<int, Map<String, dynamic>> map = {};
    for (var d in _departments) {
      final id = int.tryParse(d['department_id']?.toString() ?? '');
      if (id != null) {
        map[id] = {'id': id, 'name': d['name'] ?? 'Dept $id'};
      }
    }
    for (var e in _employees) {
      final id = int.tryParse(e['department_id']?.toString() ?? '');
      if (id != null && !map.containsKey(id)) {
        map[id] = {'id': id, 'name': e['department_name'] ?? 'Dept $id'};
      }
    }
    final list = map.values.toList();
    list.sort(
      (a, b) => (a['name'] as String).toLowerCase().compareTo(
        (b['name'] as String).toLowerCase(),
      ),
    );
    return list;
  }

  int get _departmentFilteredCount {
    if (_selectedDepartmentId == null) return _employees.length;
    if (_selectedDepartmentId == -1) {
      return _employees.where((e) => e['department_id'] == null).length;
    }
    return _employees
        .where(
          (e) =>
              int.tryParse(e['department_id']?.toString() ?? '') ==
              _selectedDepartmentId,
        )
        .length;
  }

  // 2. Filtered List (Department + Status + Live Search)
  List<dynamic> get _filteredEmployees {
    final query = _searchQuery.trim().toLowerCase();

    return _employees.where((e) {
      // 1. Department Filter
      if (_selectedDepartmentId != null) {
        if (_selectedDepartmentId == -1) {
          if (e['department_id'] != null) return false;
        } else {
          final deptId = int.tryParse(e['department_id']?.toString() ?? '');
          if (deptId != _selectedDepartmentId) return false;
        }
      }

      // 2. Status Filter
      final status = (e['status'] ?? 'active').toString().toLowerCase();
      if (_selectedFilter != 'ALL' && status != _selectedFilter.toLowerCase()) {
        return false;
      }

      // 3. Live Search Filter
      if (query.isNotEmpty) {
        final name = (e['full_name'] ?? '').toString().toLowerCase();
        final code = (e['emp_code'] ?? '').toString().toLowerCase();
        final desig = (e['designation'] ?? '').toString().toLowerCase();
        final dept = (e['department_name'] ?? '').toString().toLowerCase();
        final role = (e['role_name'] ?? e['role'] ?? '')
            .toString()
            .toLowerCase();
        final phone = (e['phone'] ?? '').toString().toLowerCase();
        final email = (e['email'] ?? '').toString().toLowerCase();

        return name.contains(query) ||
            code.contains(query) ||
            desig.contains(query) ||
            dept.contains(query) ||
            role.contains(query) ||
            phone.contains(query) ||
            email.contains(query);
      }

      return true;
    }).toList();
  }

  // 3. Open Add Employee Full Screen (Zero Popups)
  void _openAddEmployeeScreen() async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => EmployeeOnboardingScreen(
          departments: _departments,
          onEmployeeAdded: _fetchEmployees,
        ),
      ),
    );
    if (result == true) {
      _fetchEmployees();
    }
  }

  // 4. MANAGE LIFECYCLE (TERMINATE / BAN ACCESS / ACTIVATE)

  // 4.1 CHANGE EMPLOYEE ROLE (Promote to Manager / Admin / Employee)
  void _showChangeRoleDialog(dynamic emp) {
    if (!_canManageStaff) return;
    final isDark = ThemeController.isDarkMode.value;
    final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? Colors.white60 : const Color(0xFF64748B);

    String currentRole = (emp['role_name'] ?? emp['role'] ?? 'Employee')
        .toString()
        .trim();
    const standardRoles = {'Module Manager', 'Employee', 'Super Admin'};
    String selectedRole = standardRoles.contains(currentRole)
        ? currentRole
        : (currentRole.isEmpty ? 'Employee' : 'Custom Role');
    final customRoleCtrl = TextEditingController(
      text: selectedRole == 'Custom Role' ? currentRole : '',
    );
    Map<String, bool> customPermissions = defaultCustomRolePermissions();
    String selectedModule = _resolveInitialManagerModule(emp);
    bool isSaving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            backgroundColor: dialogBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF3B82F6).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.manage_accounts_rounded,
                    color: Color(0xFF3B82F6),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Change System Role',
                        style: TextStyle(
                          color: titleColor,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        '${emp['full_name']} (${emp['emp_code'] ?? 'EMP'})',
                        style: TextStyle(color: textSub, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Select the role and operational authority for this user:',
                    style: TextStyle(color: textSub, fontSize: 13),
                  ),
                  const SizedBox(height: 16),
                  _buildRoleRadioTile(
                    title: 'Module Manager',
                    subtitle: 'Full access to supervise department, staff, biometric attendance, and task workflows.',
                    value: 'Module Manager',
                    groupValue: selectedRole,
                    icon: Icons.shield_rounded,
                    color: const Color(0xFF2563EB),
                    isDark: isDark,
                    onTap: () async {
                      setDialogState(() => selectedRole = 'Module Manager');
                      final chosen = await _showModuleSelectionModal(
                        context,
                        selectedModule,
                      );
                      if (chosen != null) {
                        setDialogState(() => selectedModule = chosen);
                      }
                    },
                  ),
                  if (selectedRole == 'Module Manager') ...[
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: () async {
                        final chosen = await _showModuleSelectionModal(
                          context,
                          selectedModule,
                        );
                        if (chosen != null) {
                          setDialogState(() => selectedModule = chosen);
                        }
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981)
                              .withValues(alpha: isDark ? 0.2 : 0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: const Color(0xFF10B981)
                                .withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.verified_user_outlined,
                              size: 15,
                              color: Color(0xFF10B981),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Supervising: ${_getModuleName(selectedModule)}',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF10B981),
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10B981),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'Change',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  _buildRoleRadioTile(
                    title: 'Employee',
                    subtitle: 'Standard workforce access. Can view assigned jobs, logs, and apply leaves.',
                    value: 'Employee',
                    groupValue: selectedRole,
                    icon: Icons.badge_outlined,
                    color: const Color(0xFF059669),
                    isDark: isDark,
                    onTap: () =>
                        setDialogState(() => selectedRole = 'Employee'),
                  ),
                  const SizedBox(height: 10),
                  _buildRoleRadioTile(
                    title: 'Super Admin',
                    subtitle: 'Full workspace administrator with all executive and management permissions.',
                    value: 'Super Admin',
                    groupValue: selectedRole,
                    icon: Icons.admin_panel_settings_rounded,
                    color: const Color(0xFF8B5CF6),
                    isDark: isDark,
                    onTap: () =>
                        setDialogState(() => selectedRole = 'Super Admin'),
                  ),
                  const SizedBox(height: 10),
                  _buildRoleRadioTile(
                    title: 'Custom Role',
                    subtitle: 'Define a custom role name and choose exact permissions for this employee.',
                    value: 'Custom Role',
                    groupValue: selectedRole,
                    icon: Icons.tune_rounded,
                    color: const Color(0xFF0F766E),
                    isDark: isDark,
                    onTap: () async {
                      setDialogState(() => selectedRole = 'Custom Role');
                      final updated = await showCustomRolePermissionsDialog(
                        context,
                        isDark: isDark,
                        initialPermissions: customPermissions,
                        roleName: customRoleCtrl.text,
                      );
                      if (updated != null) {
                        setDialogState(() => customPermissions = updated);
                      }
                    },
                  ),
                  if (selectedRole == 'Custom Role') ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: customRoleCtrl,
                      style: TextStyle(color: titleColor, fontSize: 13),
                      decoration: InputDecoration(
                        labelText: 'Custom Role Name * (e.g. Accountant)',
                        prefixIcon: const Icon(Icons.badge_outlined, size: 18),
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: () async {
                        final updated = await showCustomRolePermissionsDialog(
                          context,
                          isDark: isDark,
                          initialPermissions: customPermissions,
                          roleName: customRoleCtrl.text,
                        );
                        if (updated != null) {
                          setDialogState(() => customPermissions = updated);
                        }
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F766E)
                              .withValues(alpha: isDark ? 0.2 : 0.08),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: const Color(0xFF0F766E)
                                .withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.admin_panel_settings_outlined,
                              size: 16,
                              color: Color(0xFF0F766E),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${customPermissions.values.where((v) => v).length} permission(s) enabled',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF0F766E),
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0F766E),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'Configure',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: Text('Cancel', style: TextStyle(color: textSub)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: isSaving
                    ? null
                    : () async {
                        final effectiveRole = selectedRole == 'Custom Role'
                            ? customRoleCtrl.text.trim()
                            : selectedRole;
                        if (selectedRole == 'Custom Role' && effectiveRole.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Please enter a Custom Role Name!'),
                              backgroundColor: Colors.redAccent,
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                          return;
                        }
                        setDialogState(() => isSaving = true);
                        try {
                          final res = await ApiClient.put(
                            Uri.parse(
                              '${ApiClient.apiHost}/api/hr/employees/${emp['employee_id']}/role',
                            ),
                            headers: {'Content-Type': 'application/json'},
                            body: jsonEncode({
                              'role_name': effectiveRole,
                              'manager_module': selectedRole == 'Module Manager'
                                  ? selectedModule
                                  : null,
                              if (selectedRole == 'Custom Role')
                                'custom_permissions': customPermissions,
                            }),
                          );
                          if (!context.mounted) return;
                          if (res.statusCode == 200) {
                            Navigator.pop(ctx);
                            _fetchEmployees();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  '${emp['full_name']} role updated to $effectiveRole successfully!',
                                ),
                                backgroundColor: const Color(0xFF059669),
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                          }
                        } catch (e) {
                          setDialogState(() => isSaving = false);
                        }
                      },
                child: isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                    : const Text('Save Role Change'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildRoleRadioTile({
    required String title,
    required String subtitle,
    required String value,
    required String groupValue,
    required IconData icon,
    required Color color,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    final isSelected = value == groupValue;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isSelected
              ? color.withValues(alpha: 0.12)
              : (isDark
                    ? Colors.white.withValues(alpha: 0.03)
                    : const Color(0xFFF8FAFC)),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected
                ? color
                : (isDark ? Colors.white12 : Colors.black12),
            width: isSelected ? 1.6 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 18),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: isDark ? Colors.white60 : const Color(0xFF64748B),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
              color: isSelected
                  ? color
                  : (isDark ? Colors.white38 : Colors.black38),
              size: 20,
            ),
          ],
        ),
      ),
    );
  }

  String _resolveInitialManagerModule(dynamic emp) {
    final explicit = (emp['manager_module'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    if (explicit == 'hr' ||
        explicit == 'projects' ||
        explicit == 'inventory' ||
        explicit == 'manufacturing' ||
        explicit == 'finance') {
      return explicit;
    }
    final dept = (emp['department_name'] ?? '').toString().toLowerCase();
    if (dept.contains('it') ||
        dept.contains('tech') ||
        dept.contains('eng') ||
        dept.contains('project') ||
        dept.contains('soft')) {
      return 'projects';
    }
    if (dept.contains('invent') ||
        dept.contains('store') ||
        dept.contains('ware') ||
        dept.contains('stock')) {
      return 'inventory';
    }
    if (dept.contains('manuf') ||
        dept.contains('prod') ||
        dept.contains('plant') ||
        dept.contains('operat')) {
      return 'manufacturing';
    }
    if (dept.contains('fin') ||
        dept.contains('acc') ||
        dept.contains('bill') ||
        dept.contains('pay')) {
      return 'finance';
    }
    return 'hr';
  }

  String _getModuleName(String modKey) {
    switch (modKey) {
      case 'hr':
        return 'HR & Workforce Management';
      case 'projects':
        return 'Projects & Engineering';
      case 'inventory':
        return 'Inventory & Warehouse';
      case 'manufacturing':
        return 'Manufacturing & Production';
      case 'finance':
        return 'Finance & Accounts';
      default:
        return 'HR & Workforce Management';
    }
  }

  Future<String?> _showModuleSelectionModal(
    BuildContext context,
    String currentMod,
  ) async {
    final isDark = ThemeController.isDarkMode.value;
    String tempSelected = currentMod;
    final modules = [
      {
        'key': 'hr',
        'title': 'HR & Workforce Management',
        'desc': 'Supervise staff directory, leaves approvals, attendance logs and punch records',
        'icon': Icons.people_alt_outlined,
        'color': const Color(0xFF10B981),
      },
      {
        'key': 'projects',
        'title': 'Projects & Engineering',
        'desc': 'Create & manage projects, assign tasks to workers, kanban workflows & timesheets',
        'icon': Icons.assignment_outlined,
        'color': const Color(0xFF3B82F6),
      },
      {
        'key': 'inventory',
        'title': 'Inventory & Warehouse',
        'desc': 'Track stock levels, monitor material requisitions and inward/outward records',
        'icon': Icons.inventory_2_outlined,
        'color': const Color(0xFFF59E0B),
      },
      {
        'key': 'manufacturing',
        'title': 'Manufacturing & Production',
        'desc': 'Bill of materials (BOM), production work orders, plant scheduling & scrap control',
        'icon': Icons.precision_manufacturing_outlined,
        'color': const Color(0xFF8B5CF6),
      },
      {
        'key': 'finance',
        'title': 'Finance & Accounts',
        'desc': 'Review financial statements, manage appraisals, salary increments & payroll audit logs',
        'icon': Icons.account_balance_wallet_outlined,
        'color': const Color(0xFF06B6D4),
      },
    ];

    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogCtx, setModalState) {
            return Dialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 24,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981)
                                  .withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.manage_accounts_outlined,
                              color: Color(0xFF10B981),
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Select Operational Module',
                                  style: TextStyle(
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.bold,
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Assign this Module Manager strictly to their supervisory domain',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: isDark
                                        ? Colors.white60
                                        : Colors.black54,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close, size: 20),
                            color: isDark ? Colors.white54 : Colors.black45,
                            onPressed: () => Navigator.pop(ctx, tempSelected),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Flexible(
                        child: SingleChildScrollView(
                          child: Column(
                            children: modules.map((m) {
                              final isSelected = tempSelected == m['key'];
                              final modColor = m['color'] as Color;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: InkWell(
                                  onTap: () {
                                    setModalState(
                                      () => tempSelected = m['key'] as String,
                                    );
                                    Navigator.pop(ctx, m['key'] as String);
                                  },
                                  borderRadius: BorderRadius.circular(12),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 150),
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? modColor.withValues(
                                              alpha: isDark ? 0.2 : 0.08,
                                            )
                                          : (isDark
                                                ? Colors.white.withValues(
                                                    alpha: 0.04,
                                                  )
                                                : const Color(0xFFF8FAFC)),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: isSelected
                                            ? modColor
                                            : (isDark
                                                  ? Colors.white10
                                                  : Colors.black12),
                                        width: isSelected ? 1.8 : 1.0,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(9),
                                          decoration: BoxDecoration(
                                            color: modColor.withValues(
                                              alpha: 0.15,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                          ),
                                          child: Icon(
                                            m['icon'] as IconData,
                                            color: modColor,
                                            size: 19,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Text(
                                                    m['title'] as String,
                                                    style: TextStyle(
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: isDark
                                                          ? Colors.white
                                                          : const Color(
                                                              0xFF0F172A,
                                                            ),
                                                    ),
                                                  ),
                                                  if (isSelected) ...[
                                                    const SizedBox(width: 8),
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 6,
                                                            vertical: 2,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: modColor,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              4,
                                                            ),
                                                      ),
                                                      child: const Text(
                                                        'SELECTED',
                                                        style: TextStyle(
                                                          fontSize: 9,
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          color: Colors.white,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                m['desc'] as String,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: isDark
                                                      ? Colors.white60
                                                      : Colors.black54,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Icon(
                                          isSelected
                                              ? Icons.radio_button_checked
                                              : Icons.radio_button_off,
                                          color: isSelected
                                              ? modColor
                                              : (isDark
                                                    ? Colors.white30
                                                    : Colors.black26),
                                          size: 19,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          ElevatedButton(
                            onPressed: () => Navigator.pop(ctx, tempSelected),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF10B981),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 10,
                              ),
                            ),
                            child: const Text('Confirm Module Selection'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showLifecycleDialog(dynamic emp) {
    if (!_canManageStaff) return;
    final isDark = ThemeController.isDarkMode.value;
    final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final reasonCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: dialogBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(
              Icons.shield_outlined,
              color: Color(0xFF10B981),
              size: 24,
            ),
            const SizedBox(width: 10),
            Text(
              'Manage Access & Lifecycle',
              style: TextStyle(
                color: titleColor,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Employee: ${emp['full_name']} (${emp['emp_code']})',
              style: TextStyle(
                color: titleColor,
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
            Text(
              'Current Status: ${(emp['status'] ?? 'active').toString().toUpperCase()}',
              style: TextStyle(
                color: isDark ? Colors.white60 : Colors.black54,
                fontSize: 12.5,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: reasonCtrl,
              style: TextStyle(
                color: isDark ? Colors.white : const Color(0xFF0F172A),
                fontSize: 13,
              ),
              decoration: InputDecoration(
                hintText: 'Reason for action (e.g. Resigned / Disciplinary / Resumed work)',
                hintStyle: TextStyle(
                  color: isDark ? Colors.white30 : Colors.black38,
                  fontSize: 12,
                ),
                filled: true,
                fillColor: isDark
                    ? Colors.white.withValues(alpha: 0.05)
                    : const Color(0xFFF1F5F9),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Choose Action:',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.grey,
              ),
            ),
            const SizedBox(height: 10),

            // Button 1: Re-Activate (non-draft only; drafts must be completed in Edit Employee)
            if (emp['status'] != 'active' && emp['status'] != 'draft')
              ListTile(
                dense: true,
                tileColor: const Color(0xFF10B981).withValues(alpha: 0.1),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                leading: const Icon(
                  Icons.check_circle_outline,
                  color: Color(0xFF10B981),
                ),
                title: const Text(
                  'Re-Activate Employee',
                  style: TextStyle(
                    color: Color(0xFF10B981),
                    fontWeight: FontWeight.bold,
                  ),
                ),
                subtitle: const Text(
                  'Restore system login and active workplace status',
                  style: TextStyle(fontSize: 11),
                ),
                onTap: () => _updateStatusApi(
                  emp['employee_id'],
                  'active',
                  reasonCtrl.text.trim(),
                  ctx,
                ),
              ),

            // Button 2: Suspend / Ban
            if (emp['status'] == 'active') ...[
              ListTile(
                dense: true,
                tileColor: const Color(0xFFF59E0B).withValues(alpha: 0.1),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                leading: const Icon(
                  Icons.lock_person_outlined,
                  color: Color(0xFFF59E0B),
                ),
                title: const Text(
                  'Suspend / Ban System Access',
                  style: TextStyle(
                    color: Color(0xFFF59E0B),
                    fontWeight: FontWeight.bold,
                  ),
                ),
                subtitle: const Text(
                  'Temporarily lock out from mobile app and portal',
                  style: TextStyle(fontSize: 11),
                ),
                onTap: () => _updateStatusApi(
                  emp['employee_id'],
                  'suspended',
                  reasonCtrl.text.trim(),
                  ctx,
                ),
              ),
              const SizedBox(height: 8),

              // Button 3: Terminate
              ListTile(
                dense: true,
                tileColor: Colors.redAccent.withValues(alpha: 0.1),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                leading: const Icon(
                  Icons.person_off_outlined,
                  color: Colors.redAccent,
                ),
                title: const Text(
                  'Terminate Employment (Exit)',
                  style: TextStyle(
                    color: Colors.redAccent,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                subtitle: const Text(
                  'Permanently relieve from company and revoke credentials',
                  style: TextStyle(fontSize: 11),
                ),
                onTap: () => _updateStatusApi(
                  emp['employee_id'],
                  'terminated',
                  reasonCtrl.text.trim(),
                  ctx,
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  Future<void> _updateStatusApi(
    int empId,
    String status,
    String reason,
    BuildContext ctx,
  ) async {
    Navigator.pop(ctx);
    try {
      final res = await ApiClient.put(
        Uri.parse('${ApiClient.apiHost}/api/hr/employees/$empId/status'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'status': status, 'exit_reason': reason}),
      );

      final data = jsonDecode(res.body);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(data['message'] ?? 'Status updated'),
            backgroundColor: status == 'active'
                ? const Color(0xFF059669)
                : (status == 'suspended'
                      ? const Color(0xFFD97706)
                      : Colors.redAccent),
            behavior: SnackBarBehavior.floating,
          ),
        );
        _fetchEmployees();
      }
    } catch (_) {}
  }

  // 6. DEACTIVATE / REACTIVATE EMPLOYEE (replaces permanent delete)
  void _confirmDelete(int empId, String name) {
    if (!_canManageStaff) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Deactivate Employee?'),
        content: Text(
          'Deactivate $name? Their records will be preserved and you can reactivate them anytime.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFD97706),
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              await ApiClient.delete(
                Uri.parse('${ApiClient.apiHost}/api/hr/employees/$empId'),
              );
              _fetchEmployees();
            },
            child: const Text('Deactivate'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeController.isDarkMode.value;
    final isMobile = MediaQuery.of(context).size.width < 650;
    final cardBg = isDark ? Colors.black.withValues(alpha: 0.5) : Colors.white;
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark
        ? Colors.white.withValues(alpha: 0.6)
        : const Color(0xFF475569);
    final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);

    if (_selfProfileOnly) {
      if (!_isLoading && _ownEmployeeId != null) {
        return EmployeeDetailsScreen(
          employeeId: _ownEmployeeId,
          selfProfileOnly: true,
        );
      }
      return Scaffold(
        body: BotanicalBackground(
          cleanDesktop: MediaQuery.sizeOf(context).width >= 900,
          showThemeToggle: false,
          child: SafeArea(
            child: Center(
              child: _isLoading
                  ? const CircularProgressIndicator(color: Color(0xFF059669))
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Your employee profile is not linked yet. Please contact HR.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: textTitle, fontSize: 14),
                      ),
                    ),
            ),
          ),
        ),
      );
    }

    final mainScroll = SafeArea(
      child: CustomScrollView(
        slivers: [
          // 1. TOP HEADER BANNER (Responsive Mobile Layout)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isMobile = constraints.maxWidth < 650;

                  if (isMobile) {
                    final mobileOnboardButton = _canManageStaff
                        ? ElevatedButton.icon(
                            icon: const Icon(Icons.add_rounded, size: 16),
                            label: const Text(
                              'Onboard',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF059669),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              minimumSize: const Size(0, 34),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: _openAddEmployeeScreen,
                          )
                        : null;

                    return Row(
                      children: [
                        if (Navigator.canPop(context)) ...[
                          IconButton(
                            icon: Icon(
                              Icons.arrow_back_rounded,
                              size: 21,
                              color: textTitle,
                            ),
                            onPressed: () {
                              if (Navigator.canPop(context))
                                Navigator.pop(context);
                            },
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Staff Directory',
                                style: TextStyle(
                                  color: textTitle,
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.bold,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                '${_employees.length} Staff • Status & Access',
                                style: TextStyle(color: textSub, fontSize: 11),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        if (mobileOnboardButton != null) ...[
                          const SizedBox(width: 8),
                          mobileOnboardButton,
                        ],
                      ],
                    );
                  }

                  return Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'HR & Employee Lifecycle Directory',
                              style: TextStyle(
                                color: textTitle,
                                fontSize: 19,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              '${_employees.length} Staff on Roster • Manage Status, Access & Terminations',
                              style: TextStyle(color: textSub, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),

          // 2. UNIFIED FILTER BAR: Compact Search + Department Dropdown + Status Chips/Dropdown
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 22),
              child: isMobile
                  ? Row(
                      children: [
                        Expanded(
                          flex: 4,
                          child: Container(
                            height: 36,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.05)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: cardBorder, width: 1.1),
                            ),
                            child: TextField(
                              controller: _searchController,
                              onChanged: (val) =>
                                  setState(() => _searchQuery = val),
                              style: TextStyle(color: textTitle, fontSize: 12),
                              textAlignVertical: TextAlignVertical.center,
                              decoration: InputDecoration(
                                hintText: 'Search staff...',
                                hintStyle: TextStyle(
                                  color: textSub.withValues(alpha: 0.65),
                                  fontSize: 11.5,
                                ),
                                prefixIcon: const Icon(
                                  Icons.search_rounded,
                                  color: Color(0xFF10B981),
                                  size: 16,
                                ),
                                prefixIconConstraints: const BoxConstraints(
                                  minWidth: 30,
                                  minHeight: 30,
                                ),
                                suffixIcon: _searchQuery.isNotEmpty
                                    ? IconButton(
                                        icon: Icon(
                                          Icons.clear_rounded,
                                          color: textSub,
                                          size: 14,
                                        ),
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(
                                          minWidth: 26,
                                          minHeight: 26,
                                        ),
                                        onPressed: () {
                                          _searchController.clear();
                                          setState(() => _searchQuery = '');
                                        },
                                      )
                                    : null,
                                border: InputBorder.none,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 0,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          flex: 3,
                          child: _buildDepartmentDropdown(
                            isDark,
                            cardBorder,
                            textTitle,
                            isCompact: true,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          flex: 3,
                          child: _buildStatusDropdown(
                            isDark,
                            cardBorder,
                            textTitle,
                          ),
                        ),
                      ],
                    )
                  : Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              Container(
                                width: 250,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.05)
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: cardBorder,
                                    width: 1.1,
                                  ),
                                ),
                                child: TextField(
                                  controller: _searchController,
                                  onChanged: (val) =>
                                      setState(() => _searchQuery = val),
                                  style: TextStyle(
                                    color: textTitle,
                                    fontSize: 12.5,
                                  ),
                                  textAlignVertical: TextAlignVertical.center,
                                  decoration: InputDecoration(
                                    hintText: 'Search staff...',
                                    hintStyle: TextStyle(
                                      color: textSub.withValues(alpha: 0.65),
                                      fontSize: 12,
                                    ),
                                    prefixIcon: const Icon(
                                      Icons.search_rounded,
                                      color: Color(0xFF10B981),
                                      size: 17,
                                    ),
                                    prefixIconConstraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    suffixIcon: _searchQuery.isNotEmpty
                                        ? IconButton(
                                            icon: Icon(
                                              Icons.clear_rounded,
                                              color: textSub,
                                              size: 15,
                                            ),
                                            onPressed: () {
                                              _searchController.clear();
                                              setState(() => _searchQuery = '');
                                            },
                                          )
                                        : null,
                                    border: InputBorder.none,
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 0,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              // Sleek Department Dropdown
                              _buildDepartmentDropdown(
                                isDark,
                                cardBorder,
                                textTitle,
                              ),
                              const SizedBox(width: 10),
                              Container(
                                width: 1.2,
                                height: 26,
                                color: cardBorder.withValues(alpha: 0.6),
                              ),
                              const SizedBox(width: 10),

                              // Status Filter Chips
                              _buildFilterChip(
                                'ALL',
                                'All Status ($_departmentFilteredCount)',
                                isDark,
                              ),
                              const SizedBox(width: 8),
                              _buildFilterChip(
                                'active',
                                'Active',
                                isDark,
                                color: const Color(0xFF10B981),
                              ),
                              const SizedBox(width: 8),
                              _buildFilterChip(
                                'draft',
                                'Draft',
                                isDark,
                                color: const Color(0xFF3B82F6),
                              ),
                              const SizedBox(width: 8),
                              _buildFilterChip(
                                'suspended',
                                'Access Banned',
                                isDark,
                                color: const Color(0xFFF59E0B),
                              ),
                              const SizedBox(width: 8),
                              _buildFilterChip(
                                'terminated',
                                'Terminated',
                                isDark,
                                color: Colors.redAccent,
                              ),
                            ],
                          ),
                        ),
                        if (_canManageStaff)
                          ElevatedButton.icon(
                            icon: const Icon(Icons.person_add_alt_1, size: 15),
                            label: const Text(
                              'Onboard Employee',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF059669),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 9,
                              ),
                            ),
                            onPressed: _openAddEmployeeScreen,
                          ),
                      ],
                    ),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 12)),

          // 3. EMPLOYEE CARDS LIST (Fully Scrollable Slivers)
          if (_isLoading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: CircularProgressIndicator(color: Color(0xFF10B981)),
              ),
            )
          else if (_filteredEmployees.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.people_outline,
                      size: 60,
                      color: textSub.withValues(alpha: 0.4),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _searchQuery.isNotEmpty
                          ? 'No staff found matching "$_searchQuery"'
                          : (_selectedDepartmentId != null
                                ? 'No ${_selectedFilter != 'ALL' ? _selectedFilter : ''} staff in ${_selectedDepartmentId == -1 ? "Unassigned" : (_availableDepartments.firstWhere((d) => d['id'] == _selectedDepartmentId, orElse: () => {'name': 'selected department'})['name'])}'
                                : 'No $_selectedFilter employees found'),
                      style: TextStyle(
                        color: textTitle,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    if (_searchQuery.isNotEmpty ||
                        _selectedDepartmentId != null ||
                        _selectedFilter != 'ALL') ...[
                      const SizedBox(height: 8),
                      TextButton.icon(
                        icon: const Icon(Icons.clear_rounded, size: 16),
                        label: const Text('Reset All Filters'),
                        onPressed: () {
                          _searchController.clear();
                          setState(() {
                            _searchQuery = '';
                            _selectedFilter = 'ALL';
                            _selectedDepartmentId = null;
                          });
                        },
                      ),
                    ],
                  ],
                ),
              ),
            )
          else if (!isMobile)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 40),
              sliver: SliverToBoxAdapter(
                child: _buildDesktopEmployeeTable(
                  isDark,
                  cardBg,
                  cardBorder,
                  textTitle,
                  textSub,
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                isMobile ? 12 : 22,
                0,
                isMobile ? 12 : 22,
                28,
              ),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final emp = _filteredEmployees[index];
                  final status = (emp['status'] ?? 'active')
                      .toString()
                      .toLowerCase();

                  Color statusColor = const Color(0xFF10B981);
                  String statusLabel = 'ACTIVE';
                  IconData statusIcon = Icons.check_circle_outline;

                  if (status == 'draft') {
                    statusColor = const Color(0xFF3B82F6);
                    statusLabel = 'DRAFT';
                    statusIcon = Icons.edit_note_rounded;
                  } else if (status == 'suspended') {
                    statusColor = const Color(0xFFF59E0B);
                    statusLabel = 'ACCESS BANNED';
                    statusIcon = Icons.lock_person_outlined;
                  } else if (status == 'terminated') {
                    statusColor = Colors.redAccent;
                    statusLabel = 'TERMINATED';
                    statusIcon = Icons.person_off_outlined;
                  }

                  return Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                        child: Container(
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: cardBorder, width: 1.2),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(
                                  alpha: isDark ? 0.25 : 0.04,
                                ),
                                blurRadius: 16,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(16),
                              // 👈 Member card click - Ab Permission Protected hai!
                              onTap: () {
                                final isOwnProfile =
                                    _currentUserId != null &&
                                    _currentUserId == emp['user_id'];

                                // Agar Super Admin hai, ya permission mili hai, ya apna khud ka profile hai:
                                if (_canViewLifecycle || isOwnProfile) {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => EmployeeDetailsScreen(
                                        employeeId: emp['employee_id'],
                                      ),
                                    ),
                                  );
                                } else {
                                  // Bina permission ke access block:
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Access Denied: You can not have access',
                                      ),
                                      backgroundColor: Colors.redAccent,
                                      behavior: SnackBarBehavior.floating,
                                    ),
                                  );
                                }
                              },
                              child: Builder(
                                builder: (context) {
                                  final isMobileCard =
                                      MediaQuery.of(context).size.width < 650;
                                  final roleName =
                                      (emp['role_name'] ??
                                              emp['role'] ??
                                              'Employee')
                                          .toString();
                                  Color roleColor;
                                  Color roleBg;
                                  IconData roleIcon;
                                  if (roleName.toLowerCase().contains(
                                    'admin',
                                  )) {
                                    roleColor = const Color(0xFF8B5CF6);
                                    roleBg = const Color(0xFF8B5CF6)
                                        .withValues(alpha: 0.15);
                                    roleIcon =
                                        Icons.admin_panel_settings_rounded;
                                  } else if (roleName.toLowerCase().contains(
                                    'manager',
                                  )) {
                                    roleColor = const Color(0xFF2563EB);
                                    roleBg = const Color(0xFF2563EB)
                                        .withValues(alpha: 0.15);
                                    roleIcon = Icons.manage_accounts_rounded;
                                  } else {
                                    roleColor = const Color(0xFF059669);
                                    roleBg = const Color(0xFF059669)
                                        .withValues(alpha: 0.12);
                                    roleIcon = Icons.badge_outlined;
                                  }

                                  if (isMobileCard) {
                                    // Clean Mobile Card Layout
                                    return Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 12,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          // 1. Top Row: Avatar + Name/Role + Status Pill
                                          Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.center,
                                            children: [
                                              CircleAvatar(
                                                radius: 18,
                                                backgroundColor: statusColor
                                                    .withValues(alpha: 0.14),
                                                child: Text(
                                                  (emp['full_name'] != null &&
                                                          emp['full_name']
                                                              .toString()
                                                              .isNotEmpty)
                                                      ? emp['full_name'][0]
                                                            .toUpperCase()
                                                      : 'E',
                                                  style: TextStyle(
                                                    color: statusColor,
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 14,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      emp['full_name'] ??
                                                          'Staff',
                                                      style: TextStyle(
                                                        color: textTitle,
                                                        fontSize: 14.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      '${emp['designation'] ?? 'Staff'} • ${emp['department_name'] ?? 'Unassigned'}',
                                                      style: TextStyle(
                                                        color: textSub,
                                                        fontSize: 11.5,
                                                      ),
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 3,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: statusColor.withValues(
                                                    alpha: 0.12,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(20),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Container(
                                                      width: 5,
                                                      height: 5,
                                                      decoration: BoxDecoration(
                                                        color: statusColor,
                                                        shape: BoxShape.circle,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 4),
                                                    Text(
                                                      statusLabel,
                                                      style: TextStyle(
                                                        color: statusColor,
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),

                                          const SizedBox(height: 8),

                                          // 2. Subtle single-line meta (Role + Code)
                                          Row(
                                            children: [
                                              Icon(
                                                roleIcon,
                                                size: 12,
                                                color: roleColor,
                                              ),
                                              const SizedBox(width: 4),
                                              Flexible(
                                                child: Text(
                                                  roleName,
                                                  style: TextStyle(
                                                    color: roleColor,
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                              if ((emp['emp_code'] ?? '')
                                                  .toString()
                                                  .isNotEmpty) ...[
                                                Text(
                                                  '  •  ',
                                                  style: TextStyle(
                                                    color: textSub.withValues(
                                                      alpha: 0.5,
                                                    ),
                                                    fontSize: 11,
                                                  ),
                                                ),
                                                Text(
                                                  emp['emp_code'].toString(),
                                                  style: TextStyle(
                                                    color: textSub,
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),

                                          if (status == 'terminated' &&
                                              emp['exit_reason'] != null) ...[
                                            const SizedBox(height: 5),
                                            Text(
                                              'Exit: "${emp['exit_reason']}"',
                                              style: const TextStyle(
                                                color: Colors.redAccent,
                                                fontSize: 11,
                                                fontStyle: FontStyle.italic,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],

                                          const SizedBox(height: 10),
                                          Divider(
                                            height: 1,
                                            color: isDark
                                                ? Colors.white10
                                                : Colors.black.withValues(
                                                    alpha: 0.06,
                                                  ),
                                          ),
                                          const SizedBox(height: 8),

                                          // 3. Bottom Strip: View Profile + Action Buttons
                                          Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceBetween,
                                            children: [
                                              const Row(
                                                children: [
                                                  Text(
                                                    'View Profile',
                                                    style: TextStyle(
                                                      color: Color(0xFF059669),
                                                      fontSize: 11.5,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                  SizedBox(width: 3),
                                                  Icon(
                                                    Icons
                                                        .arrow_forward_ios_rounded,
                                                    color: Color(0xFF059669),
                                                    size: 10,
                                                  ),
                                                ],
                                              ),
                                              if (_canManageStaff)
                                                Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    InkWell(
                                                      onTap: () =>
                                                          _showChangeRoleDialog(
                                                            emp,
                                                          ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            6,
                                                          ),
                                                      child: Container(
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              horizontal: 8,
                                                              vertical: 5,
                                                            ),
                                                        decoration: BoxDecoration(
                                                          color:
                                                              const Color(
                                                                0xFF2563EB,
                                                              ).withValues(
                                                                alpha: 0.1,
                                                              ),
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                6,
                                                              ),
                                                        ),
                                                        child: const Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Icon(
                                                              Icons
                                                                  .manage_accounts_rounded,
                                                              size: 13,
                                                              color: Color(
                                                                0xFF2563EB,
                                                              ),
                                                            ),
                                                            SizedBox(width: 4),
                                                            Text(
                                                              'Role',
                                                              style: TextStyle(
                                                                color: Color(
                                                                  0xFF2563EB,
                                                                ),
                                                                fontSize: 11,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 6),
                                                    InkWell(
                                                      onTap: () =>
                                                          _showLifecycleDialog(
                                                            emp,
                                                          ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            6,
                                                          ),
                                                      child: Container(
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              horizontal: 8,
                                                              vertical: 5,
                                                            ),
                                                        decoration: BoxDecoration(
                                                          color:
                                                              const Color(
                                                                0xFF10B981,
                                                              ).withValues(
                                                                alpha: 0.1,
                                                              ),
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                6,
                                                              ),
                                                        ),
                                                        child: const Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Icon(
                                                              Icons
                                                                  .shield_outlined,
                                                              size: 13,
                                                              color: Color(
                                                                0xFF10B981,
                                                              ),
                                                            ),
                                                            SizedBox(width: 4),
                                                            Text(
                                                              'Access',
                                                              style: TextStyle(
                                                                color: Color(
                                                                  0xFF10B981,
                                                                ),
                                                                fontSize: 11,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 6),
                                                    InkWell(
                                                      onTap: () =>
                                                          _confirmDelete(
                                                            emp['employee_id'],
                                                            emp['full_name'] ??
                                                                'Employee',
                                                          ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            6,
                                                          ),
                                                      child: Container(
                                                        padding:
                                                            const EdgeInsets.all(
                                                              5,
                                                            ),
                                                        decoration: BoxDecoration(
                                                          color: Colors
                                                              .redAccent
                                                              .withValues(
                                                                alpha: 0.1,
                                                              ),
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                6,
                                                              ),
                                                        ),
                                                        child: const Icon(
                                                          Icons
                                                              .delete_outline_rounded,
                                                          size: 14,
                                                          color:
                                                              Colors.redAccent,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    );
                                  }

                                  // 💻 DESKTOP CARD LAYOUT (Wide Row)
                                  return Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Row(
                                      children: [
                                        CircleAvatar(
                                          radius: 22,
                                          backgroundColor: statusColor
                                              .withValues(alpha: 0.15),
                                          child: Icon(
                                            statusIcon,
                                            color: statusColor,
                                            size: 22,
                                          ),
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Wrap(
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                spacing: 8,
                                                runSpacing: 4,
                                                children: [
                                                  Text(
                                                    emp['full_name'] ?? 'Staff',
                                                    style: TextStyle(
                                                      color: textTitle,
                                                      fontSize: 15,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                    ),
                                                  ),
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 7,
                                                          vertical: 2,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: const Color(
                                                        0xFF0284C7,
                                                      ).withValues(alpha: 0.12),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            6,
                                                          ),
                                                    ),
                                                    child: Text(
                                                      emp['emp_code'] ??
                                                          'EMP-00',
                                                      style: const TextStyle(
                                                        color: Color(
                                                          0xFF0284C7,
                                                        ),
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                      ),
                                                    ),
                                                  ),
                                                  // Role Badge
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 8,
                                                          vertical: 2,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: roleBg,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            6,
                                                          ),
                                                      border: Border.all(
                                                        color: roleColor
                                                            .withValues(
                                                              alpha: 0.35,
                                                            ),
                                                      ),
                                                    ),
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Icon(
                                                          roleIcon,
                                                          size: 12,
                                                          color: roleColor,
                                                        ),
                                                        const SizedBox(
                                                          width: 4,
                                                        ),
                                                        Text(
                                                          roleName,
                                                          style: TextStyle(
                                                            color: roleColor,
                                                            fontSize: 10.5,
                                                            fontWeight:
                                                                FontWeight.bold,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 8,
                                                          vertical: 2,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: statusColor
                                                          .withValues(
                                                            alpha: 0.15,
                                                          ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            6,
                                                          ),
                                                      border: Border.all(
                                                        color: statusColor
                                                            .withValues(
                                                              alpha: 0.3,
                                                            ),
                                                      ),
                                                    ),
                                                    child: Text(
                                                      statusLabel,
                                                      style: TextStyle(
                                                        color: statusColor,
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 5),
                                              Text(
                                                'Role: $roleName • Designation: ${emp['designation'] ?? 'Staff'} • ${emp['department_name'] ?? 'Manufacturing Operations'}',
                                                style: TextStyle(
                                                  color: textSub,
                                                  fontSize: 12,
                                                ),
                                              ),
                                              if (emp['phone'] != null &&
                                                  emp['phone']
                                                      .toString()
                                                      .isNotEmpty) ...[
                                                const SizedBox(height: 2),
                                                Text(
                                                  '📞 ${emp['phone']} • ✉️ ${emp['email'] ?? 'N/A'}',
                                                  style: TextStyle(
                                                    color: textSub,
                                                    fontSize: 11.5,
                                                  ),
                                                ),
                                              ],
                                              if (status == 'terminated' &&
                                                  emp['exit_reason'] !=
                                                      null) ...[
                                                const SizedBox(height: 4),
                                                Text(
                                                  'Exit Reason: "${emp['exit_reason']}"',
                                                  style: const TextStyle(
                                                    color: Colors.redAccent,
                                                    fontSize: 11,
                                                    fontStyle: FontStyle.italic,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                        if (_canManageStaff) ...[
                                          IconButton(
                                            icon: const Icon(
                                              Icons.manage_accounts_outlined,
                                              color: Color(0xFF2563EB),
                                              size: 19,
                                            ),
                                            padding: EdgeInsets.zero,
                                            constraints: const BoxConstraints(
                                              minWidth: 30,
                                              minHeight: 30,
                                            ),
                                            tooltip: 'Promote / Change Role (Admin, Manager, Employee)',
                                            onPressed: () =>
                                                _showChangeRoleDialog(emp),
                                          ),
                                          const SizedBox(width: 4),
                                          IconButton(
                                            icon: const Icon(
                                              Icons.shield_outlined,
                                              color: Color(0xFF10B981),
                                              size: 18,
                                            ),
                                            onPressed: () =>
                                                _showLifecycleDialog(emp),
                                          ),
                                          const SizedBox(width: 4),
                                          IconButton(
                                            icon: const Icon(
                                              Icons.delete_outline,
                                              color: Colors.redAccent,
                                              size: 18,
                                            ),
                                            onPressed: () => _confirmDelete(
                                              emp['employee_id'],
                                              emp['full_name'] ?? 'Employee',
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }, childCount: _filteredEmployees.length),
              ),
            ),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: isDark ? null : Colors.white,
      body: isDark
          ? BotanicalBackground(
              cleanDesktop: MediaQuery.sizeOf(context).width >= 900,
              showThemeToggle: false,
              child: mainScroll,
            )
          : mainScroll,
    );
  }

  Widget _buildDesktopEmployeeTable(
    bool isDark,
    Color cardBg,
    Color cardBorder,
    Color textTitle,
    Color textSub,
  ) {
    final headerBg = isDark
        ? Colors.white.withValues(alpha: 0.04)
        : const Color(0xFFCBD5E1);
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : const Color(0xFFCBD5E1);
    final outerBorder = isDark ? cardBorder : const Color(0xFF94A3B8);

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: outerBorder, width: 1.1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.08),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // Table Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
            decoration: BoxDecoration(
              color: headerBg,
              border: Border(bottom: BorderSide(color: dividerColor)),
            ),
            child: Row(
              children: [
                Expanded(
                  flex: 4,
                  child: Text(
                    'Name',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: textSub,
                    ),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Text(
                    'Department',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: textSub,
                    ),
                  ),
                ),
                // Expanded(
                //   flex: 2,
                //   child: Text(
                //     'Monthly gross',
                //     style: TextStyle(
                //       fontSize: 12.5,
                //       fontWeight: FontWeight.w600,
                //       color: textSub,
                //     ),
                //   ),
                // ),
                if (_canManageStaff)
                  SizedBox(
                    width: 156,
                    child: Text(
                      'Actions',
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: textSub,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          // Table Rows
          ..._filteredEmployees.asMap().entries.map((entry) {
            final idx = entry.key;
            final emp = entry.value;
            final fullName = (emp['full_name'] ?? 'Staff').toString().trim();
            final parts = fullName
                .split(RegExp(r'\s+'))
                .where((p) => p.isNotEmpty)
                .toList();
            final initials = parts.length >= 2
                ? '${parts[0][0]}${parts[1][0]}'.toUpperCase()
                : (fullName.isNotEmpty
                      ? fullName
                            .substring(0, fullName.length >= 2 ? 2 : 1)
                            .toUpperCase()
                      : 'E');
            final designation = (emp['designation'] ?? 'Staff').toString();
            final department = (emp['department_name'] ?? '-').toString();
            final salaryVal =
                double.tryParse('${emp['salary_base'] ?? 0}') ?? 0;
            final salaryText = '₹${salaryVal.toStringAsFixed(0)}';
            final status = (emp['status'] ?? 'active').toString().toLowerCase();
            final isTerminated = status == 'terminated';
            final isSuspended = status == 'suspended';
            final isDraft = status == 'draft';
            final accentColor = isTerminated
                ? Colors.redAccent
                : (isSuspended
                      ? const Color(0xFFD97706)
                      : (isDraft
                            ? const Color(0xFF3B82F6)
                            : const Color(0xFF059669)));
            final rowBg = isTerminated
                ? Colors.red.withValues(alpha: isDark ? 0.12 : 0.045)
                : (isSuspended
                      ? Colors.orange.withValues(alpha: isDark ? 0.12 : 0.055)
                      : (isDraft
                            ? Colors.blue.withValues(alpha: isDark ? 0.12 : 0.045)
                            : Colors.transparent));

            return Material(
              color: rowBg,
              child: InkWell(
                onTap: () {
                  final isOwnProfile =
                      _currentUserId != null &&
                      _currentUserId == emp['user_id'];
                  if (_canViewLifecycle || isOwnProfile) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => EmployeeDetailsScreen(
                          employeeId: emp['employee_id'],
                        ),
                      ),
                    );
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Access Denied: You can not have access'),
                        backgroundColor: Colors.redAccent,
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      left: BorderSide(
                        color: (isTerminated || isSuspended || isDraft)
                            ? accentColor
                            : Colors.transparent,
                        width: 3,
                      ),
                      bottom: idx < _filteredEmployees.length - 1
                          ? BorderSide(color: dividerColor)
                          : BorderSide.none,
                    ),
                  ),
                  child: Row(
                    children: [
                      // Name + Designation
                      Expanded(
                        flex: 4,
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 18,
                              backgroundColor: accentColor.withValues(
                                alpha: 0.12,
                              ),
                              child: Text(
                                initials,
                                style: TextStyle(
                                  color: accentColor,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          fullName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: textTitle,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      if (isTerminated || isSuspended || isDraft) ...[
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: accentColor.withValues(
                                              alpha: 0.12,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              5,
                                            ),
                                          ),
                                          child: Text(
                                            isTerminated
                                                ? 'TERMINATED'
                                                : (isSuspended
                                                      ? 'SUSPENDED'
                                                      : 'DRAFT'),
                                            style: TextStyle(
                                              color: accentColor,
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    designation,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: textSub,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Department
                      Expanded(
                        flex: 3,
                        child: Text(
                          department,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textTitle, fontSize: 13),
                        ),
                      ),
                      // Monthly Gross
                      // Expanded(
                      //   flex: 2,
                      //   child: Text(
                      //     salaryText,
                      //     style: TextStyle(
                      //       color: textTitle,
                      //       fontSize: 13.5,
                      //       fontWeight: FontWeight.w600,
                      //     ),
                      //   ),
                      // ),
                      // 3 Action Icons
                      if (_canManageStaff)
                        SizedBox(
                          width: 156,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              IconButton(
                                icon: const Icon(
                                  Icons.manage_accounts_outlined,
                                  color: Color(0xFF2563EB),
                                  size: 19,
                                ),
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 32,
                                  minHeight: 32,
                                ),
                                tooltip: 'Promote / Change Role',
                                onPressed: () => _showChangeRoleDialog(emp),
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                icon: const Icon(
                                  Icons.shield_outlined,
                                  color: Color(0xFF10B981),
                                  size: 18,
                                ),
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 32,
                                  minHeight: 32,
                                ),
                                tooltip: 'Status & Access',
                                onPressed: () => _showLifecycleDialog(emp),
                              ),
                              const SizedBox(width: 4),
                              // IconButton(
                              //   icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 18),
                              //   visualDensity: VisualDensity.compact,
                              //   padding: EdgeInsets.zero,
                              //   constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                              //   tooltip: 'Delete Employee',
                              //   onPressed: () => _confirmDelete(emp['employee_id'], emp['full_name'] ?? 'Employee'),
                              // ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildFilterChip(
    String filterKey,
    String label,
    bool isDark, {
    Color? color,
  }) {
    final isSelected = _selectedFilter == filterKey;
    final activeColor = color ?? const Color(0xFF059669);

    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      selectedColor: activeColor.withValues(alpha: 0.2),
      backgroundColor: isDark
          ? Colors.white.withValues(alpha: 0.05)
          : Colors.white.withValues(alpha: 0.6),
      labelStyle: TextStyle(
        color: isSelected
            ? (color ?? const Color(0xFF10B981))
            : (isDark ? Colors.white70 : Colors.black87),
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        fontSize: 12,
      ),
      side: BorderSide(
        color: isSelected
            ? activeColor
            : (isDark ? Colors.white12 : Colors.black12),
      ),
      onSelected: (_) => setState(() => _selectedFilter = filterKey),
    );
  }

  Widget _buildDepartmentDropdown(
    bool isDark,
    Color cardBorder,
    Color textTitle, {
    bool isCompact = false,
  }) {
    final hasSelection = _selectedDepartmentId != null;
    const activeColor = Color(0xFF0284C7);

    // Safe lookup for valid dropdown value
    int? currentDeptValue = _selectedDepartmentId;
    final allValidValues = <int?>[
      null,
      if (_employees.any((e) => e['department_id'] == null)) -1,
      ..._availableDepartments.map((d) => d['id'] as int),
    ];
    if (!allValidValues.contains(currentDeptValue)) {
      currentDeptValue = null;
    }

    return Container(
      height: isCompact ? 36 : 38,
      padding: EdgeInsets.symmetric(horizontal: isCompact ? 8 : 10),
      decoration: BoxDecoration(
        color: isDark
            ? (hasSelection
                  ? activeColor.withValues(alpha: 0.16)
                  : Colors.white.withValues(alpha: 0.05))
            : (hasSelection
                  ? const Color(0xFFE0F2FE)
                  : Colors.white.withValues(alpha: 0.85)),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasSelection
              ? activeColor
              : (isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
          width: hasSelection ? 1.4 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.03),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int?>(
          value: currentDeptValue,
          isExpanded: isCompact,
          icon: Padding(
            padding: EdgeInsets.only(left: isCompact ? 2 : 6),
            child: Icon(
              Icons.keyboard_arrow_down_rounded,
              size: isCompact ? 16 : 18,
              color: hasSelection
                  ? activeColor
                  : (isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B)),
            ),
          ),
          dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          style: TextStyle(
            color: hasSelection
                ? (isDark ? const Color(0xFF38BDF8) : const Color(0xFF0369A1))
                : textTitle,
            fontSize: isCompact ? 11.5 : 12,
            fontWeight: hasSelection ? FontWeight.bold : FontWeight.w600,
          ),
          items: [
            DropdownMenuItem<int?>(
              value: null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!isCompact) ...[
                    Icon(
                      Icons.domain_rounded,
                      size: 15,
                      color: hasSelection
                          ? activeColor
                          : (isDark
                                ? const Color(0xFF94A3B8)
                                : const Color(0xFF64748B)),
                    ),
                    const SizedBox(width: 7),
                  ],
                  Flexible(
                    child: Text(
                      isCompact
                          ? 'All Depts'
                          : 'All Departments (${_employees.length})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            ..._availableDepartments.map((dept) {
              final deptId = dept['id'] as int;
              final count = _employees
                  .where(
                    (e) =>
                        int.tryParse(e['department_id']?.toString() ?? '') ==
                        deptId,
                  )
                  .length;
              return DropdownMenuItem<int?>(
                value: deptId,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!isCompact) ...[
                      const Icon(
                        Icons.apartment_rounded,
                        size: 15,
                        color: activeColor,
                      ),
                      const SizedBox(width: 7),
                    ],
                    Flexible(
                      child: Text(
                        isCompact
                            ? '${dept['name']}'
                            : '${dept['name']} ($count)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              );
            }),
            if (_employees.any((e) => e['department_id'] == null))
              DropdownMenuItem<int?>(
                value: -1,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!isCompact) ...[
                      const Icon(
                        Icons.help_outline_rounded,
                        size: 15,
                        color: Color(0xFF64748B),
                      ),
                      const SizedBox(width: 7),
                    ],
                    Flexible(
                      child: Text(
                        isCompact
                            ? 'Unassigned'
                            : 'Unassigned (${_employees.where((e) => e['department_id'] == null).length})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          onChanged: (val) {
            setState(() => _selectedDepartmentId = val);
          },
        ),
      ),
    );
  }

  Widget _buildStatusDropdown(bool isDark, Color cardBorder, Color textTitle) {
    final hasSelection = _selectedFilter != 'ALL';
    final Color activeColor = switch (_selectedFilter) {
      'active' => const Color(0xFF10B981),
      'draft' => const Color(0xFF3B82F6),
      'suspended' => const Color(0xFFF59E0B),
      'terminated' => Colors.redAccent,
      _ => const Color(0xFF059669),
    };

    const options = <MapEntry<String, String>>[
      MapEntry('ALL', 'All Status'),
      MapEntry('active', 'Active'),
      MapEntry('draft', 'Draft'),
      MapEntry('suspended', 'Banned'),
      MapEntry('terminated', 'Terminated'),
    ];

    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: isDark
            ? (hasSelection
                  ? activeColor.withValues(alpha: 0.16)
                  : Colors.white.withValues(alpha: 0.05))
            : (hasSelection
                  ? activeColor.withValues(alpha: 0.1)
                  : Colors.white.withValues(alpha: 0.85)),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasSelection
              ? activeColor
              : (isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
          width: hasSelection ? 1.4 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.03),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: options.any((o) => o.key == _selectedFilter)
              ? _selectedFilter
              : 'ALL',
          isExpanded: true,
          icon: Icon(
            Icons.keyboard_arrow_down_rounded,
            size: 16,
            color: hasSelection
                ? activeColor
                : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
          ),
          dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          style: TextStyle(
            color: hasSelection ? activeColor : textTitle,
            fontSize: 11.5,
            fontWeight: hasSelection ? FontWeight.bold : FontWeight.w600,
          ),
          items: options
              .map(
                (o) => DropdownMenuItem<String>(
                  value: o.key,
                  child: Text(o.value, overflow: TextOverflow.ellipsis),
                ),
              )
              .toList(),
          onChanged: (val) {
            if (val != null) {
              setState(() => _selectedFilter = val);
            }
          },
        ),
      ),
    );
  }
}
