const test = require('node:test');
const assert = require('node:assert/strict');
const {
  normalizeManagerId,
  canApproveEmployeeRequest,
  canApproveManagerGatedRequest,
  countOverlappingTeamLeaves,
} = require('../src/utils/manager_routing');

test('normalizeManagerId handles None, empty, and valid numeric IDs', () => {
  assert.equal(normalizeManagerId(null), null);
  assert.equal(normalizeManagerId(undefined), null);
  assert.equal(normalizeManagerId(''), null);
  assert.equal(normalizeManagerId('None'), null);
  assert.equal(normalizeManagerId(0), null);
  assert.equal(normalizeManagerId('14'), 14);
  assert.equal(normalizeManagerId(7), 7);
});

test('two-way leave approval allows either global approver or assigned manager', () => {
  assert.equal(
    canApproveEmployeeRequest({
      actorEmployeeId: 99,
      hasGlobalPermission: true,
      assignedManagerId: 5,
    }),
    true
  );
  assert.equal(
    canApproveEmployeeRequest({
      actorEmployeeId: 5,
      hasGlobalPermission: false,
      assignedManagerId: 5,
    }),
    true
  );
  assert.equal(
    canApproveEmployeeRequest({
      actorEmployeeId: 6,
      hasGlobalPermission: false,
      assignedManagerId: 5,
    }),
    false
  );
});

test('manager-gated access approval requires assigned manager or admin', () => {
  assert.equal(
    canApproveManagerGatedRequest({
      actorEmployeeId: 5,
      isAdmin: false,
      assignedManagerId: 5,
    }),
    true
  );
  assert.equal(
    canApproveManagerGatedRequest({
      actorEmployeeId: 1,
      isAdmin: true,
      assignedManagerId: 5,
    }),
    true
  );
  assert.equal(
    canApproveManagerGatedRequest({
      actorEmployeeId: 8,
      isAdmin: false,
      assignedManagerId: 5,
    }),
    false
  );
});

test('countOverlappingTeamLeaves counts distinct other team members on approved leave', () => {
  const count = countOverlappingTeamLeaves(
    { employee_id: 10, start_date: '2026-12-04', end_date: '2026-12-06' },
    [
      { employee_id: 10, start_date: '2026-12-04', end_date: '2026-12-04' }, // self ignored
      { employee_id: 11, start_date: '2026-12-05', end_date: '2026-12-07' }, // overlaps
      { employee_id: 11, start_date: '2026-12-06', end_date: '2026-12-06' }, // same emp deduplicated
      { employee_id: 12, start_date: '2026-12-01', end_date: '2026-12-04' }, // touches boundary
      { employee_id: 13, start_date: '2026-12-10', end_date: '2026-12-12' }, // no overlap
    ]
  );
  assert.equal(count, 2);
});
