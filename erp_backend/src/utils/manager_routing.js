function normalizeManagerId(raw) {
  if (raw === null || raw === undefined || raw === '' || raw === 'none' || raw === 'None') {
    return null;
  }
  const n = parseInt(raw, 10);
  return Number.isFinite(n) && n > 0 ? n : null;
}

/**
 * Two-way approval check for Leaves (and future manager-enabled workflows):
 * Either a user with global permission (HR / Super Admin) OR the employee's
 * assigned reporting manager can approve/reject.
 */
function canApproveEmployeeRequest({
  actorEmployeeId,
  hasGlobalPermission = false,
  assignedManagerId,
}) {
  if (hasGlobalPermission) return true;
  if (!actorEmployeeId || !assignedManagerId) return false;
  return Number(actorEmployeeId) === Number(assignedManagerId);
}

/**
 * Manager-first gate for Module Access and future approval-gated requests:
 * When an employee has an assigned manager, that manager (or Super Admin)
 * can approve/reject; when no manager is assigned, Super Admin handles it.
 */
function canApproveManagerGatedRequest({
  actorEmployeeId,
  isAdmin = false,
  assignedManagerId,
}) {
  if (isAdmin) return true;
  if (!actorEmployeeId || !assignedManagerId) return false;
  return Number(actorEmployeeId) === Number(assignedManagerId);
}

function toDateOnly(val) {
  if (!val) return null;
  const s = val instanceof Date ? val.toISOString().slice(0, 10) : String(val).slice(0, 10);
  return /^\d{4}-\d{2}-\d{2}$/.test(s) ? s : null;
}

/**
 * Counts how many distinct other employees under the same manager have
 * APPROVED leaves overlapping [start_date, end_date].
 */
function countOverlappingTeamLeaves(targetLeave, approvedTeamLeaves = []) {
  const startA = toDateOnly(targetLeave?.start_date);
  const endA = toDateOnly(targetLeave?.end_date) || startA;
  if (!startA) return 0;

  const targetEmpId = Number(targetLeave?.employee_id || 0);
  const overlappingEmpIds = new Set();

  for (const row of approvedTeamLeaves || []) {
    const empId = Number(row.employee_id || 0);
    if (!empId || empId === targetEmpId) continue;
    const startB = toDateOnly(row.start_date);
    const endB = toDateOnly(row.end_date) || startB;
    if (!startB) continue;
    if (startA <= endB && startB <= endA) {
      overlappingEmpIds.add(empId);
    }
  }
  return overlappingEmpIds.size;
}

module.exports = {
  normalizeManagerId,
  canApproveEmployeeRequest,
  canApproveManagerGatedRequest,
  countOverlappingTeamLeaves,
};
