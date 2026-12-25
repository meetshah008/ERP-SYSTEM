const escapeHtml = (value) =>
  String(value ?? '').replace(/[&<>"']/g, (c) => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#039;',
  }[c]));

// 2026-12-30 -> 30 Dec 2026
const formatDate = (value) => {
  if (!value) return '';
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return String(value);
  return date.toLocaleDateString('en-GB', {
    day: '2-digit', month: 'short', year: 'numeric', timeZone: 'UTC',
  });
};

const para = 'color:#475569;font-size:14px;line-height:1.7;';

// Header + footer (reminder mail jaisa)
function emailLayout(content) {
  return `
  <div style="margin:0;padding:30px 15px;background-color:#F4F6FA;font-family:Arial,Helvetica,sans-serif;">
    <div style="max-width:600px;margin:0 auto;background:#FFFFFF;border:1px solid #E2E8F0;border-radius:12px;overflow:hidden;">
      <div style="background:#1E293B;padding:24px 30px;color:#FFFFFF;">
        <h2 style="margin:0;font-size:24px;letter-spacing:1px;">ERP</h2>
        <p style="margin:6px 0 0;color:#CBD5E1;font-size:12px;">Management Notification</p>
      </div>
      <div style="padding:30px;">${content}</div>
      <div style="background:#F8FAFC;border-top:1px solid #E2E8F0;padding:20px 25px;text-align:center;">
        <p style="margin:0;color:#94A3B8;font-size:11px;line-height:1.6;">
          This is an automated notification from ERP.<br>Please do not reply to this email.
        </p>
      </div>
    </div>
  </div>`;
}

// Badge, heading, details box. rows = [['LABEL', 'Value'], ...]
function buildEmail({ subject, badge, heading, name, intro, rows, closing }) {
  const userName = name || 'Employee';
  const filled = rows.filter(([, value]) => value);

  const details = filled.map(([label, value], i) => `
    <div style="${i ? 'border-top:1px solid #E2E8F0;padding-top:15px;margin-top:15px;' : ''}">
      <p style="color:#64748B;font-size:11px;margin:0 0 6px;">${escapeHtml(label)}</p>
      <strong style="color:#1E293B;font-size:15px;">${escapeHtml(value)}</strong>
    </div>`).join('');

  const html = emailLayout(`
    <div style="display:inline-block;background:#FFF7ED;color:#C2410C;padding:8px 14px;border-radius:20px;font-size:11px;font-weight:bold;">${badge}</div>
    <h2 style="color:#1E293B;font-size:23px;margin:20px 0 10px;">${heading}</h2>
    <p style="${para}">Hi <strong>${escapeHtml(userName)}</strong>,<br><br>${intro}</p>
    <div style="background:#F8FAFC;border:1px solid #E2E8F0;border-radius:10px;padding:20px;margin:25px 0;">${details}</div>
    <p style="${para}">${closing}</p>
    <p style="color:#334155;font-size:14px;line-height:1.7;margin-top:25px;">Best Regards,<br><strong>ERP Team</strong></p>
  `);

  const text = [
    `Hi ${userName},`, '', intro, '',
    ...filled.map(([label, value]) => `${label}: ${value}`),
    '', closing, '', 'ERP Team',
  ].join('\n');

  return { subject: subject.replace(/[\r\n]+/g, ' '), text, html };
}

exports.taskAssignedEmail = ({ name, title, projectName, priority, dueDate }) =>
  buildEmail({
    subject: projectName
      ? `ERP - New Task: ${title} (${projectName})`
      : `ERP - New Task: ${title}`,
    badge: 'NEW TASK',
    heading: 'A new task is assigned to you!',
    name,
    intro: 'You have been assigned a new task. Please review the details below.',
    rows: [
      ['PROJECT', projectName],
      ['TASK TITLE', title],
      ['PRIORITY', priority],
      ['DUE DATE', formatDate(dueDate)],
    ],
    closing: 'Please update the task status in ERP once you have made progress.',
  });

exports.projectAssignedEmail = ({ name, projectName, projectCode, roleLabel }) =>
  buildEmail({
    subject: `ERP - Assigned to Project: ${projectName}`,
    badge: 'NEW PROJECT',
    heading: 'You have been added to a project!',
    name,
    intro: 'You have been assigned to the following project.',
    rows: [
      ['PROJECT NAME', projectName],
      ['PROJECT CODE', projectCode],
      ['YOUR ROLE', roleLabel],
    ],
    closing: 'Please check the project in ERP and coordinate with your team.',
  });
