import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/network/api_client.dart';

/// Projects + Tasks unified view matching the sage/white ERP theme:
/// - Projects filter chips + responsive Project cards (with inline status & members)
/// - Tasks status chips + grouped task rows directly below
/// - Right-side drawer (desktop) / bottom sheet (mobile) for Task Details & Team Members
class ProjectsTasksBoard extends StatefulWidget {
  const ProjectsTasksBoard({
    super.key,
    required this.projects,
    required this.tasks,
    required this.employees,
    required this.isDark,
    required this.canCreateProject,
    required this.canEditProject,
    required this.canDeleteProject,
    required this.canCreateTask,
    required this.canEditTask,
    required this.canDeleteTask,
    required this.onCreateProject,
    required this.onDeleteProject,
    required this.onCreateTask,
    required this.onDeleteTask,
    required this.onToggleTaskStatus,
    required this.onRefreshAll,
    required this.onOpenTaskDrawer,
    required this.onOpenMembersDrawer,
  });

  final List<dynamic> projects;
  final List<dynamic> tasks;
  final List<dynamic> employees;
  final bool isDark;
  final bool canCreateProject;
  final bool canEditProject;
  final bool canDeleteProject;
  final bool canCreateTask;
  final bool canEditTask;
  final bool canDeleteTask;
  final VoidCallback onCreateProject;
  final ValueChanged<Map<String, dynamic>> onDeleteProject;
  final ValueChanged<int?> onCreateTask;
  final ValueChanged<Map<String, dynamic>> onDeleteTask;
  final Future<void> Function(Map<String, dynamic> task, String nextStatus)
      onToggleTaskStatus;
  final Future<void> Function() onRefreshAll;
  final ValueChanged<Map<String, dynamic>> onOpenTaskDrawer;
  final ValueChanged<Map<String, dynamic>> onOpenMembersDrawer;

  @override
  State<ProjectsTasksBoard> createState() => _ProjectsTasksBoardState();
}

class _ProjectsTasksBoardState extends State<ProjectsTasksBoard> {
  static const _projectStatuses = [
    'All',
    'Active',
    'Planning',
    'On hold',
    'Completed',
  ];

  static const _taskStatuses = [
    ('ALL', 'All'),
    ('TODO', 'To do'),
    ('IN_PROGRESS', 'In progress'),
    ('REVIEW', 'Review'),
    ('DONE', 'Done'),
  ];

  String _projectStatusFilter = 'All';
  int? _selectedProjectId;
  String _taskStatusFilter = 'ALL';

  @override
  void didUpdateWidget(covariant ProjectsTasksBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedProjectId != null &&
        !widget.projects.any((p) => p['project_id'] == _selectedProjectId)) {
      _selectedProjectId = null;
    }
  }

  String _normProjectStatus(dynamic raw) {
    final s = (raw ?? 'ACTIVE').toString().trim().toUpperCase();
    switch (s) {
      case 'PLANNING':
        return 'Planning';
      case 'ON_HOLD':
      case 'ON HOLD':
        return 'On hold';
      case 'COMPLETED':
        return 'Completed';
      default:
        return 'Active';
    }
  }

  String _toBackendProjectStatus(String label) {
    switch (label) {
      case 'Planning':
        return 'Planning';
      case 'On hold':
        return 'On Hold';
      case 'Completed':
        return 'Completed';
      default:
        return 'Active';
    }
  }

  String _normTaskStatus(dynamic raw) {
    final s = (raw ?? 'TODO').toString().trim().toUpperCase();
    if (s == 'IN PROGRESS' || s == 'IN_PROGRESS') return 'IN_PROGRESS';
    if (s == 'IN_REVIEW' || s == 'REVIEW') return 'REVIEW';
    if (s == 'COMPLETED' || s == 'DONE') return 'DONE';
    return 'TODO';
  }

  String _taskStatusLabel(String s) {
    switch (s) {
      case 'IN_PROGRESS':
        return 'In progress';
      case 'REVIEW':
        return 'Review';
      case 'DONE':
        return 'Done';
      default:
        return 'To do';
    }
  }

  String _nextTaskStatus(String s) {
    switch (s) {
      case 'TODO':
        return 'IN_PROGRESS';
      case 'IN_PROGRESS':
        return 'REVIEW';
      case 'REVIEW':
        return 'DONE';
      default:
        return 'TODO';
    }
  }

  Future<void> _updateProjectStatus(
    Map<String, dynamic> prj,
    String newLabel,
  ) async {
    final pid = prj['project_id'];
    if (pid == null) return;
    final backendStatus = _toBackendProjectStatus(newLabel);
    try {
      final res = await ApiClient.put(
        Uri.parse('${ApiClient.apiHost}/api/projects/$pid'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'project_code': prj['project_code'],
          'project_name': prj['project_name'],
          'client_name': prj['client_name'],
          'description': prj['description'],
          'department_id': prj['department_id'],
          'head_user_id': prj['head_user_id'],
          'project_leader_id': prj['project_leader_id'],
          'priority': prj['priority'] ?? 'MEDIUM',
          'status': backendStatus,
          'start_date': prj['start_date'],
          'target_end_date': prj['target_end_date'],
        }),
      );
      if (res.statusCode == 200) {
        await widget.onRefreshAll();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('${prj['project_name'] ?? 'Project'} is now $newLabel'),
            ),
          );
        }
      } else {
        if (mounted) {
          String msg = 'Failed to update project status (${res.statusCode})';
          try {
            final body = jsonDecode(res.body);
            if (body['message'] != null) msg = body['message'].toString();
          } catch (_) {}
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(msg), backgroundColor: Colors.redAccent),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error updating status: $e'), backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final cardBg = isDark ? const Color(0xFF111C2E) : Colors.white;
    final border = isDark ? Colors.white.withValues(alpha: 0.14) : const Color(0xFFCBD5E1);
    final textTitle = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSub = isDark ? const Color(0xFF94A3B8) : const Color(0xFF56655B);
    final screenW = MediaQuery.sizeOf(context).width;
    final isMobile = screenW < 620;

    final filteredProjects = widget.projects.where((p) {
      if (_projectStatusFilter == 'All') return true;
      return _normProjectStatus(p['status']) == _projectStatusFilter;
    }).toList();

    final visibleProjects = _selectedProjectId == null
        ? const <dynamic>[]
        : widget.projects
        .where((p) => p['project_id'] == _selectedProjectId)
        .toList();

    // Group tasks by project_id
    final List<({Map<String, dynamic> project, List<Map<String, dynamic>> tasks})>
        groupedTasks = [];
    for (final rawPrj in visibleProjects) {
      final prj = Map<String, dynamic>.from(rawPrj as Map);
      final pid = prj['project_id'];
      final list = widget.tasks
          .where((t) =>
              t['project_id'] == pid &&
              (_taskStatusFilter == 'ALL' ||
                  _normTaskStatus(t['status']) == _taskStatusFilter))
          .map((t) => Map<String, dynamic>.from(t as Map))
          .toList();
      if (list.isNotEmpty) {
        groupedTasks.add((project: prj, tasks: list));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Projects',
          style: TextStyle(
            color: textSub,
            fontSize: 13,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),

        // Project Status Filter Chips
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: _projectStatuses.map((status) {
              final count = status == 'All'
                  ? widget.projects.length
                  : widget.projects
                      .where((p) => _normProjectStatus(p['status']) == status)
                      .length;
              final active = _projectStatusFilter == status;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () {
                    setState(() {
                      _projectStatusFilter = status;
                      if (_selectedProjectId != null && status != 'All') {
                        final sel = widget.projects.firstWhere(
                          (p) => p['project_id'] == _selectedProjectId,
                          orElse: () => null,
                        );
                        if (sel == null ||
                            _normProjectStatus(sel['status']) != status) {
                          _selectedProjectId = null;
                        }
                      }
                    });
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: active
                          ? (isDark ? const Color(0xFF059669) : const Color(0xFF101714))
                          : cardBg,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: active
                            ? (isDark ? const Color(0xFF059669) : const Color(0xFF101714))
                            : border,
                      ),
                    ),
                    child: Text(
                      '${status == 'All' ? 'All projects' : status} $count',
                      style: TextStyle(
                        color: active ? Colors.white : textSub,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 12),

        // Project Cards (Horizontal on mobile, responsive Grid on desktop)
        if (isMobile)
          SizedBox(
            height: 176,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount:
                  filteredProjects.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final prj =
                    Map<String, dynamic>.from(filteredProjects[index] as Map);
                return SizedBox(
                  width: 256,
                  child: _buildProjectCard(
                    prj,
                    cardBg,
                    border,
                    textTitle,
                    textSub,
                    isDark,
                  ),
                );
              },
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            clipBehavior: Clip.none,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 280,
              mainAxisExtent: 174,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount:
                     filteredProjects.length,
            itemBuilder: (context, index) {
              final prj =
                  Map<String, dynamic>.from(filteredProjects[index] as Map);
              return _buildProjectCard(
                prj,
                cardBg,
                border,
                textTitle,
                textSub,
                isDark,
              );
            },
          ),

        const SizedBox(height: 18),

        // Tasks Header + Status Chips
        Row(
          children: [
            Text(
              'Tasks',
              style: TextStyle(
                color: textSub,
                fontSize: 13,
                fontWeight: FontWeight.w800,
              ),
            ),
            const Spacer(),
            if (widget.canCreateTask)
              TextButton.icon(
                onPressed: () => widget.onCreateTask(_selectedProjectId),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Add task'),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF059669),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  visualDensity: VisualDensity.compact,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: _taskStatuses.map((entry) {
              final active = _taskStatusFilter == entry.$1;
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => setState(() => _taskStatusFilter = entry.$1),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: active
                          ? (isDark
                              ? const Color(0xFF059669).withValues(alpha: 0.22)
                              : const Color(0xFFDFF3EA))
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      entry.$2,
                      style: TextStyle(
                        color: active
                            ? (isDark
                                ? const Color(0xFF34D399)
                                : const Color(0xFF15803D))
                            : textSub,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 12),

        // Grouped Task Rows
        if (groupedTasks.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 38, horizontal: 16),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: border),
            ),
            child: Column(
              children: [
                Text(
                  'No tasks here',
                  style: TextStyle(
                    color: textTitle,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Tap "+ Add task" above to create a task.',
                  style: TextStyle(color: textSub, fontSize: 12.5),
                ),
              ],
            ),
          )
        else
          for (final grp in groupedTasks) ...[
            if (_selectedProjectId == null) ...[
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 8),
                child: Row(
                  children: [
                    _tagPill(
                      '${grp.project['project_code'] ?? 'PRJ'}',
                      isDark,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${grp.project['project_name'] ?? 'Project'}',
                        style: TextStyle(
                          color: textTitle,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      '${grp.tasks.where((t) => _normTaskStatus(t['status']) == 'DONE').length}/${grp.tasks.length} done',
                      style: TextStyle(
                        color: textSub,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            for (final task in grp.tasks)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _buildTaskRow(
                  task,
                  cardBg,
                  border,
                  textTitle,
                  textSub,
                  isDark,
                  screenW,
                ),
              ),
          ],
      ],
    );
  }


  Widget _buildProjectCard(
    Map<String, dynamic> prj,
    Color cardBg,
    Color border,
    Color textTitle,
    Color textSub,
    bool isDark,
  ) {
    final pid = prj['project_id'] as int?;
    final isSelected = pid != null && _selectedProjectId == pid;
    final code = (prj['project_code'] ?? 'PRJ').toString();
    final name = (prj['project_name'] ?? 'Untitled').toString();
    final lead = (prj['leader_name'] ?? prj['head_name'] ?? 'Lead').toString();
    final client = (prj['client_name'] ?? 'Internal').toString();
    final statusLabel = _normProjectStatus(prj['status']);

    final prjTasks =
        widget.tasks.where((t) => t['project_id'] == pid).toList();
    final totalTasks =
        prjTasks.isNotEmpty ? prjTasks.length : (prj['total_tasks'] ?? 0) as int;
    final doneTasks = prjTasks.isNotEmpty
        ? prjTasks.where((t) => _normTaskStatus(t['status']) == 'DONE').length
        : (prj['completed_tasks'] ?? 0) as int;
    final progress = totalTasks > 0 ? doneTasks / totalTasks : 0.0;
    final memberCount = prj['total_members'] ??
        prj['team_count'] ??
        (prj['members'] is List ? (prj['members'] as List).length : 0);

    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () {
        setState(() {
          _selectedProjectId = isSelected ? null : pid;
        });
      },
      child: Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSelected ? const Color(0xFF059669) : border,
            width: isSelected ? 2.0 : 1.0,
          ),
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
            Row(
              children: [
                _tagPill(code, isDark),
                const Spacer(),
                _projectStatusDropdown(prj, statusLabel),
                if (widget.canDeleteProject) ...[
                  const SizedBox(width: 6),
                  Tooltip(
                    message: 'Delete project',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => widget.onDeleteProject(prj),
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: Icon(
                          Icons.delete_outline_rounded,
                          size: 17,
                          color: Colors.redAccent.withValues(alpha: 0.85),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: textTitle,
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Lead $lead · $client',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: textSub, fontSize: 12),
            ),
            const Spacer(),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: progress.clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor:
                    isDark ? Colors.white12 : const Color(0xFFE5EBE6),
                valueColor: const AlwaysStoppedAnimation(Color(0xFF059669)),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '$doneTasks/$totalTasks tasks done',
                  style: TextStyle(
                    color: textSub,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                InkWell(
                  onTap: () => widget.onOpenMembersDrawer(prj),
                  child: Text(
                    '$memberCount members',
                    style: const TextStyle(
                      color: Color(0xFF059669),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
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

  Widget _projectStatusDropdown(Map<String, dynamic> prj, String current) {
    Color bg;
    Color fg;
    switch (current) {
      case 'Planning':
        bg = const Color(0xFFE8EFFD);
        fg = const Color(0xFF2F5BD8);
        break;
      case 'On hold':
        bg = const Color(0xFFFDF0D6);
        fg = const Color(0xFFB87100);
        break;
      case 'Completed':
        bg = const Color(0xFFE6EBE7);
        fg = const Color(0xFF3D4A42);
        break;
      default:
        bg = const Color(0xFFDFF3EA);
        fg = const Color(0xFF15803D);
    }

    if (!widget.canEditProject) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          current,
          style: TextStyle(color: fg, fontSize: 11.5, fontWeight: FontWeight.w700),
        ),
      );
    }

    return PopupMenuButton<String>(
      tooltip: 'Change project status',
      onSelected: (val) => _updateProjectStatus(prj, val),
      itemBuilder: (_) => _projectStatuses
          .skip(1)
          .map((s) => PopupMenuItem(value: s, child: Text(s)))
          .toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          current,
          style: TextStyle(color: fg, fontSize: 11.5, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _buildTaskRow(
    Map<String, dynamic> task,
    Color cardBg,
    Color border,
    Color textTitle,
    Color textSub,
    bool isDark,
    double screenW,
  ) {
    final status = _normTaskStatus(task['status']);
    final isDone = status == 'DONE';
    final title = (task['title'] ?? 'Untitled task').toString();
    final desc = (task['description'] ?? '').toString().trim();
    final assignee = (task['assigned_worker'] ??
            task['assignee_name'] ??
            task['full_name'] ??
            'Staff')
        .toString()
        .trim();
    final initial = assignee.isNotEmpty ? assignee[0].toUpperCase() : 'S';
    final priority = (task['priority'] ?? 'Medium').toString();
    final priorityCap = priority.isEmpty
        ? 'Medium'
        : '${priority[0].toUpperCase()}${priority.substring(1).toLowerCase()}';

    Color prBg = const Color(0xFFFDF0D6);
    Color prFg = const Color(0xFFB87100);
    if (priorityCap == 'High') {
      prBg = const Color(0xFFFDEBE8);
      prFg = const Color(0xFFE5483B);
    } else if (priorityCap == 'Low') {
      prBg = const Color(0xFFE8EFFD);
      prFg = const Color(0xFF2F5BD8);
    }

    Color stBg = isDark ? Colors.white10 : const Color(0xFFF3F6F3);
    Color stFg = textSub;
    if (status == 'IN_PROGRESS') {
      stBg = const Color(0xFFE8EFFD);
      stFg = const Color(0xFF2F5BD8);
    } else if (status == 'REVIEW') {
      stBg = const Color(0xFFEFEBFD);
      stFg = const Color(0xFF6D4FD6);
    } else if (status == 'DONE') {
      stBg = const Color(0xFFDFF3EA);
      stFg = const Color(0xFF15803D);
    }

    final showName = screenW >= 620;
    final showPriority = screenW >= 540;

    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => widget.onOpenTaskDrawer(task),
      child: Opacity(
        opacity: isDone ? 0.78 : 1.0,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: border, width: 1.0),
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
                onTap: () => widget.onToggleTaskStatus(
                  task,
                  isDone ? 'TODO' : 'DONE',
                ),
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: isDone ? const Color(0xFF059669) : Colors.white,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(
                      color: isDone
                          ? const Color(0xFF059669)
                          : const Color(0xFF0F172A),
                      width: 1.6,
                    ),
                  ),
                  child: isDone
                      ? const Icon(Icons.check_rounded,
                          size: 15, color: Colors.white)
                      : null,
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
                  initial,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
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
                    style: TextStyle(
                      color: textTitle,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              if (showPriority) ...[
                const SizedBox(width: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: prBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    priorityCap,
                    style: TextStyle(
                      color: prFg,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () => widget.onToggleTaskStatus(
                  task,
                  _nextTaskStatus(status),
                ),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                  decoration: BoxDecoration(
                    color: stBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    _taskStatusLabel(status),
                    style: TextStyle(
                      color: stFg,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              if (widget.canDeleteTask) ...[
                const SizedBox(width: 6),
                Tooltip(
                  message: 'Delete task',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => widget.onDeleteTask(task),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.delete_outline_rounded,
                        size: 17,
                        color: Colors.redAccent.withValues(alpha: 0.85),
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

  Widget _tagPill(String text, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF059669).withValues(alpha: 0.20)
            : const Color(0xFFDFF3EA),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: isDark ? const Color(0xFF34D399) : const Color(0xFF15803D),
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Right-side Team Members Drawer for a project card.
class ProjectMembersSideDrawer extends StatefulWidget {
  const ProjectMembersSideDrawer({
    super.key,
    required this.project,
    required this.employees,
    required this.canEditProject,
    required this.onClose,
    required this.onUpdated,
  });

  final Map<String, dynamic> project;
  final List<dynamic> employees;
  final bool canEditProject;
  final VoidCallback onClose;
  final Future<void> Function() onUpdated;

  @override
  State<ProjectMembersSideDrawer> createState() =>
      _ProjectMembersSideDrawerState();
}

class _ProjectMembersSideDrawerState extends State<ProjectMembersSideDrawer> {
  List<Map<String, dynamic>> _members = [];
  int? _selectedAddId;
  bool _dropdownOpen = false;
  final TextEditingController _memberSearchCtrl = TextEditingController();
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadMembers();
  }

  @override
  void dispose() {
    _memberSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadMembers() async {
    final pid = widget.project['project_id'];
    if (pid == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final res = await ApiClient.get(
        Uri.parse('${ApiClient.apiHost}/api/projects/$pid'),
      );
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        final list = body['data']?['team'] ?? body['data']?['members'] ?? [];
        if (mounted) {
          setState(() {
            _members = List<Map<String, dynamic>>.from(
              (list as List).map((e) => Map<String, dynamic>.from(e as Map)),
            );
            _loading = false;
          });
          return;
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  String? _dateOnly(dynamic raw) {
    if (raw == null) return null;
    final s = raw.toString().trim();
    if (s.isEmpty || s.toLowerCase() == 'null') return null;
    return s.split('T').first;
  }

  Future<void> _saveMembers(List<int> ids) async {
    final pid = widget.project['project_id'];
    if (pid == null) return;
    setState(() => _saving = true);
    try {
      final res = await ApiClient.put(
        Uri.parse('${ApiClient.apiHost}/api/projects/$pid'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'project_code': widget.project['project_code'],
          'project_name': widget.project['project_name'],
          'client_name': widget.project['client_name'],
          'description': widget.project['description'],
          'department_id': widget.project['department_id'],
          'head_user_id': widget.project['head_user_id'],
          'project_leader_id': widget.project['project_leader_id'],
          'priority': widget.project['priority'] ?? 'MEDIUM',
          'status': widget.project['status'] ?? 'ACTIVE',
          'start_date': _dateOnly(widget.project['start_date']),
          'target_end_date': _dateOnly(widget.project['target_end_date']),
          'member_ids': ids,
        }),
      );
      if (res.statusCode == 200) {
        await _loadMembers();
        await widget.onUpdated();
      } else if (mounted) {
        final body = jsonDecode(res.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${body['message'] ?? 'Failed to update members'}'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to update members: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = '${widget.project['project_code'] ?? 'PRJ'}';
    final name = '${widget.project['project_name'] ?? 'Project'}';
    final leadId = widget.project['project_leader_id'];
    final existingIds =
        _members.map((m) => m['employee_id']).whereType<int>().toSet();
    final available = widget.employees
        .where((e) => !existingIds.contains(e['employee_id']))
        .toList();

    return Material(
      color: Colors.white,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
            child: Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDFF3EA),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$code · $name',
                    style: const TextStyle(
                      color: Color(0xFF15803D),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Team members (${_members.length})',
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'People working on this project',
                    style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
                  ),
                  const SizedBox(height: 14),
                  if (_loading)
                    const Center(child: CircularProgressIndicator())
                  else
                    ..._members.map((m) {
                      final mName = '${m['full_name'] ?? 'Member'}';
                      final isLead = m['employee_id'] == leadId;
                      return Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: const BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 19,
                              backgroundColor: const Color(0xFFDFF3EA),
                              child: Text(
                                mName.isNotEmpty
                                    ? mName[0].toUpperCase()
                                    : 'M',
                                style: const TextStyle(
                                  color: Color(0xFF15803D),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(mName,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w700)),
                                  Text(
                                    isLead ? 'Project lead' : 'Team member',
                                    style: const TextStyle(
                                        color: Color(0xFF64748B), fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                            if (isLead)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFDFF3EA),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: const Text(
                                  'Lead',
                                  style: TextStyle(
                                    color: Color(0xFF15803D),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              )
                            else if (widget.canEditProject)
                              IconButton(
                                onPressed: () {
                                  final nextIds = existingIds
                                      .where((id) => id != m['employee_id'])
                                      .toList();
                                  _saveMembers(nextIds);
                                },
                                icon: const Icon(Icons.delete_outline_rounded,
                                    color: Colors.redAccent),
                              ),
                          ],
                        ),
                      );
                    }),
                  if (widget.canEditProject && available.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Builder(
                      builder: (context) {
                        const isDark = false;
                        const border = Color(0xFFCBD5E1);
                        const textTitle = Color(0xFF0F172A);
                        const textSub = Color(0xFF64748B);
                        final selectedEmp = available.cast<dynamic>().firstWhere(
                              (e) => e['employee_id'] == _selectedAddId,
                              orElse: () => null,
                            );
                        final query = _memberSearchCtrl.text.trim().toLowerCase();
                        final filteredAvailable = available.where((e) {
                          if (query.isEmpty) return true;
                          final name = '${e['full_name'] ?? ''}'.toLowerCase();
                          final code = '${e['emp_code'] ?? ''}'.toLowerCase();
                          final dept = '${e['department_name'] ?? ''}'.toLowerCase();
                          return name.contains(query) ||
                              code.contains(query) ||
                              dept.contains(query);
                        }).toList();

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: _saving
                                        ? null
                                        : () => setState(() => _dropdownOpen = !_dropdownOpen),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 11,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isDark
                                            ? Colors.white.withValues(alpha: 0.04)
                                            : Colors.white,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: _dropdownOpen
                                              ? const Color(0xFF059669)
                                              : border,
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              selectedEmp != null
                                                  ? '${selectedEmp['full_name'] ?? ''}'
                                                  : 'Select member to add',
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                color: selectedEmp != null
                                                    ? textTitle
                                                    : textSub,
                                                fontWeight: selectedEmp != null
                                                    ? FontWeight.w600
                                                    : FontWeight.normal,
                                              ),
                                            ),
                                          ),
                                          Icon(
                                            _dropdownOpen
                                                ? Icons.keyboard_arrow_up_rounded
                                                : Icons.keyboard_arrow_down_rounded,
                                            size: 20,
                                            color: textSub,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                ElevatedButton(
                                  onPressed: (_selectedAddId == null || _saving)
                                      ? null
                                      : () {
                                          final nextIds = [
                                            ...existingIds,
                                            _selectedAddId!,
                                          ];
                                          setState(() {
                                            _selectedAddId = null;
                                            _dropdownOpen = false;
                                            _memberSearchCtrl.clear();
                                          });
                                          _saveMembers(nextIds);
                                        },
                                  child: Text(_saving ? '...' : 'Add'),
                                ),
                              ],
                            ),
                            if (_dropdownOpen) ...[
                              const SizedBox(height: 8),
                              Container(
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? const Color(0xFF0F172A)
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: border),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.08),
                                      blurRadius: 12,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: TextField(
                                        controller: _memberSearchCtrl,
                                        autofocus: true,
                                        onChanged: (_) => setState(() {}),
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: textTitle,
                                        ),
                                        decoration: InputDecoration(
                                          isDense: true,
                                          hintText: 'Search member...',
                                          hintStyle: TextStyle(
                                            fontSize: 12.5,
                                            color: textSub,
                                          ),
                                          prefixIcon: Icon(
                                            Icons.search_rounded,
                                            size: 18,
                                            color: textSub,
                                          ),
                                          suffixIcon: _memberSearchCtrl.text.isNotEmpty
                                              ? IconButton(
                                                  icon: Icon(
                                                    Icons.close_rounded,
                                                    size: 16,
                                                    color: textSub,
                                                  ),
                                                  onPressed: () {
                                                    _memberSearchCtrl.clear();
                                                    setState(() {});
                                                  },
                                                )
                                              : null,
                                          contentPadding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 8,
                                          ),
                                          border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(8),
                                            borderSide: BorderSide(color: border),
                                          ),
                                        ),
                                      ),
                                    ),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(maxHeight: 220),
                                      child: filteredAvailable.isEmpty
                                          ? Padding(
                                              padding: const EdgeInsets.all(14),
                                              child: Text(
                                                'No matching member found',
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  color: textSub,
                                                ),
                                              ),
                                            )
                                          : ListView.builder(
                                              shrinkWrap: true,
                                              itemCount: filteredAvailable.length,
                                              itemBuilder: (_, idx) {
                                                final emp = filteredAvailable[idx];
                                                final empId = emp['employee_id'] as int?;
                                                final isSelected = empId == _selectedAddId;
                                                final empCode = '${emp['emp_code'] ?? ''}'.trim();
                                                return InkWell(
                                                  onTap: () {
                                                    setState(() {
                                                      _selectedAddId = empId;
                                                      _dropdownOpen = false;
                                                    });
                                                  },
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 10,
                                                    ),
                                                    color: isSelected
                                                        ? const Color(0xFF059669).withValues(alpha: 0.1)
                                                        : null,
                                                    child: Row(
                                                      children: [
                                                        Expanded(
                                                          child: Text(
                                                            '${emp['full_name'] ?? ''}',
                                                            overflow: TextOverflow.ellipsis,
                                                            style: TextStyle(
                                                              fontSize: 13.5,
                                                              fontWeight: isSelected
                                                                  ? FontWeight.w700
                                                                  : FontWeight.w500,
                                                              color: textTitle,
                                                            ),
                                                          ),
                                                        ),
                                                        if (empCode.isNotEmpty)
                                                          Text(
                                                            empCode,
                                                            style: TextStyle(
                                                              fontSize: 11.5,
                                                              color: textSub,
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
                            ],
                          ],
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
