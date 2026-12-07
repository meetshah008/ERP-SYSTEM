function toMinsFromHHMM(timeStr) {
  if (!timeStr) return null;
  const parts = String(timeStr).trim().split(':');
  const h = parseInt(parts[0], 10);
  const m = parseInt(parts[1] || '0', 10);
  if (Number.isNaN(h) || Number.isNaN(m)) return null;
  return h * 60 + m;
}

function toIntSetting(val, fallback) {
  if (val === null || val === undefined || val === '') return fallback;
  const n = parseInt(val, 10);
  return Number.isNaN(n) ? fallback : n;
}

function toFloatSetting(val, fallback) {
  if (val === null || val === undefined || val === '') return fallback;
  const n = parseFloat(val);
  return Number.isNaN(n) ? fallback : n;
}

function formatCutoffTime(shiftStart = '09:00', graceMinutes = 30) {
  const startMins = toMinsFromHHMM(shiftStart) ?? 540;
  const total = Math.max(0, Math.min(23 * 60 + 59, startMins + toIntSetting(graceMinutes, 0)));
  const hh = String(Math.floor(total / 60)).padStart(2, '0');
  const mm = String(total % 60).padStart(2, '0');
  return `${hh}:${mm}:00`;
}

function computeStatusFromRules({
  inTime,
  outTime,
  workMinutes,
  lateIn,
  settings = {},
  priorLateCountThisMonth = 0,
  isApprovedLeave = false,
  isSunday = false,
}) {
  const shiftStartMins = toMinsFromHHMM(settings.shift_start) ?? 540;
  const shiftEndMins = toMinsFromHHMM(settings.shift_end) ?? 1080;
  const graceMins = toIntSetting(settings.grace_minutes, 30);
  const cutoffMins = shiftStartMins + graceMins;

  const enableWorkingHoursRule = toIntSetting(settings.enable_working_hours_rule, 1) === 1;
  const fullDayMins = toIntSetting(settings.full_day_minutes, 480);
  const workingHoursGraceMins = toIntSetting(settings.working_hours_grace_minutes, 0);
  const effectiveFullDayMins = Math.max(0, fullDayMins - workingHoursGraceMins);
  const halfDayMins = toIntSetting(settings.half_day_minutes, 240);
  const belowHalfDayStatus = settings.below_half_day_status || 'Absent';

  const enableEarlyGoing = toIntSetting(settings.enable_early_going_rule, 1) === 1;
  const earlyGraceMins = toIntSetting(settings.early_going_grace_minutes, 15);
  const earlyGoingAction = settings.early_going_action || 'Half-Day';

  const enableLateRule = toIntSetting(settings.enable_late_rule, 1) === 1;
  const quotaEnabled = toIntSetting(settings.enable_late_warning_quota, 1) === 1;
  const warningLimit = toIntSetting(settings.late_warning_limit, 3);
  const latePenaltyAction = settings.late_penalty_action || 'Half-Day';

  const inMins = toMinsFromHHMM(inTime);
  const outMins = toMinsFromHHMM(outTime);
  const calcWorkMins = workMinutes > 0
    ? workMinutes
    : (inMins !== null && outMins !== null && outMins > inMins ? outMins - inMins : 0);

  let status = 'Present';

  // 1. Leave Integration: Approved Leave date overrides absence
  if (isApprovedLeave && !inTime && !outTime) {
    status = settings.leave_override_status || 'On Leave';
  }
  // 1B. Weekly Off check when no punches recorded
  else if (isSunday && !inTime && !outTime && calcWorkMins === 0) {
    status = settings.weekly_off_status || 'Weekly Off';
  }
  // 2. Auto Absent / Auto Present when both punches missing
  else if (!inTime && !outTime && calcWorkMins === 0) {
    status = settings.no_punch_default_status || 'Absent';
  }
  // 3. Missing In-Punch or Out-Punch Rule
  else if ((inTime && !outTime) || (!inTime && outTime)) {
    status = settings.missing_out_punch_status || 'Missing';
  }
  // 4. Half-Day / Full-Day Working Hours Rule (with configurable grace)
  else if (enableWorkingHoursRule && calcWorkMins > 0 && calcWorkMins < halfDayMins) {
    status = belowHalfDayStatus;
  } else if (enableWorkingHoursRule && calcWorkMins >= halfDayMins && calcWorkMins < effectiveFullDayMins) {
    status = 'Half-Day';
  }
  // 5. Early Going Rule
  else if (
    enableEarlyGoing &&
    outMins !== null &&
    outMins < (shiftEndMins - earlyGraceMins) &&
    earlyGoingAction !== 'Ignore'
  ) {
    status = earlyGoingAction;
  }
  // 6. Late Mark Rule + Warning Quota
  const isLateByCheckIn = inMins !== null
    ? inMins > cutoffMins
    : (lateIn > graceMins);
  if (status === 'Present' && enableLateRule && isLateByCheckIn) {
    if (quotaEnabled && priorLateCountThisMonth >= warningLimit) {
      status = latePenaltyAction;
    } else {
      status = 'Late';
    }
  }

  // 7. Auto Overtime (OT) Rule
  let overtimeHours = 0;
  if (toIntSetting(settings.enable_auto_overtime, 1) === 1 && outMins !== null) {
    const extra = outMins - shiftEndMins;
    const buffer = toIntSetting(settings.overtime_buffer_minutes, 30);
    if (extra >= buffer) {
      overtimeHours = Number((extra / 60).toFixed(2));
    }
  }

  return { status, overtimeHours };
}

module.exports = {
  toMinsFromHHMM,
  toIntSetting,
  toFloatSetting,
  formatCutoffTime,
  computeStatusFromRules,
};
