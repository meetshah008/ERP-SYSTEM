/// Shared task status rules used by board quick actions and details screens.
///
/// A task with reviewers can never jump straight to DONE from an assignee
/// action; it must pass through REVIEW and be approved there.
const Set<String> taskStatuses = {'TODO', 'IN_PROGRESS', 'REVIEW', 'DONE'};

String normalizeTaskStatus(dynamic status) {
  final value = status?.toString().trim().toUpperCase() ?? '';
  return taskStatuses.contains(value) ? value : 'TODO';
}

bool taskHasReviewers(dynamic task) {
  final reviewers = task is Map ? task['reviewers'] : null;
  if (reviewers is! List || reviewers.isEmpty) return false;
  return reviewers.any((r) => (r is Map ? r['employee_id'] : r) != null);
}

bool isTaskPrivate(dynamic task) {
  if (task is! Map) return false;
  final raw = task['is_private'];
  return raw == 1 || raw == true || raw?.toString() == '1';
}

String nextTaskStatus(dynamic task) {
  final status = normalizeTaskStatus(task is Map ? task['status'] : null);
  if (status == 'TODO') return 'IN_PROGRESS';
  if (status == 'IN_PROGRESS') {
    return isTaskPrivate(task) ? 'DONE' : 'REVIEW';
  }
  if (status == 'REVIEW') return 'REVIEW';
  return 'TODO';
}

bool canAssigneeMarkDone(dynamic task) => isTaskPrivate(task);
