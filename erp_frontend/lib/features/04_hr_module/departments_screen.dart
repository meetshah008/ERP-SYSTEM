import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../core/network/session_manager.dart';
import '../../core/theme/theme_controller.dart';
import '../../core/widgets/botanical_background.dart';
import 'department_details_screen.dart';
import 'employee_details_screen.dart';
import '../../core/network/api_client.dart';

class DepartmentsScreen extends StatefulWidget {
  const DepartmentsScreen({super.key});

  @override
  State<DepartmentsScreen> createState() => _DepartmentsScreenState();
}

class _DepartmentsScreenState extends State<DepartmentsScreen> {
  bool _isLoading = true;
  bool _canManageDepartments = false;
  List<dynamic> _departments = [];
  List<dynamic> _employees = [];
  int? _selectedDepartmentId;
  final GlobalKey _deptDropdownKey = GlobalKey();
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  Map<String, dynamic>? get _selectedDepartment {
    if (_selectedDepartmentId == null) return null;
    for (final d in _departments) {
      if (d is Map && int.tryParse('${d['department_id'] ?? ''}') == _selectedDepartmentId) {
        return Map<String, dynamic>.from(d);
      }
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _checkPermissions();
    _fetchData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkPermissions() async {
    final session = await SessionManager.getUserSession();
    final isSuper = session['role'] == 'Super Admin';
    final hasPerm = isSuper || await SessionManager.hasPermission('hr_manage_departments');
    if (mounted) setState(() => _canManageDepartments = hasPerm);
  }

  Future<void> _fetchData() async {
    setState(() => _isLoading = true);
    try {
      final deptRes = await ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/hr/departments?include_inactive=1'));
      if (deptRes.statusCode == 200) {
        final dJson = jsonDecode(deptRes.body);
        if (dJson['success'] == true && dJson['data'] is List) {
          _departments = dJson['data'];
        }
      }

      final empRes = await ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/hr/employees'));
      if (empRes.statusCode == 200) {
        final eJson = jsonDecode(empRes.body);
        if (eJson['success'] == true && eJson['data'] is List) {
          _employees = eJson['data'];
        }
      }
    } catch (e) {
      debugPrint('Error fetching departments data: $e');
    }
    if (mounted) setState(() => _isLoading = false);
  }

  List<dynamic> get _filteredDepartments {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return _departments;
    return _departments.where((d) {
      final name = (d['name'] ?? '').toString().toLowerCase();
      // Also match employees in department
      final deptId = d['department_id'];
      final staffMatch = _employees.any((e) =>
          (e['department_id'] == deptId || e['department_name'] == d['name']) &&
          ((e['full_name'] ?? '').toString().toLowerCase().contains(q) ||
              (e['emp_code'] ?? '').toString().toLowerCase().contains(q)));
      return name.contains(q) || staffMatch;
    }).toList();
  }

  // Add / Edit Department Dialog
  void _openAddEditDeptDialog([Map<String, dynamic>? deptToEdit]) async {
    if (!_canManageDepartments) return;
    final isEditing = deptToEdit != null;
    final nameCtrl = TextEditingController(text: isEditing ? (deptToEdit['name'] ?? '') : '');
    final targetDeptId = isEditing ? int.tryParse(deptToEdit['department_id']?.toString() ?? '') : null;
    final targetDeptName = isEditing ? (deptToEdit['name'] ?? '').toString().trim().toLowerCase() : '';

    final Set<int> selectedMemberIds = {};
    if (isEditing) {
      for (var emp in _employees) {
        final empId = int.tryParse(emp['employee_id']?.toString() ?? '');
        final empDeptId = int.tryParse(emp['department_id']?.toString() ?? '');
        final empDeptName = (emp['department_name'] ?? '').toString().trim().toLowerCase();
        if (empId != null) {
          if (targetDeptId != null && empDeptId == targetDeptId) {
            selectedMemberIds.add(empId);
          } else if (targetDeptName.isNotEmpty && empDeptName == targetDeptName) {
            selectedMemberIds.add(empId);
          }
        }
      }
    }

    bool isSaving = false;
    String filterQuery = '';

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          final isDark = ThemeController.isDarkMode.value;
          final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
          final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);
          final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
          final textSub = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
          final listBg = isDark ? Colors.black.withValues(alpha: 0.25) : const Color(0xFFF8FAFC);

          final filteredEmployees = _employees.where((emp) {
            if (filterQuery.isEmpty) return true;
            final q = filterQuery.toLowerCase();
            final name = (emp['full_name'] ?? '').toString().toLowerCase();
            final code = (emp['emp_code'] ?? '').toString().toLowerCase();
            final desig = (emp['designation'] ?? '').toString().toLowerCase();
            return name.contains(q) || code.contains(q) || desig.contains(q);
          }).toList();

          final allFilteredSelected = filteredEmployees.isNotEmpty &&
              filteredEmployees.every((e) => selectedMemberIds.contains(int.tryParse(e['employee_id']?.toString() ?? '')));

          return Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: Container(
              width: 540,
              constraints: const BoxConstraints(maxHeight: 680),
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: dialogBg,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: cardBorder, width: 1.2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.1),
                    blurRadius: 26,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Dialog Header
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF059669).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          isEditing ? Icons.edit_note_rounded : Icons.domain_add_rounded,
                          color: const Color(0xFF059669),
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isEditing ? 'Edit Department & Staff' : 'Create New Department',
                              style: TextStyle(color: textTitle, fontSize: 17, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              isEditing
                                  ? 'Update department name and team allocations'
                                  : 'Name the department and assign initial team members',
                              style: TextStyle(color: textSub, fontSize: 11.5),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.close_rounded, color: textSub, size: 20),
                        onPressed: isSaving ? null : () => Navigator.pop(dialogCtx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const Divider(height: 1),
                  const SizedBox(height: 16),

                  // Department Name Input
                  Text('Department Name', style: TextStyle(color: textTitle, fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  TextField(
                    controller: nameCtrl,
                    enabled: !isSaving,
                    decoration: InputDecoration(
                      hintText: 'e.g. Manufacturing Operations, IT, Finance',
                      hintStyle: TextStyle(color: textSub.withValues(alpha: 0.7), fontSize: 13),
                      prefixIcon: const Icon(Icons.apartment_rounded, color: Color(0xFF7C3AED), size: 19),
                      filled: true,
                      fillColor: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF1F5F9),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cardBorder)),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF059669), width: 1.5)),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Members Header & Quick Select
                  Row(
                    children: [
                      const Icon(Icons.people_alt_rounded, color: Color(0xFF2563EB), size: 18),
                      const SizedBox(width: 8),
                      Text('Assigned Staff Members', style: TextStyle(color: textTitle, fontSize: 13, fontWeight: FontWeight.w600)),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2563EB).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${selectedMemberIds.length} Selected',
                          style: const TextStyle(color: Color(0xFF2563EB), fontSize: 11, fontWeight: FontWeight.bold),
                        ),
                      ),
                      const Spacer(),
                      if (filteredEmployees.isNotEmpty)
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: isSaving
                              ? null
                              : () {
                                  setDialogState(() {
                                    if (allFilteredSelected) {
                                      for (var e in filteredEmployees) {
                                        final eid = int.tryParse(e['employee_id']?.toString() ?? '');
                                        if (eid != null) selectedMemberIds.remove(eid);
                                      }
                                    } else {
                                      for (var e in filteredEmployees) {
                                        final eid = int.tryParse(e['employee_id']?.toString() ?? '');
                                        if (eid != null) selectedMemberIds.add(eid);
                                      }
                                    }
                                  });
                                },
                          child: Text(
                            allFilteredSelected ? 'Deselect All' : 'Select All',
                            style: const TextStyle(color: Color(0xFF2563EB), fontSize: 11.5, fontWeight: FontWeight.bold),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Member Search Filter
                  TextField(
                    enabled: !isSaving,
                    onChanged: (val) => setDialogState(() => filterQuery = val.trim()),
                    decoration: InputDecoration(
                      hintText: 'Search staff by name or code...',
                      hintStyle: TextStyle(color: textSub.withValues(alpha: 0.6), fontSize: 12),
                      prefixIcon: const Icon(Icons.search_rounded, size: 16, color: Color(0xFF64748B)),
                      filled: true,
                      fillColor: isDark ? Colors.white.withValues(alpha: 0.03) : Colors.white,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: cardBorder)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: cardBorder)),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Member List (Scrollable)
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: listBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: cardBorder),
                      ),
                      child: _employees.isEmpty
                          ? Center(
                              child: Text('No active employees found in system.',
                                  textAlign: TextAlign.center, style: TextStyle(color: textSub, fontSize: 12)),
                            )
                          : filteredEmployees.isEmpty
                              ? Center(
                                  child: Text('No employees match "$filterQuery"', style: TextStyle(color: textSub, fontSize: 12)),
                                )
                              : ListView.separated(
                                  padding: const EdgeInsets.symmetric(vertical: 4),
                                  itemCount: filteredEmployees.length,
                                  separatorBuilder: (_, __) => Divider(height: 1, color: cardBorder.withValues(alpha: 0.4)),
                                  itemBuilder: (context, idx) {
                                    final emp = filteredEmployees[idx];
                                    final empId = int.tryParse(emp['employee_id']?.toString() ?? '') ?? 0;
                                    final isSelected = selectedMemberIds.contains(empId);
                                    final empDeptName = (emp['department_name'] ?? '').toString().trim();
                                    final isCurrentlyInThisDept = isEditing &&
                                        ((targetDeptId != null && int.tryParse(emp['department_id']?.toString() ?? '') == targetDeptId) ||
                                            (targetDeptName.isNotEmpty && empDeptName.toLowerCase() == targetDeptName));

                                    return InkWell(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: isSaving
                                          ? null
                                          : () {
                                              setDialogState(() {
                                                if (isSelected) {
                                                  selectedMemberIds.remove(empId);
                                                } else {
                                                  selectedMemberIds.add(empId);
                                                }
                                              });
                                            },
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        child: Row(
                                          children: [
                                            CircleAvatar(
                                              radius: 16,
                                              backgroundColor: isSelected
                                                  ? const Color(0xFF059669).withValues(alpha: 0.18)
                                                  : const Color(0xFF64748B).withValues(alpha: 0.12),
                                              child: Text(
                                                (emp['full_name'] != null && emp['full_name'].toString().isNotEmpty)
                                                    ? emp['full_name'].toString()[0].toUpperCase()
                                                    : 'E',
                                                style: TextStyle(
                                                  color: isSelected ? const Color(0xFF059669) : textSub,
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 12,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    emp['full_name'] ?? 'Staff',
                                                    style: TextStyle(
                                                      color: textTitle,
                                                      fontSize: 13,
                                                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                                    ),
                                                  ),
                                                  Row(
                                                    children: [
                                                      Text(
                                                        '#${emp['emp_code'] ?? '01'} • ${emp['designation'] ?? 'Operator'}',
                                                        style: TextStyle(color: textSub, fontSize: 11),
                                                      ),
                                                      if (empDeptName.isNotEmpty) ...[
                                                        const SizedBox(width: 6),
                                                        Container(
                                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                                          decoration: BoxDecoration(
                                                            color: isCurrentlyInThisDept
                                                                ? const Color(0xFF059669).withValues(alpha: 0.12)
                                                                : Colors.amber.withValues(alpha: 0.15),
                                                            borderRadius: BorderRadius.circular(4),
                                                          ),
                                                          child: Text(
                                                            isCurrentlyInThisDept ? 'This Dept' : empDeptName,
                                                            style: TextStyle(
                                                              color: isCurrentlyInThisDept ? const Color(0xFF059669) : Colors.amber.shade800,
                                                              fontSize: 9.5,
                                                              fontWeight: FontWeight.bold,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                ],
                                              ),
                                            ),
                                            Checkbox(
                                              value: isSelected,
                                              activeColor: const Color(0xFF059669),
                                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                                              onChanged: isSaving
                                                  ? null
                                                  : (val) {
                                                      setDialogState(() {
                                                        if (val == true) {
                                                          selectedMemberIds.add(empId);
                                                        } else {
                                                          selectedMemberIds.remove(empId);
                                                        }
                                                      });
                                                    },
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Footer Buttons
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: textSub,
                          side: BorderSide(color: cardBorder),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        ),
                        onPressed: isSaving ? null : () => Navigator.pop(dialogCtx),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 10),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                        ),
                        onPressed: isSaving
                            ? null
                            : () async {
                                final name = nameCtrl.text.trim();
                                if (name.isEmpty) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Please enter a department name!')),
                                  );
                                  return;
                                }

                                setDialogState(() => isSaving = true);
                                try {
                                  http.Response res;
                                  if (isEditing) {
                                    res = await ApiClient.put(
                                      Uri.parse('${ApiClient.apiHost}/api/hr/departments/${deptToEdit['department_id']}'),
                                      headers: {'Content-Type': 'application/json'},
                                      body: jsonEncode({
                                        'name': name,
                                        'member_ids': selectedMemberIds.toList(),
                                      }),
                                    );
                                  } else {
                                    res = await ApiClient.post(
                                      Uri.parse('${ApiClient.apiHost}/api/hr/departments'),
                                      headers: {'Content-Type': 'application/json'},
                                      body: jsonEncode({
                                        'name': name,
                                        'member_ids': selectedMemberIds.toList(),
                                      }),
                                    );
                                  }

                                  if (res.statusCode == 200 || res.statusCode == 201) {
                                    if (mounted) {
                                      Navigator.pop(dialogCtx);
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(isEditing
                                              ? 'Department "$name" & members updated!'
                                              : 'Department "$name" created successfully!'),
                                          backgroundColor: const Color(0xFF059669),
                                        ),
                                      );
                                      _fetchData();
                                    }
                                  } else {
                                    final errJson = jsonDecode(res.body);
                                    if (mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(errJson['message'] ?? 'Failed to save department'),
                                          backgroundColor: Colors.redAccent,
                                        ),
                                      );
                                    }
                                  }
                                } catch (e) {
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Network error: $e'), backgroundColor: Colors.redAccent),
                                    );
                                  }
                                } finally {
                                  if (mounted) setDialogState(() => isSaving = false);
                                }
                              },
                        child: isSaving
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                            : Text(isEditing ? 'Save Changes' : 'Create Department', style: const TextStyle(fontWeight: FontWeight.bold)),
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

  // Deactivate / Reactivate Department (replaces permanent delete)
  void _confirmDeleteDept(Map<String, dynamic> dept) {
    if (!_canManageDepartments) return;
    final deptId = dept['department_id'];
    final deptName = dept['name'] ?? 'this department';
    final isActive = dept['is_active'] == null || dept['is_active'] == 1 || dept['is_active'] == true;
    final actionLabel = isActive ? 'Deactivate' : 'Reactivate';

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('$actionLabel Department', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: Text(
          isActive
              ? 'Deactivate "$deptName"? Records will be preserved and you can reactivate it anytime.'
              : 'Reactivate "$deptName" so it becomes active again?',
        ),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: isActive ? const Color(0xFFD97706) : const Color(0xFF059669),
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                final res = await ApiClient.delete(Uri.parse('${ApiClient.apiHost}/api/hr/departments/$deptId'));
                if (res.statusCode == 200) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Department "$deptName" ${isActive ? 'deactivated' : 'reactivated'}!'),
                        backgroundColor: isActive ? const Color(0xFFD97706) : const Color(0xFF059669),
                      ),
                    );
                    _fetchData();
                  }
                } else {
                  String errMsg = 'Failed to update department status (${res.statusCode})';
                  try {
                    final body = jsonDecode(res.body);
                    errMsg = body['error']?.toString() ?? body['message']?.toString() ?? errMsg;
                  } catch (_) {}
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(errMsg), backgroundColor: Colors.red.shade600),
                    );
                  }
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red.shade600),
                  );
                }
              }
            },
            child: Text(actionLabel),
          ),
        ],
      ),
    );
  }

  List<dynamic> _membersOf(Map<String, dynamic> dept) {
    final deptId = dept['department_id']?.toString();
    if (deptId == null || deptId.isEmpty) return const [];
    return _employees
        .where((e) => e['department_id']?.toString() == deptId)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeController.isDarkMode.value;
    final cardBg = isDark
        ? const Color(0xFF1E293B).withValues(alpha: 0.92)
        : Colors.white;
    final cardBorder = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : const Color(0xFF94A3B8);
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final accent = isDark ? const Color(0xFF34D399) : const Color(0xFF059669);

    final totalAllocatedStaff = _departments.fold<int>(
      0,
      (sum, dept) => sum + _membersOf(dept).length,
    );
    final unassignedStaff = _employees.length > totalAllocatedStaff
        ? _employees.length - totalAllocatedStaff
        : 0;
    final filtered = _filteredDepartments;
    final maxMembers = _departments.isEmpty
        ? 1
        : _departments
            .map((dept) => _membersOf(dept).length)
            .reduce((a, b) => a > b ? a : b);

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
          child: LayoutBuilder(
            builder: (context, viewport) {
              final isWide = viewport.maxWidth >= 760;
              final isExtraWide = viewport.maxWidth >= 1280;
              final horizontal = isWide ? 24.0 : 16.0;

              final selectedDept = _selectedDepartment;

              return CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        horizontal,
                        isWide ? 20 : 12,
                        horizontal,
                        0,
                      ),
                      child: _buildHeroHeader(
                        isDark: isDark,
                        isWide: isWide,
                        textTitle: textTitle,
                        textSub: textSub,
                        selectedDept: selectedDept,
                      ),
                    ),
                  ),

                  // ================= SUMMARY METRICS =================
                  SliverToBoxAdapter(
                    child: Padding(
                      padding:
                          EdgeInsets.fromLTRB(horizontal, 16, horizontal, 0),
                      child: LayoutBuilder(
                        builder: (context, metricBox) {
                          final columns = metricBox.maxWidth >= 900
                              ? 3
                              : (metricBox.maxWidth >= 540 ? 2 : 1);
                          final cardWidth =
                              (metricBox.maxWidth - 12.0 * (columns - 1)) /
                                  columns;
                          // With three metrics in a two-column layout, let the
                          // last card span the full row so the strip stays balanced.
                          final lastWidth =
                              columns == 2 ? metricBox.maxWidth : cardWidth;
                          return Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            children: [
                              SizedBox(
                                width: cardWidth,
                                child: _buildMetricCard(
                                  icon: Icons.account_tree_rounded,
                                  value: '${_departments.where((d) => d['is_active'] == null || d['is_active'] == 1 || d['is_active'] == true).length}',
                                  label: 'Business Units',
                                  caption: 'Active departments',
                                  color: const Color(0xFF7C3AED),
                                  cardBg: cardBg,
                                  cardBorder: cardBorder,
                                  textTitle: textTitle,
                                  textSub: textSub,
                                ),
                              ),
                              SizedBox(
                                width: cardWidth,
                                child: _buildMetricCard(
                                  icon: Icons.groups_2_rounded,
                                  value: '$totalAllocatedStaff',
                                  label: 'Allocated Staff',
                                  caption: 'Across all units',
                                  color: const Color(0xFF059669),
                                  cardBg: cardBg,
                                  cardBorder: cardBorder,
                                  textTitle: textTitle,
                                  textSub: textSub,
                                ),
                              ),
                              SizedBox(
                                width: lastWidth,
                                child: _buildMetricCard(
                                  icon: Icons.person_off_outlined,
                                  value: '$unassignedStaff',
                                  label: 'Unallocated',
                                  caption: 'Tap to view awaiting staff',
                                  color: const Color(0xFFF59E0B),
                                  cardBg: cardBg,
                                  cardBorder: cardBorder,
                                  textTitle: textTitle,
                                  textSub: textSub,
                                  onTap: _showUnallocatedEmployeesDialog,
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),

                  // ================= DEPARTMENTS HEADER / REFRESH BAR =================
                  if (selectedDept == null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(horizontal, 16, horizontal, 0),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'All Departments (${_departments.length})',
                                style: TextStyle(
                                  color: textTitle,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            _buildHeaderIcon(
                              icon: Icons.refresh_rounded,
                              color: textSub,
                              isDark: isDark,
                              size: 40,
                              tooltip: 'Refresh',
                              onTap: _fetchData,
                            ),
                          ],
                        ),
                      ),
                    ),

                  // ================= SELECTED DEPARTMENT DETAILS OR ALL DEPARTMENTS LIST =================
                  if (_isLoading)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 80),
                        child: Center(
                          child: CircularProgressIndicator(color: Color(0xFF059669)),
                        ),
                      ),
                    )
                  else if (selectedDept != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(horizontal, 16, horizontal, 28),
                        child: _buildSelectedDepartmentDetails(
                          dept: selectedDept,
                          cardBg: cardBg,
                          cardBorder: cardBorder,
                          textTitle: textTitle,
                          textSub: textSub,
                          accent: accent,
                        ),
                      ),
                    )
                  else if (_departments.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(horizontal, 20, horizontal, 28),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 20),
                          decoration: BoxDecoration(
                            color: isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: cardBorder),
                          ),
                          child: Column(
                            children: [
                              Icon(Icons.account_tree_outlined, size: 32, color: textSub),
                              const SizedBox(height: 10),
                              Text(
                                'No departments yet',
                                style: TextStyle(
                                  color: textTitle,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Click "+ New Department" above to create your first business unit.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: textSub, fontSize: 12.5),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(horizontal, 14, horizontal, 28),
                      sliver: SliverGrid(
                        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: isWide ? 360 : 600,
                          mainAxisExtent: 175,
                          crossAxisSpacing: 14,
                          mainAxisSpacing: 14,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, idx) {
                            final d = Map<String, dynamic>.from(_departments[idx] as Map);
                            final name = (d['name'] ?? 'Department').toString();
                            final members = _membersOf(d);

                            return _buildDepartmentCard(
                              dept: d,
                              deptName: name,
                              deptEmployees: members,
                              maxMembers: maxMembers,
                              cardBg: isDark ? cardBg : Colors.white,
                              cardBorder: cardBorder,
                              textTitle: textTitle,
                              textSub: textSub,
                              isDark: isDark,
                            );
                          },
                          childCount: _departments.length,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
    );
  }

  Future<void> _openDepartmentPicker(Color textTitle, Color textSub, Color cardBorder) async {
    final box = _deptDropdownKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final offset = box.localToGlobal(Offset.zero);
    final size = box.size;
    final screenSize = MediaQuery.sizeOf(context);
    final left = offset.dx.clamp(12.0, (screenSize.width - 312).clamp(12.0, double.infinity));
    final top = offset.dy + size.height + 6;
    String query = '';

    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 120),
      pageBuilder: (ctx, _, __) {
        return StatefulBuilder(
          builder: (ctx, setDropState) {
            final q = query.trim().toLowerCase();
            final filtered = _departments.where((d) {
              if (q.isEmpty) return true;
              final id = '${d['department_id'] ?? ''}';
              final name = (d['name'] ?? '').toString().toLowerCase();
              return name.contains(q) || 'unit $id'.contains(q);
            }).toList();

            return Stack(
              children: [
                Positioned(
                  left: left,
                  top: top,
                  child: Material(
                    color: Colors.transparent,
                    child: Container(
                      width: 300,
                      constraints: const BoxConstraints(maxHeight: 340),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: cardBorder),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x1F0F172A),
                            blurRadius: 20,
                            offset: Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
                            child: Container(
                              height: 38,
                              decoration: BoxDecoration(
                                color: const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: cardBorder),
                              ),
                              child: TextField(
                                autofocus: true,
                                onChanged: (v) => setDropState(() => query = v),
                                style: TextStyle(color: textTitle, fontSize: 12.5),
                                decoration: InputDecoration(
                                  hintText: 'Search department...',
                                  hintStyle: TextStyle(color: textSub.withValues(alpha: 0.7), fontSize: 12),
                                  prefixIcon: Icon(Icons.search_rounded, size: 17, color: textSub),
                                  border: InputBorder.none,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(vertical: 9),
                                ),
                              ),
                            ),
                          ),
                          const Divider(height: 1),
                          Flexible(
                            child: filtered.isEmpty
                                ? Padding(
                                    padding: const EdgeInsets.all(20),
                                    child: Text(
                                      'No matching departments',
                                      style: TextStyle(color: textSub, fontSize: 12.5),
                                    ),
                                  )
                                : ListView.builder(
                                    shrinkWrap: true,
                                    padding: const EdgeInsets.symmetric(vertical: 4),
                                    itemCount: filtered.length,
                                    itemBuilder: (_, i) {
                                      final d = Map<String, dynamic>.from(filtered[i] as Map);
                                      final id = int.tryParse('${d['department_id'] ?? ''}') ?? 0;
                                      final name = (d['name'] ?? 'Department').toString();
                                      final count = _membersOf(d).length;
                                      final isSel = id == _selectedDepartmentId;
                                      return InkWell(
                                        onTap: () {
                                          Navigator.pop(ctx);
                                          setState(() {
                                            _selectedDepartmentId = id;
                                            _searchQuery = '';
                                            _searchCtrl.clear();
                                          });
                                        },
                                        child: Container(
                                          color: isSel
                                              ? const Color(0xFFECFDF5)
                                              : Colors.transparent,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 11,
                                          ),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  'UNIT $id · $name',
                                                  style: TextStyle(
                                                    fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
                                                    color: isSel ? const Color(0xFF059669) : textTitle,
                                                    fontSize: 13,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Text(
                                                '$count staff',
                                                style: TextStyle(color: textSub, fontSize: 11.5),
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
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _removeMemberFromDept(Map<String, dynamic> dept, dynamic emp) async {
    if (!_canManageDepartments) return;
    final empId = int.tryParse('${emp['employee_id'] ?? ''}');
    final empName = (emp['full_name'] ?? 'Staff').toString();
    final deptName = (dept['name'] ?? 'Department').toString();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Remove from Department', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        content: Text('Are you sure you want to remove "$empName" from $deptName?'),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final updatedIds = _membersOf(dept)
          .map((e) => int.tryParse('${e['employee_id'] ?? ''}') ?? 0)
          .where((id) => id > 0 && id != empId)
          .toList();

      try {
        final res = await ApiClient.put(
          Uri.parse('${ApiClient.apiHost}/api/hr/departments/${dept['department_id']}'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'name': deptName,
            'member_ids': updatedIds,
          }),
        );
        if (res.statusCode == 200 && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Removed $empName from $deptName'), backgroundColor: const Color(0xFF059669)),
          );
          _fetchData();
        }
      } catch (_) {}
    }
  }
// 
//   Widget _buildDepartmentSelectorBar({
//     required Map<String, dynamic>? selectedDept,
//     required Color cardBorder,
//     required Color textTitle,
//     required Color textSub,
//   }) {
//     final isSelected = selectedDept != null;
//     final label = isSelected
//         ? 'UNIT ${selectedDept['department_id']} · ${selectedDept['name'] ?? 'Department'}'
//         : 'Select department';
// 
//     return Wrap(
//       spacing: 10,
//       runSpacing: 8,
//       crossAxisAlignment: WrapCrossAlignment.center,
//       children: [
//         InkWell(
//           key: _deptDropdownKey,
//           borderRadius: BorderRadius.circular(12),
//           onTap: () => _openDepartmentPicker(textTitle, textSub, cardBorder),
//           child: Container(
//             padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
//             decoration: BoxDecoration(
//               color: Colors.white,
//               borderRadius: BorderRadius.circular(12),
//               border: Border.all(
//                 color: isSelected ? const Color(0xFF059669) : cardBorder,
//                 width: isSelected ? 1.3 : 1,
//               ),
//             ),
//             child: Row(
//               mainAxisSize: MainAxisSize.min,
//               children: [
//                 Text(
//                   label,
//                   style: TextStyle(
//                     color: isSelected ? textTitle : textSub,
//                     fontSize: 13,
//                     fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
//                   ),
//                 ),
//                 const SizedBox(width: 8),
//                 Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: textSub),
//               ],
//             ),
//           ),
//         ),
//         if (isSelected)
//           OutlinedButton.icon(
//             onPressed: () {
//               setState(() {
//                 _selectedDepartmentId = null;
//                 _searchQuery = '';
//                 _searchCtrl.clear();
//               });
//             },
//             icon: Icon(Icons.close_rounded, size: 15, color: textSub),
//             label: Text(
//               'Reset',
//               style: TextStyle(color: textSub, fontSize: 12.5, fontWeight: FontWeight.w600),
//             ),
//             style: OutlinedButton.styleFrom(
//               backgroundColor: Colors.white,
//               side: BorderSide(color: cardBorder),
//               padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
//               shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
//             ),
//           ),
//       ],
//     );
//   }

  Widget _buildSelectedDepartmentDetails({
    required Map<String, dynamic> dept,
    required Color cardBg,
    required Color cardBorder,
    required Color textTitle,
    required Color textSub,
    required Color accent,
  }) {
    final deptId = dept['department_id'];
    final deptName = (dept['name'] ?? 'Department').toString();
    final members = _membersOf(dept);
    final q = _searchQuery.trim().toLowerCase();
    final filteredMembers = q.isEmpty
        ? members
        : members.where((e) {
            final name = (e['full_name'] ?? '').toString().toLowerCase();
            final code = (e['emp_code'] ?? '').toString().toLowerCase();
            final desig = (e['designation'] ?? '').toString().toLowerCase();
            return name.contains(q) || code.contains(q) || desig.contains(q);
          }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Department Summary Card (matching Project details card)
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: 'Back to all units',
                    onPressed: () => setState(() => _selectedDepartmentId = null),
                    icon: Icon(Icons.arrow_back_rounded, size: 20, color: textTitle),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDCFCE7),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'UNIT $deptId',
                      style: const TextStyle(
                        color: Color(0xFF059669),
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      deptName,
                      style: TextStyle(
                        color: textTitle,
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFECFDF5),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${members.length} Active Staff',
                      style: const TextStyle(
                        color: Color(0xFF059669),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Divider(height: 1),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  _detailInfoPill(Icons.groups_rounded, 'Team Size: ${members.length}'),
                  _detailInfoPill(Icons.verified_user_outlined, 'Status: Active Unit'),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // Team Members Section Header & Search
        Row(
          children: [
            Text(
              'Team Members (${members.length})',
              style: TextStyle(
                color: accent,
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            // if (_canManageDepartments)
            //   TextButton.icon(
            //     onPressed: () => _openAddEditDeptDialog(dept),
            //     icon: const Icon(Icons.group_add_rounded, size: 17),
            //     label: const Text('Allocate Staff Members', style: TextStyle(fontWeight: FontWeight.w700)),
            //     style: TextButton.styleFrom(foregroundColor: const Color(0xFF059669)),
            //   ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          height: 44,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cardBorder),
          ),
          child: TextField(
            controller: _searchCtrl,
            onChanged: (val) => setState(() => _searchQuery = val),
            style: TextStyle(color: textTitle, fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Search team members...',
              hintStyle: TextStyle(color: textSub.withValues(alpha: 0.7), fontSize: 12.5),
              prefixIcon: Icon(Icons.search_rounded, color: textSub, size: 18),
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 11),
            ),
          ),
        ),
        const SizedBox(height: 12),

        if (filteredMembers.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: cardBorder),
            ),
            child: Column(
              children: [
                Icon(Icons.people_outline_rounded, size: 30, color: textSub),
                const SizedBox(height: 8),
                Text(
                  members.isEmpty ? 'No staff assigned to $deptName yet' : 'No matching members',
                  style: TextStyle(color: textTitle, fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                if (_canManageDepartments && members.isEmpty) ...[
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    onPressed: () => _openAddEditDeptDialog(dept),
                    icon: const Icon(Icons.group_add_rounded, size: 17),
                    label: const Text('Assign Staff'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      foregroundColor: Colors.white,
                      elevation: 0,
                    ),
                  ),
                ],
              ],
            ),
          )
        else
          Column(
            children: filteredMembers.map((raw) {
              final emp = raw is Map ? raw : <String, dynamic>{};
              final empId = emp['employee_id'];
              final name = (emp['full_name'] ?? 'Staff Member').toString().trim();
              final initial = name.isNotEmpty ? name[0].toUpperCase() : 'S';
              final code = (emp['emp_code'] ?? '').toString().trim();
              final desig = (emp['designation'] ?? 'Staff').toString().trim();
              final role = (emp['role_name'] ?? 'Employee').toString().trim();
              final status = (emp['status'] ?? 'ACTIVE').toString().trim().toUpperCase();

              final isMobileMember = MediaQuery.sizeOf(context).width < 650;

              void openProfile() {
                if (empId == null) return;
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => EmployeeDetailsScreen(employeeId: empId),
                  ),
                ).then((_) => _fetchData());
              }

              Widget infoChip(IconData icon, String text) {
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 12.5, color: textSub),
                      const SizedBox(width: 5),
                      Text(text, style: TextStyle(color: textSub, fontSize: 11.5, fontWeight: FontWeight.w600)),
                    ],
                  ),
                );
              }

              if (isMobileMember) {
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: cardBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 17,
                            backgroundColor: const Color(0xFFDFF3EA),
                            child: Text(
                              initial,
                              style: const TextStyle(color: Color(0xFF059669), fontWeight: FontWeight.w800, fontSize: 14),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                Text(
                                  name,
                                  style: TextStyle(color: textTitle, fontSize: 15, fontWeight: FontWeight.w700),
                                ),
                                if (code.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFE0F2FE),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      '#$code',
                                      style: const TextStyle(
                                        color: Color(0xFF0284C7),
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFFECFDF5),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: const Color(0xFFA7F3D0)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: const BoxDecoration(color: Color(0xFF10B981), shape: BoxShape.circle),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  status,
                                  style: const TextStyle(
                                    color: Color(0xFF059669),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          infoChip(Icons.work_outline_rounded, desig),
                          infoChip(Icons.shield_outlined, role),
                          if (empId != null) infoChip(Icons.badge_outlined, 'ID: $empId'),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Divider(height: 1, color: Color(0xFFF1F5F9)),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: empId == null ? null : openProfile,
                              icon: const Icon(Icons.person_outline_rounded, size: 16),
                              label: const Text('View Profile', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                              style: OutlinedButton.styleFrom(
                                backgroundColor: const Color(0xFFF8FAFC),
                                foregroundColor: textTitle,
                                side: const BorderSide(color: Color(0xFFCBD5E1)),
                                padding: const EdgeInsets.symmetric(vertical: 11),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                            ),
                          ),
                          if (_canManageDepartments) ...[
                            const SizedBox(width: 10),
                            InkWell(
                              onTap: () => _removeMemberFromDept(dept, emp),
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFEF2F2),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: const Color(0xFFFECACA).withValues(alpha: 0.6)),
                                ),
                                child: const Icon(Icons.person_remove_outlined, size: 18, color: Color(0xFFE5483B)),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                );
              }

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: cardBorder),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 20,
                      backgroundColor: const Color(0xFFDFF3EA),
                      child: Text(
                        initial,
                        style: const TextStyle(color: Color(0xFF059669), fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              Text(
                                name,
                                style: TextStyle(color: textTitle, fontSize: 14.5, fontWeight: FontWeight.w700),
                              ),
                              if (code.isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFE0F2FE),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '#$code',
                                    style: const TextStyle(
                                      color: Color(0xFF0284C7),
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFDCFCE7),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  status,
                                  style: const TextStyle(
                                    color: Color(0xFF059669),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Wrap(
                            spacing: 12,
                            runSpacing: 4,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.work_outline_rounded, size: 13, color: textSub),
                                  const SizedBox(width: 4),
                                  Text(desig, style: TextStyle(color: textSub, fontSize: 12)),
                                ],
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.shield_outlined, size: 13, color: textSub),
                                  const SizedBox(width: 4),
                                  Text(role, style: TextStyle(color: textSub, fontSize: 12)),
                                ],
                              ),
                              if (empId != null)
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.badge_outlined, size: 13, color: textSub),
                                    const SizedBox(width: 4),
                                    Text('ID: $empId', style: TextStyle(color: textSub, fontSize: 12)),
                                  ],
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    TextButton.icon(
                      onPressed: empId == null ? null : openProfile,
                      icon: const Icon(Icons.person_outline_rounded, size: 16),
                      label: const Text('View Profile', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
                      style: TextButton.styleFrom(
                        backgroundColor: const Color(0xFFF1F5F9),
                        foregroundColor: textTitle,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                    if (_canManageDepartments) ...[
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: 'Remove from $deptName',
                        icon: const Icon(Icons.person_remove_outlined, size: 19, color: Color(0xFFE5483B)),
                        onPressed: () => _removeMemberFromDept(dept, emp),
                      ),
                    ],
                  ],
                ),
              );
            }).toList(),
          ),
      ],
    );
  }

  Widget _detailInfoPill(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: const Color(0xFF059669)),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
          ),
        ],
      ),
    );
  }

  // ================= HERO HEADER =================
  Widget _buildHeroHeader({
    required bool isDark,
    required bool isWide,
    required Color textTitle,
    required Color textSub,
    Map<String, dynamic>? selectedDept,
  }) {
    return Container(
      padding: EdgeInsets.all(isWide ? 20 : 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? [
                  const Color(0xFF064E3B).withValues(alpha: 0.55),
                  const Color(0xFF0F172A).withValues(alpha: 0.35),
                ]
              : [
                  const Color(0xFF059669).withValues(alpha: 0.12),
                  Colors.white.withValues(alpha: 0.72),
                ],
        ),
        border: Border.all(
          color:
              const Color(0xFF059669).withValues(alpha: isDark ? 0.3 : 0.16),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.05),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Row(
        children: [
          if (!isWide && Navigator.canPop(context)) ...[
            _buildHeaderIcon(
              icon: Icons.arrow_back_rounded,
              color: textTitle,
              isDark: isDark,
              onTap: () {
                if (Navigator.canPop(context)) Navigator.pop(context);
              },
            ),
            SizedBox(width: isWide ? 16 : 12),
          ],
          Container(
            width: isWide ? 50 : 44,
            height: isWide ? 50 : 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF059669), Color(0xFF10B981)],
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF059669).withValues(alpha: 0.35),
                  blurRadius: 14,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: const Icon(Icons.account_tree_rounded,
                color: Colors.white, size: 24),
          ),
          SizedBox(width: isWide ? 16 : 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Department Hierarchy & Units',
                  style: TextStyle(
                    color: textTitle,
                    fontSize: isWide ? 21 : 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Text(
                  'Corporate business units, operations & staff allocations',
                  style: TextStyle(
                    color: textSub,
                    fontSize: isWide ? 12.5 : 11,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (_canManageDepartments) ...[
            const SizedBox(width: 12),
            if (isWide) ...[
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF059669),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 18, vertical: 15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                icon: const Icon(Icons.add_rounded, size: 19),
                label: const Text(
                  'New Department',
                  style:
                      TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                ),
                onPressed: () => _openAddEditDeptDialog(null),
              ),
            ] else ...[
              Tooltip(
                message: 'New Department',
                child: Material(
                  color: const Color(0xFF059669),
                  borderRadius: BorderRadius.circular(13),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(13),
                    onTap: () => _openAddEditDeptDialog(null),
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(Icons.add_rounded,
                          color: Colors.white, size: 23),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildHeaderIcon({
    required IconData icon,
    required Color color,
    required bool isDark,
    required VoidCallback onTap,
    double size = 40,
    String? tooltip,
  }) {
    final button = Material(
      color:
          isDark ? Colors.white.withValues(alpha: 0.06) : Colors.white.withValues(alpha: 0.72),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(icon, color: color, size: 20),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip, child: button);
  }

  // ================= METRIC CARD =================
  List<Map<String, dynamic>> _getUnallocatedEmployees() {
    final allocatedIds = <int>{};
    for (final dept in _departments) {
      for (final m in _membersOf(dept)) {
        final id = int.tryParse('${m['employee_id'] ?? ''}');
        if (id != null) allocatedIds.add(id);
      }
    }
    return _employees
        .where((e) {
          final id = int.tryParse('${e['employee_id'] ?? ''}');
          return id == null || !allocatedIds.contains(id);
        })
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  void _openAssignStaffDepartmentPicker() {
    if (_departments.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please create a department first to assign staff.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final isDark = ThemeController.isDarkMode.value;
    final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: dialogBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text('Choose Department', style: TextStyle(color: textTitle, fontWeight: FontWeight.bold, fontSize: 16)),
        content: SizedBox(
          width: 360,
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: _departments.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (_, idx) {
              final d = Map<String, dynamic>.from(_departments[idx] as Map);
              final name = (d['name'] ?? 'Department').toString();
              final count = _membersOf(d).length;
              return InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () {
                  Navigator.pop(ctx);
                  _openAddEditDeptDialog(d);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: cardBorder),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(name, style: TextStyle(color: textTitle, fontWeight: FontWeight.w700, fontSize: 13.5)),
                      ),
                      Text('$count staff', style: TextStyle(color: textSub, fontSize: 12)),
                      const SizedBox(width: 6),
                      Icon(Icons.chevron_right_rounded, size: 18, color: textSub),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        ],
      ),
    );
  }

  void _showUnallocatedEmployeesDialog() {
    final unallocated = _getUnallocatedEmployees();
    final isDark = ThemeController.isDarkMode.value;
    final dialogBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: dialogBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.person_off_outlined, color: Color(0xFFF59E0B), size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Unallocated Staff (${unallocated.length})',
                style: TextStyle(color: textTitle, fontWeight: FontWeight.bold, fontSize: 16),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 400,
          child: unallocated.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                    'All employees are assigned to a department.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: textSub, fontSize: 13),
                  ),
                )
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 340),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: unallocated.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final emp = unallocated[idx];
                      final name = (emp['full_name'] ?? 'Unknown').toString();
                      final code = (emp['emp_code'] ?? '').toString();
                      final desig = (emp['designation'] ?? 'Staff').toString();
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: cardBorder),
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 18,
                              backgroundColor: const Color(0xFFF59E0B).withValues(alpha: 0.15),
                              child: Text(
                                name.isNotEmpty ? name[0].toUpperCase() : '?',
                                style: const TextStyle(color: Color(0xFFD97706), fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(name, style: TextStyle(color: textTitle, fontWeight: FontWeight.w700, fontSize: 13.5)),
                                  Text(
                                    code.isNotEmpty ? '$code · $desig' : desig,
                                    style: TextStyle(color: textSub, fontSize: 11.5),
                                  ),
                                ],
                              ),
                            ),
                            if (_canManageDepartments && _departments.isNotEmpty)
                              TextButton(
                                onPressed: () {
                                  Navigator.pop(ctx);
                                  _openAssignStaffDepartmentPicker();
                                },
                                child: const Text('Assign', style: TextStyle(color: Color(0xFF059669), fontWeight: FontWeight.w700, fontSize: 12)),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Widget _buildMetricCard({
    required IconData icon,
    required String value,
    required String label,
    required String caption,
    required Color color,
    required Color cardBg,
    required Color cardBorder,
    required Color textTitle,
    required Color textSub,
    VoidCallback? onTap,
  }) {
    final card = Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cardBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  value,
                  style: TextStyle(
                    color: textTitle,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                    height: 1.05,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    color: textSub,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 1),
                Text(
                  caption,
                  style: TextStyle(
                    color: textSub.withValues(alpha: 0.7),
                    fontSize: 10,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return card;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: card,
    );
  }

  // ================= EMPTY STATE =================
//   Widget _buildEmptyState({
//     required bool isDark,
//     required Color textTitle,
//     required Color textSub,
//   }) {
//     final searching = _searchQuery.trim().isNotEmpty;
//     return Padding(
//       padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
//       child: Center(
//         child: Container(
//           constraints: const BoxConstraints(maxWidth: 470),
//           padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 34),
//           decoration: BoxDecoration(
//             color: isDark
//                 ? Colors.white.withValues(alpha: 0.03)
//                 : Colors.white.withValues(alpha: 0.8),
//             borderRadius: BorderRadius.circular(22),
//             border: Border.all(
//               color: isDark
//                   ? Colors.white.withValues(alpha: 0.08)
//                   : const Color(0xFFE2E8F0),
//             ),
//           ),
//           child: Column(
//             mainAxisSize: MainAxisSize.min,
//             children: [
//               Container(
//                 width: 76,
//                 height: 76,
//                 decoration: BoxDecoration(
//                   shape: BoxShape.circle,
//                   gradient: LinearGradient(
//                     begin: Alignment.topLeft,
//                     end: Alignment.bottomRight,
//                     colors: [
//                       const Color(0xFF059669).withValues(alpha: 0.18),
//                       const Color(0xFF10B981).withValues(alpha: 0.06),
//                     ],
//                   ),
//                 ),
//                 child: Icon(
//                   searching
//                       ? Icons.search_off_rounded
//                       : Icons.account_tree_rounded,
//                   color: const Color(0xFF059669),
//                   size: 34,
//                 ),
//               ),
//               const SizedBox(height: 18),
//               Text(
//                 searching ? 'No units match your search' : 'No departments yet',
//                 textAlign: TextAlign.center,
//                 style: TextStyle(
//                   color: textTitle,
//                   fontSize: 17,
//                   fontWeight: FontWeight.w800,
//                 ),
//               ),
//               const SizedBox(height: 6),
//               Text(
//                 searching
//                     ? 'Try a different unit name or staff member.'
//                     : 'Create your first department to start organising teams and staff allocations.',
//                 textAlign: TextAlign.center,
//                 style: TextStyle(color: textSub, fontSize: 12.5, height: 1.45),
//               ),
//               if (!searching && _canManageDepartments) ...[
//                 const SizedBox(height: 20),
//                 ElevatedButton.icon(
//                   style: ElevatedButton.styleFrom(
//                     backgroundColor: const Color(0xFF059669),
//                     foregroundColor: Colors.white,
//                     elevation: 0,
//                     padding: const EdgeInsets.symmetric(
//                         horizontal: 18, vertical: 13),
//                     shape: RoundedRectangleBorder(
//                       borderRadius: BorderRadius.circular(12),
//                     ),
//                   ),
//                   icon: const Icon(Icons.add_rounded, size: 18),
//                   label: const Text(
//                     'Create First Department',
//                     style:
//                         TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
//                   ),
//                   onPressed: () => _openAddEditDeptDialog(null),
//                 ),
//               ],
//             ],
//           ),
//         ),
//       ),
//     );
//   }

  Widget _buildDepartmentCard({
    required Map<String, dynamic> dept,
    required String deptName,
    required List<dynamic> deptEmployees,
    required int maxMembers,
    required Color cardBg,
    required Color cardBorder,
    required Color textTitle,
    required Color textSub,
    required bool isDark,
  }) {
    final localIdx = _departments.indexWhere(
      (d) => d['department_id']?.toString() == dept['department_id']?.toString(),
    );
    final localUnitNo = localIdx >= 0
        ? '${localIdx + 1}'
        : (dept['department_id']?.toString() ?? '');
    return _DepartmentUnitCard(
      deptName: deptName,
      unitNumber: localUnitNo,
      isActive: dept['is_active'] == null ||
          dept['is_active'] == 1 ||
          dept['is_active'] == true,
      deptEmployees: deptEmployees,
      maxMembers: maxMembers,
      cardBg: cardBg,
      cardBorder: cardBorder,
      textTitle: textTitle,
      textSub: textSub,
      isDark: isDark,
      canManage: _canManageDepartments,
      onOpen: null,
      onEdit: () => _openAddEditDeptDialog(dept),
      onDelete: () => _confirmDeleteDept(dept),
    );
  }
}

// ================= DEPARTMENT CARD (HOVER + AVATARS) =================
class _DepartmentUnitCard extends StatefulWidget {
  final String deptName;
  final String unitNumber;
  final bool isActive;
  final List<dynamic> deptEmployees;
  final int maxMembers;
  final Color cardBg;
  final Color cardBorder;
  final Color textTitle;
  final Color textSub;
  final bool isDark;
  final bool canManage;
  final VoidCallback? onOpen;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _DepartmentUnitCard({
    required this.deptName,
    required this.unitNumber,
    this.isActive = true,
    required this.deptEmployees,
    required this.maxMembers,
    required this.cardBg,
    required this.cardBorder,
    required this.textTitle,
    required this.textSub,
    required this.isDark,
    required this.canManage,
    this.onOpen,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  State<_DepartmentUnitCard> createState() => _DepartmentUnitCardState();
}

class _DepartmentUnitCardState extends State<_DepartmentUnitCard> {
  bool _hovered = false;

  static const Color _accent = Color(0xFF059669);

  String _initialsOf(dynamic value) {
    final text = (value ?? '').toString().trim();
    if (text.isEmpty) return '?';
    final parts =
        text.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.length == 1) {
      return parts.first.substring(0, 1).toUpperCase();
    }
    return (parts.first.substring(0, 1) + parts.last.substring(0, 1))
        .toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final memberCount = widget.deptEmployees.length;
    final ratio = widget.maxMembers <= 0
        ? 0.0
        : (memberCount / widget.maxMembers).clamp(0.0, 1.0).toDouble();

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        transform: Matrix4.translationValues(0, _hovered ? -3 : 0, 0),
        decoration: BoxDecoration(
          color: widget.cardBg,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: _hovered
                ? _accent.withValues(alpha: 0.55)
                : widget.cardBorder,
            width: _hovered ? 1.4 : 1.1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: widget.isDark
                    ? (_hovered ? 0.35 : 0.22)
                    : (_hovered ? 0.14 : 0.09),
              ),
              blurRadius: _hovered ? 24 : 16,
              offset: Offset(0, _hovered ? 10 : 6),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: widget.onOpen,
            hoverColor: widget.onOpen != null ? _accent.withValues(alpha: 0.03) : Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ---- Card header ----
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(13),
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0xFF059669), Color(0xFF10B981)],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: _accent.withValues(alpha: 0.28),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          _initialsOf(widget.deptName),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              widget.deptName,
                              style: TextStyle(
                                color: widget.textTitle,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.2,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                Text(
                                  'UNIT ${widget.unitNumber}',
                                  style: TextStyle(
                                    color:
                                        widget.textSub.withValues(alpha: 0.75),
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.8,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (!widget.isActive) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFD97706).withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Text(
                                      'Inactive',
                                      style: TextStyle(
                                        color: Color(0xFFD97706),
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0284C7)
                              .withValues(alpha: widget.isDark ? 0.2 : 0.1),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.people_alt_rounded,
                                size: 12.5, color: Color(0xFF0284C7)),
                            const SizedBox(width: 4),
                            Text(
                              '$memberCount',
                              style: const TextStyle(
                                color: Color(0xFF0284C7),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (widget.canManage) ...[
                        const SizedBox(width: 2),
                        PopupMenuButton<String>(
                          tooltip: 'Manage unit',
                          padding: EdgeInsets.zero,
                          icon: Icon(Icons.more_horiz_rounded,
                              color: widget.textSub, size: 20),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          onSelected: (val) {
                            if (val == 'edit') {
                              widget.onEdit();
                            } else if (val == 'delete') {
                              widget.onDelete();
                            }
                          },
                          itemBuilder: (ctx) => [
                            PopupMenuItem(
                              value: 'edit',
                              height: 42,
                              child: Row(
                                children: [
                                  const Icon(Icons.edit_outlined,
                                      size: 17, color: _accent),
                                  const SizedBox(width: 10),
                                  const Text('Edit department',
                                      style: TextStyle(fontSize: 13)),
                                ],
                              ),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              height: 42,
                              child: Builder(
                                builder: (_) {
                                  final isActive = widget.isActive;
                                  final color = isActive
                                      ? const Color(0xFFD97706)
                                      : const Color(0xFF059669);
                                  return Row(
                                    children: [
                                      Icon(
                                        isActive
                                            ? Icons.pause_circle_outline_rounded
                                            : Icons.check_circle_outline_rounded,
                                        size: 17,
                                        color: color,
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        isActive
                                            ? 'Deactivate department'
                                            : 'Reactivate department',
                                        style: TextStyle(fontSize: 13, color: color),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 16),

                  // ---- Member avatars ----
                  if (memberCount == 0)
                    Container(
                      height: 34,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: widget.isDark
                            ? Colors.white.withValues(alpha: 0.03)
                            : const Color(0xFFCBD5E1),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: widget.cardBorder),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.person_add_alt_1_rounded,
                              size: 14, color: widget.textSub),
                          const SizedBox(width: 6),
                          Text(
                            'No staff assigned yet',
                            style: TextStyle(
                              color: widget.textSub,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    SizedBox(
                      height: 30,
                      child: Row(
                        children: [
                          _buildAvatarStack(),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              memberCount <= 3
                                  ? 'Team members'
                                  : 'and ${memberCount - 3} more',
                              style: TextStyle(
                                color: widget.textSub,
                                fontSize: 11.5,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  const Spacer(),

                  // ---- Footer ----
                  Divider(
                    height: 16,
                    color: widget.cardBorder.withValues(alpha: 0.6),
                  ),
                  Row(
                    children: [
                      const Icon(Icons.check_circle_rounded,
                          size: 14, color: _accent),
                      const SizedBox(width: 6),
                      Text(
                        memberCount == 0
                            ? 'Unassigned unit'
                            : '$memberCount active staff',
                        style: TextStyle(
                          color: widget.textSub,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (widget.onOpen != null) ...[
                        const Spacer(),
                        const Text(
                          'Open unit',
                          style: TextStyle(
                            color: _accent,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.arrow_forward_rounded,
                            size: 14, color: _accent),
                      ],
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

  Widget _buildAvatarStack() {
    final members = widget.deptEmployees.take(3).toList();
    final extra = widget.deptEmployees.length - members.length;
    const colors = [
      Color(0xFF059669),
      Color(0xFF0284C7),
      Color(0xFF7C3AED),
      Color(0xFFF59E0B),
    ];
    final width =
        20.0 * members.length + (extra > 0 ? 30.0 : 10.0);
    return SizedBox(
      width: width,
      height: 30,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < members.length; i++)
            Positioned(
              left: i * 20.0,
              top: 0,
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colors[i % colors.length],
                  border: Border.all(color: widget.cardBg, width: 2),
                ),
                alignment: Alignment.center,
                child: Text(
                  _initialsOf(members[i]['full_name']),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          if (extra > 0)
            Positioned(
              left: members.length * 20.0,
              top: 0,
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.isDark
                      ? const Color(0xFF334155)
                      : const Color(0xFFCBD5E1),
                  border: Border.all(color: widget.cardBg, width: 2),
                ),
                alignment: Alignment.center,
                child: Text(
                  '+$extra',
                  style: TextStyle(
                    color: widget.textSub,
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
