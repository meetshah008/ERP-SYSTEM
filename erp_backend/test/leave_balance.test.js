const test = require('node:test');
const assert = require('node:assert/strict');
const {
  MODULE_PERMISSION_MAP,
  classifyLeaveType,
  restoreColumnForLeaveType,
  buildLeaveBalanceSummary,
} = require('../src/utils/leave_balance');

test('default employee with no approved leaves uses 12/8/15 totals', () => {
  const summary = buildLeaveBalanceSummary(
    { leave_balance_casual: 12, leave_balance_sick: 8, leave_balance_paid: 15, unpaid_leave_limit: 10 },
    []
  );
  assert.deepEqual(summary, {
    casual_left: 12,
    casual_total: 12,
    casual_taken: 0,
    sick_left: 8,
    sick_total: 8,
    sick_taken: 0,
    paid_left: 15,
    paid_total: 15,
    paid_taken: 0,
    unpaid_taken: 0,
    unpaid_limit: 10,
    approved_leave_days_this_year: 0,
  });
});

test('approved casual leaves deduct left and keep total at 12 instead of 14', () => {
  const summary = buildLeaveBalanceSummary(
    { leave_balance_casual: 10, leave_balance_sick: 8, leave_balance_paid: 15, unpaid_leave_limit: 10 },
    [
      { leave_type: 'Casual Leave', total_days: 1, paid_days: 1, unpaid_days: 0 },
      { leave_type: 'Casual Leave', total_days: 1, paid_days: 1, unpaid_days: 0 },
    ]
  );
  assert.equal(summary.casual_left, 10);
  assert.equal(summary.casual_taken, 2);
  assert.equal(summary.casual_total, 12);
  assert.equal(summary.sick_left, 8);
  assert.equal(summary.sick_total, 8);
  assert.equal(summary.approved_leave_days_this_year, 2);
});

test('split paid+unpaid leave and explicit unpaid leave count toward unpaid_taken days', () => {
  const summary = buildLeaveBalanceSummary(
    { leave_balance_casual: 0, leave_balance_sick: 0, leave_balance_paid: 0, unpaid_leave_limit: 10 },
    [
      { leave_type: 'Sick Leave', total_days: 3, paid_days: 1, unpaid_days: 2 },
      { leave_type: 'Unpaid Leave', total_days: 2, paid_days: 0, unpaid_days: 2 },
    ]
  );
  assert.equal(summary.sick_taken, 1);
  assert.equal(summary.unpaid_taken, 4);
  assert.equal(summary.approved_leave_days_this_year, 5);
});

test('restoreColumnForLeaveType maps each leave type to its own balance column', () => {
  assert.equal(restoreColumnForLeaveType('Sick Leave'), 'leave_balance_sick');
  assert.equal(restoreColumnForLeaveType('Paid Leave'), 'leave_balance_paid');
  assert.equal(restoreColumnForLeaveType('Earned Leave'), 'leave_balance_paid');
  assert.equal(restoreColumnForLeaveType('Casual Leave'), 'leave_balance_casual');
  assert.equal(classifyLeaveType('Unpaid Leave (LWP)'), 'unpaid');
});

test('MODULE_PERMISSION_MAP covers all 5 MyPortal modules', () => {
  for (const key of [
    'hr_employees',
    'projects_tasks',
    'inventory_stock',
    'manufacturing_bom',
    'accounts_finance',
  ]) {
    assert.ok(Array.isArray(MODULE_PERMISSION_MAP[key]) && MODULE_PERMISSION_MAP[key].length > 0);
  }
});
