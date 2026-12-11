const test = require('node:test');
const assert = require('node:assert/strict');
const {
  normalizeEmployeeIds,
  normalizeStatus,
  hasReviewers,
  canAssigneeSetStatus,
  canApproveTask,
  initialTaskStatus,
  nextAssigneeStatus,
} = require('../src/utils/task_workflow');

test('normalizeEmployeeIds deduplicates ids from mixed input', () => {
  assert.deepEqual(normalizeEmployeeIds([3, '4', { employee_id: 3 }, null, 0]), [3, 4]);
  assert.deepEqual(normalizeEmployeeIds(null), []);
});

test('normalizeStatus accepts only known task statuses', () => {
  assert.equal(normalizeStatus(' review '), 'REVIEW');
  assert.equal(normalizeStatus('nonsense', 'TODO'), 'TODO');
});

test('DONE is blocked for assignees on non-private tasks even without explicit reviewers', () => {
  assert.equal(canAssigneeSetStatus('DONE', [7]), false);
  assert.equal(canAssigneeSetStatus('DONE', []), false);
  assert.equal(canAssigneeSetStatus('DONE', [], { isPrivate: true }), true);
  assert.equal(canAssigneeSetStatus('REVIEW', [7]), true);
  assert.equal(canAssigneeSetStatus('IMPOSSIBLE', []), false);
});

test('only a chosen reviewer, task assigner (assignedBy), or admin can approve from REVIEW', () => {
  assert.equal(canApproveTask({ employeeId: 7, reviewerIds: [7, 8], currentStatus: 'REVIEW' }), true);
  assert.equal(canApproveTask({ employeeId: 5, reviewerIds: [7, 8], assignedBy: 5, currentStatus: 'REVIEW' }), true);
  assert.equal(canApproveTask({ employeeId: 5, reviewerIds: [], assignedBy: 5, currentStatus: 'REVIEW' }), true);
  assert.equal(canApproveTask({ employeeId: 9, reviewerIds: [7, 8], assignedBy: 5, currentStatus: 'REVIEW' }), false);
  assert.equal(canApproveTask({ isSuperAdmin: true, reviewerIds: [7], currentStatus: 'REVIEW' }), true);
  assert.equal(canApproveTask({ employeeId: 7, reviewerIds: [7], currentStatus: 'IN_PROGRESS' }), false);
  assert.equal(canApproveTask({ employeeId: 7, reviewerIds: [], currentStatus: 'REVIEW' }), false);
});

test('new tasks with reviewers start in TODO (or requested status, blocking direct DONE)', () => {
  assert.equal(initialTaskStatus('TODO', [7]), 'TODO');
  assert.equal(initialTaskStatus('IN_PROGRESS', [7]), 'IN_PROGRESS');
  assert.equal(initialTaskStatus('DONE', [7]), 'TODO');
  assert.equal(initialTaskStatus('IN_PROGRESS', []), 'IN_PROGRESS');
});

test('assignee next status stops at REVIEW for non-private tasks', () => {
  assert.equal(nextAssigneeStatus('TODO', [7]), 'IN_PROGRESS');
  assert.equal(nextAssigneeStatus('IN_PROGRESS', [7]), 'REVIEW');
  assert.equal(nextAssigneeStatus('REVIEW', [7]), 'REVIEW');
  assert.equal(nextAssigneeStatus('IN_PROGRESS', []), 'REVIEW');
  assert.equal(nextAssigneeStatus('IN_PROGRESS', [], { isPrivate: true }), 'DONE');
  assert.equal(hasReviewers([7]), true);
});
