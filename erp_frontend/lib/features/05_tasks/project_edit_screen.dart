import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../core/theme/theme_controller.dart';
import '../../core/widgets/botanical_background.dart';
import '../../core/network/api_client.dart';

class ProjectEditScreen extends StatefulWidget {
  final Map<String, dynamic>? project; // null means CREATE mode, passed means EDIT mode
  final int? nextProjectNumber;
  final VoidCallback? onProjectUpdated;

  const ProjectEditScreen({
    super.key,
    this.project,
    this.nextProjectNumber,
    this.onProjectUpdated,
  });

  @override
  State<ProjectEditScreen> createState() => _ProjectEditScreenState();
}

class _ProjectEditScreenState extends State<ProjectEditScreen> {
  final _formKey = GlobalKey<FormState>();
  bool _isSaving = false;
  bool _isLoadingData = false;

  late TextEditingController _codeCtrl;
  late TextEditingController _nameCtrl;
  late TextEditingController _clientCtrl;
  late TextEditingController _descCtrl;

  int? _selectedManagerId;
  int? _selectedLeaderId;
  int? _selectedDeptId;
  String _selectedStatus = 'Active';
  String _selectedPriority = 'MEDIUM';
  DateTime? _startDate;
  DateTime? _targetEndDate;
  final List<int> _selectedMemberIds = [];

  List<dynamic> _employees = [];
  List<dynamic> _departments = [];

  bool get isEdit => widget.project != null;

  String _normalizeProjectStatus(dynamic raw) {
    final s = (raw ?? 'Active').toString().trim().toUpperCase().replaceAll(RegExp(r'[\s_-]+'), '_');
    switch (s) {
      case 'PLANNING':
        return 'Planning';
      case 'ON_HOLD':
      case 'ONHOLD':
        return 'On Hold';
      case 'COMPLETED':
      case 'COMPLETE':
      case 'DONE':
        return 'Completed';
      case 'ARCHIVED':
        return 'Archived';
      default:
        return 'Active';
    }
  }

  @override
  void initState() {
    super.initState();
    final p = widget.project;

    _codeCtrl = TextEditingController(text: isEdit ? (p!['project_code'] ?? '') : 'PRJ-${widget.nextProjectNumber ?? 101}');
    _nameCtrl = TextEditingController(text: isEdit ? (p!['project_name'] ?? '') : '');
    _clientCtrl = TextEditingController(text: isEdit ? (p!['client_name'] ?? '') : '');
    _descCtrl = TextEditingController(text: isEdit ? (p!['description'] ?? '') : '');
    _selectedManagerId = isEdit ? p!['head_user_id'] : null;
    _selectedLeaderId = isEdit ? p!['project_leader_id'] : null;
    _selectedDeptId = isEdit ? p!['department_id'] : null;
    _selectedStatus = isEdit ? _normalizeProjectStatus(p!['status']) : 'Active';
    _selectedPriority = isEdit ? (p!['priority'] ?? 'MEDIUM').toString().toUpperCase() : 'MEDIUM';

    if (isEdit && p!['start_date'] != null) {
      try {
        _startDate = DateTime.parse(p['start_date'].toString().split('T')[0]);
      } catch (_) {}
    } else {
      _startDate = DateTime.now();
    }

    if (isEdit && p!['target_end_date'] != null) {
      try {
        _targetEndDate = DateTime.parse(p['target_end_date'].toString().split('T')[0]);
      } catch (_) {}
    } else {
      _targetEndDate = DateTime.now().add(const Duration(days: 30));
    }

    _loadInitialData();
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    _clientCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() => _isLoadingData = true);
    try {
      // 1. Fetch Employees
      final empRes = await ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/hr/employees'));
      if (empRes.statusCode == 200) {
        final data = jsonDecode(empRes.body);
        if (data['success'] == true && data['data'] != null) {
          _employees = data['data'];
          if (!isEdit && _employees.isNotEmpty && _selectedLeaderId == null) {
            _selectedLeaderId = _employees[0]['employee_id'];
          }
        }
      }

      // 2. Fetch Departments
      final deptRes = await ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/hr/departments'));
      if (deptRes.statusCode == 200) {
        final data = jsonDecode(deptRes.body);
        if (data['success'] == true && data['data'] != null) {
          _departments = data['data'];
          // 👇 Ye 3 lines add karo taaki pehle se bana hua department select ho
          if (!isEdit && _departments.isNotEmpty && _selectedDeptId == null) {
            _selectedDeptId = int.tryParse(_departments[0]['department_id']?.toString() ?? '');
          }
        }
      }

      // 3. If Edit mode, load project members
      if (isEdit) {
        final prjId = widget.project!['project_id'];
        final prjRes = await ApiClient.get(Uri.parse('${ApiClient.apiHost}/api/projects/$prjId'));
        if (prjRes.statusCode == 200) {
          final data = jsonDecode(prjRes.body);
          if (data['success'] == true && data['data'] != null) {
            final details = data['data'];
            if (details['members'] != null && details['members'] is List) {
              _selectedMemberIds.clear();
              for (final m in details['members']) {
                if (m['employee_id'] != null) {
                  _selectedMemberIds.add(m['employee_id'] as int);
                }
              }
            }
          }
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _isLoadingData = false);
  }

  Future<void> _saveProject() async {
    if (!_formKey.currentState!.validate()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter all required fields!'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final payload = {
        'project_code': _codeCtrl.text.trim().toUpperCase(),
        'project_name': _nameCtrl.text.trim(),
        'client_name': _clientCtrl.text.trim().isEmpty ? null : _clientCtrl.text.trim(),
        'description': _descCtrl.text.trim().isEmpty ? null : _descCtrl.text.trim(),
        'department_id': _selectedDeptId,
        'head_user_id': _selectedManagerId,
        'project_leader_id': _selectedLeaderId,
        'priority': _selectedPriority,
        'status': _selectedStatus,
        'start_date': _startDate != null ? _formatDateDb(_startDate!) : null,
        'target_end_date': _targetEndDate != null ? _formatDateDb(_targetEndDate!) : null,
        'member_ids': _selectedMemberIds,
      };

      final http.Response res;
      if (isEdit) {
        final projectId = widget.project!['project_id'];
        res = await ApiClient.put(
          Uri.parse('${ApiClient.apiHost}/api/projects/$projectId'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        );
      } else {
        res = await ApiClient.post(
          Uri.parse('${ApiClient.apiHost}/api/projects'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        );
      }

      final data = jsonDecode(res.body);
      if (!mounted) return;

      if ((res.statusCode == 200 || res.statusCode == 201) && data['success'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.check_circle_rounded, color: Colors.white),
                const SizedBox(width: 8),
                Text(isEdit ? 'Project updated successfully!' : 'Project created successfully!'),
              ],
            ),
            backgroundColor: const Color(0xFF059669),
          ),
        );
        widget.onProjectUpdated?.call();
        Navigator.pop(context, true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(data['message'] ?? (isEdit ? 'Failed to update project' : 'Failed to create project')),
            backgroundColor: Colors.redAccent,
          ),
        );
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

  String _formatDateDb(DateTime d) {
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  String _formatDateDisplay(DateTime? d) {
    if (d == null) return 'Select Date';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeController.isDarkMode.value;
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobile = screenWidth < 700;

    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final cardBorder = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFF94A3B8);
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? Colors.white60 : const Color(0xFF64748B);

    final Widget mainContent = SafeArea(
      child: Column(
        children: [
          // 1. TOP HEADER
          _buildHeader(textTitle, textSub, cardBorder, isDark, isMobile),

          // 2. FORM CONTENT
          Expanded(
            child: _isLoadingData
                ? const Center(child: CircularProgressIndicator(color: Color(0xFF059669)))
                : Form(
              key: _formKey,
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: isMobile ? 14 : 24,
                  vertical: isMobile ? 14 : 20,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 960),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // CARD 1: Identity & Status
                        _buildCard(
                          title: 'Project Identity & Status',
                          subtitle: 'Unique code, project name, delivery priority and stage',
                          icon: Icons.folder_special_outlined,
                          isDark: isDark,
                          cardBg: cardBg,
                          borderColor: cardBorder,
                          textTitle: textTitle,
                          textSub: textSub,
                          children: [
                            // Row 1: Code & Status
                            _buildResponsiveRow(
                              isMobile: isMobile,
                              first: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildLabel('Project Code *', isDark),
                                  TextFormField(
                                    controller: _codeCtrl,
                                    textCapitalization: TextCapitalization.characters,
                                    style: TextStyle(color: textTitle, fontSize: 13.5, fontWeight: FontWeight.bold),
                                    decoration: _inputDecoration('e.g. PRJ-101', Icons.tag_rounded, isDark),
                                    validator: (v) => v!.trim().isEmpty ? 'Project code required' : null,
                                  ),
                                ],
                              ),
                              second: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildLabel('Lifecycle Status', isDark),
                                  DropdownButtonFormField<String>(
                                    value: _selectedStatus,
                                    isExpanded: true,
                                    dropdownColor: cardBg,
                                    style: TextStyle(color: textTitle, fontSize: 13.5, fontWeight: FontWeight.w600),
                                    decoration: _inputDecoration('Status', Icons.flag_outlined, isDark),
                                    items: const [
                                      DropdownMenuItem(value: 'Active', child: Text('Active (In Progress)')),
                                      DropdownMenuItem(value: 'Planning', child: Text('Planning Stage')),
                                      DropdownMenuItem(value: 'On Hold', child: Text('On Hold (Paused)')),
                                      DropdownMenuItem(value: 'Completed', child: Text('Completed (Delivered)')),
                                      DropdownMenuItem(value: 'Archived', child: Text('Archived')),
                                    ],
                                    onChanged: (val) {
                                      if (val != null) setState(() => _selectedStatus = val);
                                    },
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 14),

                            // Row 2: Project Title
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildLabel('Project Name / Title *', isDark),
                                TextFormField(
                                  controller: _nameCtrl,
                                  style: TextStyle(color: textTitle, fontSize: 14, fontWeight: FontWeight.bold),
                                  decoration: _inputDecoration('e.g. Embedded Hardware Batch Assembly', Icons.assignment_outlined, isDark),
                                  validator: (v) => v!.trim().isEmpty ? 'Project name is required' : null,
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),

                            // Row 3: Priority Selector Chips
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildLabel('Project Priority Level', isDark),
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
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),

                        // CARD 2: Department, Client & Team Leadership
                        _buildCard(
                          title: 'Department, Client & Leadership',
                          subtitle: 'Assign owner, responsible department, and customer details',
                          icon: Icons.people_outline_rounded,
                          isDark: isDark,
                          cardBg: cardBg,
                          borderColor: cardBorder,
                          textTitle: textTitle,
                          textSub: textSub,
                          children: [
                            _buildResponsiveRow(
                              isMobile: isMobile,
                              first: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildLabel('Client / Customer Name', isDark),
                                  TextFormField(
                                    controller: _clientCtrl,
                                    style: TextStyle(color: textTitle, fontSize: 13.5),
                                    decoration: _inputDecoration('e.g. Apex Tech Solutions', Icons.business_outlined, isDark),
                                  ),
                                ],
                              ),
                              second: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildLabel('Project Manager', isDark),
                                  _ProjectSearchableSingleDropdown(
                                    hint: 'Unassigned (No Manager)',
                                    icon: Icons.manage_accounts_outlined,
                                    selectedId: _selectedManagerId,
                                    employees: _employees,
                                    onChanged: (val) => setState(() => _selectedManagerId = val),
                                    isDark: isDark,
                                    cardBg: cardBg,
                                    borderColor: cardBorder,
                                    textTitle: textTitle,
                                    textSub: textSub,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            // Project Leader dropdown
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildLabel('Project Leader', isDark),
                                _ProjectSearchableSingleDropdown(
                                  hint: 'Unassigned (No Leader)',
                                  icon: Icons.shield_outlined,
                                  selectedId: _selectedLeaderId,
                                  employees: _employees,
                                  onChanged: (val) => setState(() => _selectedLeaderId = val),
                                  isDark: isDark,
                                  cardBg: cardBg,
                                  borderColor: cardBorder,
                                  textTitle: textTitle,
                                  textSub: textSub,
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),

                            // Multi-Select Searchable Team Members Dropdown + Selected Chips
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    _buildLabel('Assigned Team Members (${_selectedMemberIds.length})', isDark),
                                    if (_selectedMemberIds.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(bottom: 6),
                                        child: InkWell(
                                          onTap: () => setState(() => _selectedMemberIds.clear()),
                                          child: const Text(
                                            'Clear All',
                                            style: TextStyle(
                                              color: Colors.redAccent,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                _ProjectSearchableMultiDropdown(
                                  hint: 'Select team members...',
                                  icon: Icons.group_add_outlined,
                                  selectedIds: _selectedMemberIds,
                                  employees: _employees,
                                  onToggle: (id, selected) {
                                    setState(() {
                                      if (selected) {
                                        if (!_selectedMemberIds.contains(id)) {
                                          _selectedMemberIds.add(id);
                                        }
                                      } else {
                                        _selectedMemberIds.remove(id);
                                      }
                                    });
                                  },
                                  isDark: isDark,
                                  cardBg: cardBg,
                                  borderColor: cardBorder,
                                  textTitle: textTitle,
                                  textSub: textSub,
                                ),
                                if (_selectedMemberIds.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: _employees
                                        .where((e) => _selectedMemberIds.contains(e['employee_id']))
                                        .map<Widget>((e) {
                                      final id = e['employee_id'] as int;
                                      return Chip(
                                        backgroundColor: const Color(0xFF059669).withValues(alpha: 0.1),
                                        side: BorderSide(color: const Color(0xFF059669).withValues(alpha: 0.35)),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                        label: Text(
                                          '${e['full_name']} (${e['emp_code'] ?? 'EMP'})',
                                          style: const TextStyle(
                                            color: Color(0xFF059669),
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        deleteIcon: const Icon(Icons.close_rounded, size: 15, color: Color(0xFF059669)),
                                        onDeleted: () => setState(() => _selectedMemberIds.remove(id)),
                                      );
                                    }).toList(),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),

                        // CARD 3: Timeline & Dates
                        _buildCard(
                          title: 'Delivery Timeline & Deadlines',
                          subtitle: 'Set the kickoff date and estimated target completion',
                          icon: Icons.calendar_month_outlined,
                          isDark: isDark,
                          cardBg: cardBg,
                          borderColor: cardBorder,
                          textTitle: textTitle,
                          textSub: textSub,
                          children: [
                            _buildResponsiveRow(
                              isMobile: isMobile,
                              first: _buildDatePickerField(
                                label: 'Start Date (Kickoff)',
                                date: _startDate,
                                isDark: isDark,
                                textTitle: textTitle,
                                textSub: textSub,
                                onTap: () async {
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: _startDate ?? DateTime.now(),
                                    firstDate: DateTime(2020),
                                    lastDate: DateTime(2035),
                                  );
                                  if (picked != null) setState(() => _startDate = picked);
                                },
                              ),
                              second: _buildDatePickerField(
                                label: 'Target Completion Date',
                                date: _targetEndDate,
                                isDark: isDark,
                                textTitle: textTitle,
                                textSub: textSub,
                                onTap: () async {
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: _targetEndDate ?? DateTime.now().add(const Duration(days: 30)),
                                    firstDate: DateTime(2020),
                                    lastDate: DateTime(2035),
                                  );
                                  if (picked != null) setState(() => _targetEndDate = picked);
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),

                        // CARD 4: Technical Scope & Description
                        _buildCard(
                          title: 'Technical Scope & Deliverables',
                          subtitle: 'Architecture specs, requirements, deliverables & notes',
                          icon: Icons.description_outlined,
                          isDark: isDark,
                          cardBg: cardBg,
                          borderColor: cardBorder,
                          textTitle: textTitle,
                          textSub: textSub,
                          children: [
                            _buildLabel('Scope Description & Technical Deliverables', isDark),
                            TextFormField(
                              controller: _descCtrl,
                              minLines: 4,
                              maxLines: 8,
                              style: TextStyle(color: textTitle, fontSize: 13.5),
                              decoration: _inputDecoration(
                                'Enter detailed project scope, customer expectations, architecture, notes...',
                                Icons.notes_rounded,
                                isDark,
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

          // 3. MOBILE BOTTOM ACTION BAR
          if (isMobile) _buildMobileBottomBar(isDark, cardBorder),
        ],
      ),
    );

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
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: Icon(Icons.arrow_back, color: isDark ? Colors.white70 : const Color(0xFF334155), size: 20),
            tooltip: 'Back',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  isEdit ? 'Edit Project Scope' : 'Create Deliverable Project',
                  style: TextStyle(
                    color: textTitle,
                    fontSize: isMobile ? 16 : 18,
                    fontWeight: FontWeight.bold,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  isEdit
                      ? 'Code: ${_codeCtrl.text} • Scope, Timeline & Team Allocation'
                      : 'Initialize new project deliverable, leader, timeline & team',
                  style: TextStyle(color: textSub, fontSize: isMobile ? 11 : 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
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
            onPressed: _isSaving ? null : _saveProject,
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
              _isSaving ? 'Saving...' : (isEdit ? (isMobile ? 'Save' : 'Save Changes') : (isMobile ? 'Create' : 'Create Project')),
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: isMobile ? 12 : 13),
            ),
          ),
        ],
      ),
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

  Widget _buildMobileBottomBar(bool isDark, Color borderColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        border: Border(top: BorderSide(color: borderColor)),
      ),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                side: BorderSide(color: borderColor),
              ),
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w600)),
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
              onPressed: _isSaving ? null : _saveProject,
              icon: _isSaving
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.check_circle_outline, size: 16),
              label: Text(
                _isSaving ? 'Saving...' : (isEdit ? 'Save Changes' : 'Create Project'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResponsiveRow({
    required bool isMobile,
    required Widget first,
    required Widget second,
  }) {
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

  Widget _buildPriorityChip(String key, String label, Color color) {
    final isSelected = _selectedPriority == key;
    final isDark = ThemeController.isDarkMode.value;

    return InkWell(
      onTap: () => setState(() => _selectedPriority = key),
      borderRadius: BorderRadius.circular(8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected
              ? color.withValues(alpha: isDark ? 0.25 : 0.12)
              : (isDark ? Colors.white.withValues(alpha: 0.04) : Colors.white),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? color : (isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
            width: isSelected ? 1.6 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: isSelected ? color : Colors.grey, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? color : (isDark ? Colors.white70 : const Color(0xFF475569)),
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDatePickerField({
    required String label,
    required DateTime? date,
    required bool isDark,
    required Color textTitle,
    required Color textSub,
    required VoidCallback onTap,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(label, isDark),
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: isDark ? Colors.white.withValues(alpha: 0.04) : Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
            ),
            child: Row(
              children: [
                const Icon(Icons.calendar_month_outlined, color: Color(0xFF059669), size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _formatDateDisplay(date),
                    style: TextStyle(
                      color: date != null ? textTitle : textSub,
                      fontSize: 13,
                      fontWeight: date != null ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                ),
                Icon(Icons.arrow_drop_down, color: textSub, size: 20),
              ],
            ),
          ),
        ),
      ],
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

  InputDecoration _inputDecoration(String hint, IconData? icon, bool isDark) {
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(color: isDark ? Colors.white30 : const Color(0xFF94A3B8), fontSize: 13),
      prefixIcon: icon != null
          ? Icon(icon, color: const Color(0xFF059669), size: 18)
          : null,
      filled: true,
      fillColor: isDark ? Colors.white.withValues(alpha: 0.04) : Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: isDark ? Colors.white12 : const Color(0xFFCBD5E1))),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: isDark ? Colors.white12 : const Color(0xFFCBD5E1))),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF059669), width: 1.5)),
    );
  }
}

class _ProjectSearchableSingleDropdown extends StatefulWidget {
  const _ProjectSearchableSingleDropdown({
    required this.hint,
    required this.icon,
    required this.selectedId,
    required this.employees,
    required this.onChanged,
    required this.isDark,
    required this.cardBg,
    required this.borderColor,
    required this.textTitle,
    required this.textSub,
  });

  final String hint;
  final IconData icon;
  final int? selectedId;
  final List<dynamic> employees;
  final ValueChanged<int?> onChanged;
  final bool isDark;
  final Color cardBg;
  final Color borderColor;
  final Color textTitle;
  final Color textSub;

  @override
  State<_ProjectSearchableSingleDropdown> createState() => _ProjectSearchableSingleDropdownState();
}

class _ProjectSearchableSingleDropdownState extends State<_ProjectSearchableSingleDropdown> {
  final LayerLink _layerLink = LayerLink();
  final TextEditingController _searchCtrl = TextEditingController();
  OverlayEntry? _overlayEntry;
  bool _isOpen = false;

  @override
  void dispose() {
    _removeOverlay();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _removeOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
    if (_isOpen && mounted) {
      setState(() => _isOpen = false);
    } else {
      _isOpen = false;
    }
  }

  void _toggle() {
    if (_isOpen) {
      _removeOverlay();
    } else {
      _openOverlay();
    }
  }

  void _openOverlay() {
    _searchCtrl.clear();
    final renderBox = context.findRenderObject() as RenderBox?;
    final width = renderBox?.size.width ?? 320.0;
    final overlay = Overlay.of(context);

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
            width: width,
            child: CompositedTransformFollower(
              link: _layerLink,
              showWhenUnlinked: false,
              offset: const Offset(0, 50),
              child: Material(
                color: Colors.transparent,
                child: StatefulBuilder(
                  builder: (ctx, setOverlayState) {
                    final q = _searchCtrl.text.trim().toLowerCase();
                    final filtered = widget.employees.where((e) {
                      if (q.isEmpty) return true;
                      final text = '${e['full_name'] ?? ''} ${e['emp_code'] ?? ''} ${e['department_name'] ?? ''}'.toLowerCase();
                      return text.contains(q);
                    }).toList();

                    return Container(
                      constraints: const BoxConstraints(maxHeight: 280),
                      decoration: BoxDecoration(
                        color: widget.isDark ? const Color(0xFF0F172A) : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: widget.borderColor),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: widget.isDark ? 0.35 : 0.1),
                            blurRadius: 16,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
                            child: SizedBox(
                              height: 36,
                              child: TextField(
                                controller: _searchCtrl,
                                autofocus: true,
                                style: TextStyle(color: widget.textTitle, fontSize: 13),
                                onChanged: (_) => setOverlayState(() {}),
                                decoration: InputDecoration(
                                  hintText: 'Search leader by name or ID...',
                                  hintStyle: TextStyle(color: widget.textSub, fontSize: 12.5),
                                  prefixIcon: Icon(Icons.search_rounded, size: 17, color: widget.textSub),
                                  prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  filled: true,
                                  fillColor: widget.isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC),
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
                                    borderSide: const BorderSide(color: Color(0xFF059669)),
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
                                InkWell(
                                  onTap: () {
                                    widget.onChanged(null);
                                    _removeOverlay();
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            'Unassigned (No Leader)',
                                            style: TextStyle(color: widget.textSub, fontSize: 13),
                                          ),
                                        ),
                                        if (widget.selectedId == null)
                                          const Icon(Icons.check_rounded, size: 16, color: Color(0xFF059669)),
                                      ],
                                    ),
                                  ),
                                ),
                                if (filtered.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Center(
                                      child: Text('No matching leader', style: TextStyle(color: widget.textSub, fontSize: 12.5)),
                                    ),
                                  )
                                else
                                  ...filtered.map((e) {
                                    final id = e['employee_id'] as int;
                                    final selected = widget.selectedId == id;
                                    return InkWell(
                                      onTap: () {
                                        widget.onChanged(id);
                                        _removeOverlay();
                                      },
                                      child: Container(
                                        color: selected
                                            ? const Color(0xFF059669).withValues(alpha: 0.08)
                                            : Colors.transparent,
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                '${e['full_name']} (${e['emp_code'] ?? 'EMP'})',
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: selected ? const Color(0xFF059669) : widget.textTitle,
                                                  fontSize: 13,
                                                  fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                                                ),
                                              ),
                                            ),
                                            if (selected)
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
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );

    overlay.insert(_overlayEntry!);
    setState(() => _isOpen = true);
  }

  @override
  Widget build(BuildContext context) {
    final selectedEmp = widget.selectedId == null
        ? null
        : widget.employees.cast<dynamic>().firstWhere(
              (e) => e['employee_id'] == widget.selectedId,
              orElse: () => null,
            );
    final label = selectedEmp != null
        ? '${selectedEmp['full_name']} (${selectedEmp['emp_code'] ?? 'EMP'})'
        : widget.hint;

    return CompositedTransformTarget(
      link: _layerLink,
      child: InkWell(
        onTap: _toggle,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: widget.isDark ? Colors.white.withValues(alpha: 0.04) : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _isOpen ? const Color(0xFF059669) : (widget.isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
              width: _isOpen ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(widget.icon, color: const Color(0xFF059669), size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selectedEmp != null ? widget.textTitle : widget.textSub,
                    fontSize: 13.5,
                  ),
                ),
              ),
              Icon(
                _isOpen ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                color: widget.textSub,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProjectSearchableMultiDropdown extends StatefulWidget {
  const _ProjectSearchableMultiDropdown({
    required this.hint,
    required this.icon,
    required this.selectedIds,
    required this.employees,
    required this.onToggle,
    required this.isDark,
    required this.cardBg,
    required this.borderColor,
    required this.textTitle,
    required this.textSub,
  });

  final String hint;
  final IconData icon;
  final List<int> selectedIds;
  final List<dynamic> employees;
  final void Function(int id, bool selected) onToggle;
  final bool isDark;
  final Color cardBg;
  final Color borderColor;
  final Color textTitle;
  final Color textSub;

  @override
  State<_ProjectSearchableMultiDropdown> createState() => _ProjectSearchableMultiDropdownState();
}

class _ProjectSearchableMultiDropdownState extends State<_ProjectSearchableMultiDropdown> {
  final LayerLink _layerLink = LayerLink();
  final TextEditingController _searchCtrl = TextEditingController();
  OverlayEntry? _overlayEntry;
  bool _isOpen = false;

  @override
  void dispose() {
    _removeOverlay();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _removeOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
    if (_isOpen && mounted) {
      setState(() => _isOpen = false);
    } else {
      _isOpen = false;
    }
  }

  void _toggle() {
    if (_isOpen) {
      _removeOverlay();
    } else {
      _openOverlay();
    }
  }

  void _openOverlay() {
    _searchCtrl.clear();
    final renderBox = context.findRenderObject() as RenderBox?;
    final width = renderBox?.size.width ?? 360.0;
    final overlay = Overlay.of(context);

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
            width: width,
            child: CompositedTransformFollower(
              link: _layerLink,
              showWhenUnlinked: false,
              offset: const Offset(0, 50),
              child: Material(
                color: Colors.transparent,
                child: StatefulBuilder(
                  builder: (ctx, setOverlayState) {
                    final q = _searchCtrl.text.trim().toLowerCase();
                    final filtered = widget.employees.where((e) {
                      if (q.isEmpty) return true;
                      final text = '${e['full_name'] ?? ''} ${e['emp_code'] ?? ''} ${e['department_name'] ?? ''}'.toLowerCase();
                      return text.contains(q);
                    }).toList();

                    return Container(
                      constraints: const BoxConstraints(maxHeight: 300),
                      decoration: BoxDecoration(
                        color: widget.isDark ? const Color(0xFF0F172A) : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: widget.borderColor),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: widget.isDark ? 0.35 : 0.1),
                            blurRadius: 16,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
                            child: SizedBox(
                              height: 36,
                              child: TextField(
                                controller: _searchCtrl,
                                autofocus: true,
                                style: TextStyle(color: widget.textTitle, fontSize: 13),
                                onChanged: (_) => setOverlayState(() {}),
                                decoration: InputDecoration(
                                  hintText: 'Search team member by name or ID...',
                                  hintStyle: TextStyle(color: widget.textSub, fontSize: 12.5),
                                  prefixIcon: Icon(Icons.search_rounded, size: 17, color: widget.textSub),
                                  prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  filled: true,
                                  fillColor: widget.isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC),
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
                                    borderSide: const BorderSide(color: Color(0xFF059669)),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Divider(height: 1, color: widget.borderColor),
                          Flexible(
                            child: filtered.isEmpty
                                ? Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Center(
                                      child: Text('No matching member', style: TextStyle(color: widget.textSub, fontSize: 12.5)),
                                    ),
                                  )
                                : ListView.builder(
                                    padding: const EdgeInsets.symmetric(vertical: 4),
                                    shrinkWrap: true,
                                    itemCount: filtered.length,
                                    itemBuilder: (_, i) {
                                      final e = filtered[i];
                                      final id = e['employee_id'] as int;
                                      final checked = widget.selectedIds.contains(id);
                                      final dept = (e['department_name'] ?? '').toString().trim();
                                      return InkWell(
                                        onTap: () {
                                          widget.onToggle(id, !checked);
                                          setOverlayState(() {});
                                        },
                                        child: Container(
                                          color: checked
                                              ? const Color(0xFF059669).withValues(alpha: 0.08)
                                              : Colors.transparent,
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                          child: Row(
                                            children: [
                                              Checkbox(
                                                value: checked,
                                                activeColor: const Color(0xFF059669),
                                                visualDensity: VisualDensity.compact,
                                                onChanged: (v) {
                                                  widget.onToggle(id, v == true);
                                                  setOverlayState(() {});
                                                },
                                              ),
                                              const SizedBox(width: 4),
                                              Expanded(
                                                child: Text(
                                                  dept.isNotEmpty
                                                      ? '${e['full_name']} (${e['emp_code'] ?? 'EMP'}) • $dept'
                                                      : '${e['full_name']} (${e['emp_code'] ?? 'EMP'})',
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: checked ? const Color(0xFF059669) : widget.textTitle,
                                                    fontSize: 13,
                                                    fontWeight: checked ? FontWeight.w600 : FontWeight.normal,
                                                  ),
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
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );

    overlay.insert(_overlayEntry!);
    setState(() => _isOpen = true);
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.selectedIds.length;
    final label = count == 0
        ? widget.hint
        : '$count team member${count == 1 ? '' : 's'} selected';

    return CompositedTransformTarget(
      link: _layerLink,
      child: InkWell(
        onTap: _toggle,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: widget.isDark ? Colors.white.withValues(alpha: 0.04) : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _isOpen ? const Color(0xFF059669) : (widget.isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
              width: _isOpen ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(widget.icon, color: const Color(0xFF059669), size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: count > 0 ? widget.textTitle : widget.textSub,
                    fontSize: 13.5,
                    fontWeight: count > 0 ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
              ),
              Icon(
                _isOpen ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                color: widget.textSub,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
