import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/network/api_client.dart';
import '../../core/network/session_manager.dart';
import '../../core/theme/theme_controller.dart';
import 'project_tasks_screen.dart' show buildTaskQueryParams;
import 'task_details_screen.dart';

class TaskReviewScreen extends StatefulWidget {
  const TaskReviewScreen({super.key, this.onReviewChanged});

  final VoidCallback? onReviewChanged;

  @override
  State<TaskReviewScreen> createState() => _TaskReviewScreenState();
}

class _TaskReviewScreenState extends State<TaskReviewScreen> {
  final String _apiHost = ApiClient.apiHost;
  final TextEditingController _searchCtrl = TextEditingController();

  bool _loading = true;
  String? _error;
  List<dynamic> _reviewTasks = [];
  String _scopeFilter = 'ALL'; // 'ALL', 'PROJECT', 'GENERAL'
  String _search = '';
  int? _busyTaskId;

  String _role = 'Employee';
  int? _employeeId;
  Map<String, bool> _permissions = {};

  @override
  void initState() {
    super.initState();
    _loadReviewTasks();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool get _isAdmin {
    final r = _role.trim().toLowerCase();
    return r == 'super admin' || r == 'admin';
  }

  Future<void> _loadReviewTasks() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final session = await SessionManager.getUserSession();
      final perms = await SessionManager.getPermissions();
      _role = (session['role'] ?? 'Employee').toString();
      _employeeId = int.tryParse(
        (session['employee_id'] ?? session['employeeId'] ?? '').toString(),
      );
      _permissions = perms;

      final queryParams = buildTaskQueryParams(
        role: _role,
        permissions: _permissions,
        employeeId: _employeeId,
        userId: session['userId'],
      );
      final queryStr = queryParams.isNotEmpty ? '?${queryParams.join('&')}' : '';
      final res = await ApiClient.get(Uri.parse('$_apiHost/api/tasks$queryStr'));
      if (res.statusCode != 200) {
        throw Exception('Failed to load review tasks (${res.statusCode})');
      }
      final body = jsonDecode(res.body);
      final all = (body['data'] as List?) ?? [];
      final pending = all.where((t) {
        final status = (t['status'] ?? '').toString().trim().toUpperCase();
        if (status != 'REVIEW') return false;
        if (_isAdmin) return true;
        if (_employeeId == null) return false;
        final isAssignedBy =
            int.tryParse('${t['assigned_by'] ?? ''}') == _employeeId;
        if (isAssignedBy) return true;
        if (t['project_id'] != null) {
          final isLeader =
              int.tryParse('${t['project_leader_id'] ?? ''}') == _employeeId;
          final isManager =
              int.tryParse('${t['head_user_id'] ?? ''}') == _employeeId;
          if (isLeader || isManager) return true;
        }
        final reviewers = (t['reviewers'] as List?) ?? [];
        if (reviewers.isEmpty) return false;
        return reviewers.any(
          (r) => int.tryParse('${r['employee_id'] ?? ''}') == _employeeId,
        );
      }).toList();

      if (!mounted) return;
      setState(() {
        _reviewTasks = pending;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _handleReviewAction(dynamic task, {required bool approve}) async {
    final taskId = int.tryParse('${task['task_id'] ?? ''}') ?? 0;
    if (taskId <= 0 || _busyTaskId != null) return;
    setState(() => _busyTaskId = taskId);
    try {
      final endpoint = approve ? 'approve' : 'reject-review';
      final res = await ApiClient.post(
        Uri.parse('$_apiHost/api/tasks/$taskId/$endpoint'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({}),
      );
      final body = jsonDecode(res.body);
      if (res.statusCode == 200 && body['success'] == true) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              body['message'] ?? (approve ? 'Task approved!' : 'Task sent back for revision.'),
            ),
            backgroundColor: approve ? const Color(0xFF059669) : const Color(0xFFD97706),
          ),
        );
        await _loadReviewTasks();
        widget.onReviewChanged?.call();
      } else {
        throw Exception(body['message'] ?? 'Action failed');
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyTaskId = null);
    }
  }

  Color _priorityColor(String p) {
    switch (p.toUpperCase()) {
      case 'URGENT':
        return const Color(0xFFDC2626);
      case 'HIGH':
        return const Color(0xFFEA580C);
      case 'LOW':
        return const Color(0xFF64748B);
      default:
        return const Color(0xFFD97706);
    }
  }

  List<dynamic> get _filteredTasks {
    final q = _search.trim().toLowerCase();
    return _reviewTasks.where((t) {
      final hasProject = t['project_id'] != null;
      if (_scopeFilter == 'PROJECT' && !hasProject) return false;
      if (_scopeFilter == 'GENERAL' && hasProject) return false;
      if (q.isEmpty) return true;
      final hay = [
        t['title'],
        t['description'],
        t['project_name'],
        t['project_code'],
        t['assigned_worker'],
        t['assigned_by_name'],
        '#${t['task_id']}',
      ].map((v) => '${v ?? ''}').join(' ').toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeController.isDarkMode.value;
    final cardBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final border = isDark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFFCBD5E1);
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? Colors.white60 : const Color(0xFF64748B);
    final list = _filteredTasks;

    final isMobile = MediaQuery.sizeOf(context).width < 700;
    final canPopMobile = isMobile && Navigator.canPop(context);

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (canPopMobile) ...[
              IconButton(
                icon: Icon(Icons.arrow_back_rounded, size: 21, color: textTitle),
                onPressed: () => Navigator.pop(context),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              ),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      'Task Review',
                      style: TextStyle(color: textTitle, fontSize: isMobile ? 19 : 22, fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF8B5CF6).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '${_reviewTasks.length} Pending',
                      style: const TextStyle(
                        color: Color(0xFF7C3AED),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Refresh',
              onPressed: _loading ? null : _loadReviewTasks,
              icon: Icon(Icons.refresh_rounded, color: textSub),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('All'),
                  selected: _scopeFilter == 'ALL',
                  onSelected: (_) => setState(() => _scopeFilter = 'ALL'),
                ),
                ChoiceChip(
                  label: const Text('Project Tasks'),
                  selected: _scopeFilter == 'PROJECT',
                  onSelected: (_) => setState(() => _scopeFilter = 'PROJECT'),
                ),
                ChoiceChip(
                  label: const Text('General Tasks'),
                  selected: _scopeFilter == 'GENERAL',
                  onSelected: (_) => setState(() => _scopeFilter = 'GENERAL'),
                ),
              ],
            ),
            SizedBox(
              width: 300,
              height: 38,
              child: TextField(
                controller: _searchCtrl,
                style: TextStyle(color: textTitle, fontSize: 13),
                onChanged: (v) => setState(() => _search = v),
                decoration: InputDecoration(
                  hintText: 'Search task, project or assignee...',
                  hintStyle: TextStyle(color: textSub, fontSize: 12.5),
                  prefixIcon: Icon(Icons.search_rounded, size: 17, color: textSub),
                  prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  filled: true,
                  fillColor: cardBg,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: border),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(40),
              child: CircularProgressIndicator(color: Color(0xFF059669)),
            ),
          )
        else if (_error != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: border),
            ),
            child: Column(
              children: [
                Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                const SizedBox(height: 10),
                ElevatedButton(onPressed: _loadReviewTasks, child: const Text('Retry')),
              ],
            ),
          )
        else if (list.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 20),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Column(
              children: [
                Icon(Icons.fact_check_outlined, size: 42, color: textSub.withValues(alpha: 0.6)),
                const SizedBox(height: 10),
                Text(
                  'No tasks waiting for review',
                  style: TextStyle(color: textTitle, fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  'All submitted tasks have been reviewed.',
                  style: TextStyle(color: textSub, fontSize: 12.5),
                ),
              ],
            ),
          )
        else
          ...list.map((t) {
            final taskId = int.tryParse('${t['task_id'] ?? ''}') ?? 0;
            final busy = _busyTaskId == taskId;
            final pri = (t['priority'] ?? 'MEDIUM').toString().toUpperCase();
            final priColor = _priorityColor(pri);
            final prjName = (t['project_name'] ?? '').toString().trim();
            final prjCode = (t['project_code'] ?? '').toString().trim();
            final due = (t['due_date'] ?? '').toString().trim();
            final worker = (t['assigned_worker'] ?? 'Unassigned').toString().trim();
            final desc = (t['description'] ?? '').toString().trim();
            final reviewers = ((t['reviewers'] as List?) ?? [])
                .map((r) => '${r['full_name'] ?? ''}'.trim())
                .where((n) => n.isNotEmpty)
                .join(', ');

            Future<void> openTaskDetails() async {
              final changed = await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => TaskDetailsScreen(
                    taskId: taskId,
                    onTaskUpdated: () {
                      _loadReviewTasks();
                      widget.onReviewChanged?.call();
                    },
                  ),
                ),
              );
              if (changed == true) {
                _loadReviewTasks();
                widget.onReviewChanged?.call();
              }
            }

            if (isMobile) {
              return InkWell(
                onTap: openTaskDetails,
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0284C7).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '#$taskId',
                              style: const TextStyle(color: Color(0xFF0284C7), fontSize: 10.5, fontWeight: FontWeight.bold),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: priColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              pri,
                              style: TextStyle(color: priColor, fontSize: 10.5, fontWeight: FontWeight.bold),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: prjName.isNotEmpty
                                      ? const Color(0xFF059669).withValues(alpha: 0.1)
                                      : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  prjName.isNotEmpty
                                      ? (prjCode.isNotEmpty ? '$prjCode • $prjName' : prjName)
                                      : 'General Task',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: prjName.isNotEmpty ? const Color(0xFF059669) : const Color(0xFF475569),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (due.isNotEmpty && due != 'null') ...[
                            const SizedBox(width: 6),
                            Text(
                              due.length >= 10 ? due.substring(0, 10) : due,
                              style: TextStyle(color: textSub, fontSize: 11),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${t['title'] ?? 'Untitled Task'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: textTitle, fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                      if (desc.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          desc,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textSub, fontSize: 11.5),
                        ),
                      ],
                      const SizedBox(height: 6),
                      Text(
                        reviewers.isNotEmpty
                            ? 'By: $worker  •  Rev: $reviewers'
                            : 'By: $worker',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: textSub, fontSize: 11.5, fontWeight: FontWeight.w500),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          SizedBox(
                            height: 34,
                            width: 38,
                            child: OutlinedButton(
                              onPressed: openTaskDetails,
                              style: OutlinedButton.styleFrom(
                                padding: EdgeInsets.zero,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                              ),
                              child: const Icon(Icons.visibility_outlined, size: 16),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SizedBox(
                              height: 34,
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFFD97706),
                                  side: const BorderSide(color: Color(0xFFF59E0B)),
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                                ),
                                onPressed: busy ? null : () => _handleReviewAction(t, approve: false),
                                icon: const Icon(Icons.reply_rounded, size: 15),
                                label: const Text('Send Back', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SizedBox(
                              height: 34,
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF059669),
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                                ),
                                onPressed: busy ? null : () => _handleReviewAction(t, approve: true),
                                icon: busy
                                    ? const SizedBox(
                                        width: 13,
                                        height: 13,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                      )
                                    : const Icon(Icons.check_circle_outline_rounded, size: 15),
                                label: const Text('Approve', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }

            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0284C7).withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '#$taskId',
                                    style: const TextStyle(color: Color(0xFF0284C7), fontSize: 11, fontWeight: FontWeight.bold),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: priColor.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    pri,
                                    style: TextStyle(color: priColor, fontSize: 11, fontWeight: FontWeight.bold),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: prjName.isNotEmpty
                                        ? const Color(0xFF059669).withValues(alpha: 0.1)
                                        : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    prjName.isNotEmpty
                                        ? (prjCode.isNotEmpty ? '$prjCode • $prjName' : prjName)
                                        : 'General Task',
                                    style: TextStyle(
                                      color: prjName.isNotEmpty ? const Color(0xFF059669) : const Color(0xFF475569),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (due.isNotEmpty && due != 'null')
                                  Text(
                                    'Due: ${due.length >= 10 ? due.substring(0, 10) : due}',
                                    style: TextStyle(color: textSub, fontSize: 11.5),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${t['title'] ?? 'Untitled Task'}',
                              style: TextStyle(color: textTitle, fontSize: 15, fontWeight: FontWeight.w700),
                            ),
                            if (desc.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                desc,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: textSub, fontSize: 12.5),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 16,
                              runSpacing: 4,
                              children: [
                                Text(
                                  'Assignee: $worker',
                                  style: TextStyle(color: textSub, fontSize: 12, fontWeight: FontWeight.w500),
                                ),
                                if (reviewers.isNotEmpty)
                                  Text(
                                    'Reviewer(s): $reviewers',
                                    style: const TextStyle(color: Color(0xFF7C3AED), fontSize: 12, fontWeight: FontWeight.w600),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Divider(height: 1, color: border),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.end,
                    children: [
                      OutlinedButton.icon(
                        onPressed: openTaskDetails,
                        icon: const Icon(Icons.visibility_outlined, size: 16),
                        label: const Text('Open Details', style: TextStyle(fontSize: 12.5)),
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFD97706),
                          side: const BorderSide(color: Color(0xFFF59E0B)),
                        ),
                        onPressed: busy ? null : () => _handleReviewAction(t, approve: false),
                        icon: const Icon(Icons.reply_rounded, size: 16),
                        label: const Text('Send Back', style: TextStyle(fontSize: 12.5)),
                      ),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          elevation: 0,
                        ),
                        onPressed: busy ? null : () => _handleReviewAction(t, approve: true),
                        icon: busy
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.check_circle_outline_rounded, size: 16),
                        label: const Text('Approve', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
      ],
    );

    if (canPopMobile) {
      return Scaffold(
        backgroundColor: isDark ? const Color(0xFF09090B) : Colors.white,
        body: SafeArea(
          bottom: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 88),
            child: content,
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF09090B) : Colors.white,
      body: SafeArea(
        top: isMobile,
        bottom: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            isMobile ? 16 : 28,
            isMobile ? 12 : 24,
            isMobile ? 16 : 28,
            isMobile ? 88 : 32,
          ),
          child: content,
        ),
      ),
    );
  }
}
