const test = require('node:test');
const assert = require('node:assert/strict');
const {
  toIntSetting,
  formatCutoffTime,
  computeStatusFromRules,
} = require('../src/utils/attendance_rules');

test('toIntSetting preserves explicit 0 instead of falling back', () => {
  assert.equal(toIntSetting(0, 30), 0);
  assert.equal(toIntSetting('0', 480), 0);
  assert.equal(toIntSetting(null, 30), 30);
});

test('formatCutoffTime computes on-time cutoff from shift_start and grace_minutes', () => {
  assert.equal(formatCutoffTime('09:00', 30), '09:30:00');
  assert.equal(formatCutoffTime('09:30', 15), '09:45:00');
});

test('working_hours_grace_minutes prevents 8h55m from becoming Half-Day under 9h rule', () => {
  const result = computeStatusFromRules({
    inTime: '09:06',
    outTime: '18:01',
    workMinutes: 535,
    lateIn: 0,
    settings: {
      shift_start: '09:00',
      shift_end: '18:00',
      grace_minutes: 30,
      enable_working_hours_rule: 1,
      full_day_minutes: 540,
      working_hours_grace_minutes: 15,
      half_day_minutes: 240,
    },
  });
  assert.equal(result.status, 'Present');
});

test('disabling enable_working_hours_rule skips full/half day hour check', () => {
  const result = computeStatusFromRules({
    inTime: '09:06',
    outTime: '18:01',
    workMinutes: 535,
    lateIn: 0,
    settings: {
      shift_start: '09:00',
      shift_end: '18:00',
      grace_minutes: 30,
      enable_working_hours_rule: 0,
      full_day_minutes: 540,
      half_day_minutes: 240,
    },
  });
  assert.equal(result.status, 'Present');
});

test('configurable below_half_day_status and late_penalty_action are respected', () => {
  const belowHalf = computeStatusFromRules({
    inTime: '09:00',
    outTime: '11:00',
    workMinutes: 120,
    lateIn: 0,
    settings: {
      enable_working_hours_rule: 1,
      full_day_minutes: 480,
      half_day_minutes: 240,
      below_half_day_status: 'Half-Day',
    },
  });
  assert.equal(belowHalf.status, 'Half-Day');

  const latePenalty = computeStatusFromRules({
    inTime: '09:45',
    outTime: '18:30',
    workMinutes: 525,
    lateIn: 45,
    priorLateCountThisMonth: 3,
    settings: {
      shift_start: '09:00',
      shift_end: '18:00',
      grace_minutes: 30,
      enable_late_rule: 1,
      enable_late_warning_quota: 1,
      late_warning_limit: 3,
      late_penalty_action: 'Absent',
    },
  });
  assert.equal(latePenalty.status, 'Absent');
});

test('grace_minutes = 30 treats 09:16 and 09:24 as Present even if Excel lateIn > 0', () => {
  const res = computeStatusFromRules({
    inTime: '09:24',
    outTime: '18:09',
    workMinutes: 525,
    lateIn: 24,
    settings: {
      shift_start: '09:00',
      shift_end: '18:00',
      grace_minutes: 30,
      enable_late_rule: 1,
      enable_working_hours_rule: 1,
      full_day_minutes: 480,
      half_day_minutes: 240,
    },
  });
  assert.equal(res.status, 'Present');
});
