const db = require('../config/db');
const { sendEmail } = require('./email_service');

// ==========================================
// 1. CREATE REMINDER LOG TABLE
// ==========================================

async function ensureDueReminderLogTable() {
  await db.query(`
    CREATE TABLE IF NOT EXISTS DUE_REMINDER_LOG (
      id INT AUTO_INCREMENT PRIMARY KEY,
      entity_type VARCHAR(20) NOT NULL,
      entity_id INT NOT NULL,
      employee_id INT NOT NULL,
      due_date DATE NOT NULL,
      sent_at DATETIME DEFAULT CURRENT_TIMESTAMP,
      UNIQUE KEY uniq_reminder (
        entity_type, entity_id, employee_id, due_date
      )
    )
  `);
}

// ==========================================
// 2. HTML ESCAPE HELPER
// ==========================================

function escapeHtml(value) {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#039;');
}

// ==========================================
// 3. COMMON EMAIL DESIGN
// ==========================================

function emailLayout(content) {
  return `
    <div style="
      margin:0;
      padding:30px 15px;
      background-color:#F4F6FA;
      font-family:Arial,Helvetica,sans-serif;
    ">

      <div style="
        max-width:600px;
        margin:0 auto;
        background:#FFFFFF;
        border:1px solid #E2E8F0;
        border-radius:12px;
        overflow:hidden;
      ">

        <!-- Header -->
        <div style="
          background:#1E293B;
          padding:24px 30px;
          color:#FFFFFF;
        ">
          <h2 style="
            margin:0;
            font-size:24px;
            letter-spacing:1px;
          ">ERP</h2>

          <p style="
            margin:6px 0 0;
            color:#CBD5E1;
            font-size:12px;
          ">
            Management Notification
          </p>
        </div>

        <!-- Main Content -->
        <div style="padding:30px;">
          ${content}
        </div>

        <!-- Footer -->
        <div style="
          background:#F8FAFC;
          border-top:1px solid #E2E8F0;
          padding:20px 25px;
          text-align:center;
        ">
          <p style="
            margin:0;
            color:#94A3B8;
            font-size:11px;
            line-height:1.6;
          ">
            This is an automated notification from ERP.
            <br>
            Please do not reply to this email.
          </p>
        </div>

      </div>
    </div>
  `;
}

// ==========================================
// 4. TASK REMINDER EMAIL TEMPLATE
// ==========================================

function taskReminderTemplate(row) {
  const employee = escapeHtml(row.full_name || 'Employee');
  const task = escapeHtml(row.title);
  const project = escapeHtml(row.project_name);
  const dueDate = escapeHtml(row.due_display || row.due_d);

  return emailLayout(`
    <div style="
      display:inline-block;
      background:#FFF7ED;
      color:#C2410C;
      padding:8px 14px;
      border-radius:20px;
      font-size:11px;
      font-weight:bold;
    ">
      UPCOMING DEADLINE
    </div>

    <h2 style="
      color:#1E293B;
      font-size:23px;
      margin:20px 0 10px;
    ">
      Your task is due in 2 days!
    </h2>

    <p style="
      color:#475569;
      font-size:14px;
      line-height:1.7;
    ">
      Hi <strong>${employee}</strong>,
      <br><br>
      This is a friendly reminder that your assigned task
      is approaching its deadline. Please review the details
      below and ensure it is completed on time.
    </p>

    <div style="
      background:#F8FAFC;
      border:1px solid #E2E8F0;
      border-radius:10px;
      padding:20px;
      margin:25px 0;
    ">

      ${row.project_name ? `
        <div style="margin-bottom:18px;">
          <p style="
            color:#64748B;
            font-size:11px;
            margin:0 0 6px;
          ">PROJECT</p>

          <strong style="
            color:#1E293B;
            font-size:15px;
          ">${project}</strong>
        </div>
      ` : ''}

      <div style="margin-bottom:18px;">
        <p style="
          color:#64748B;
          font-size:11px;
          margin:0 0 6px;
        ">TASK TITLE</p>

        <strong style="
          color:#1E293B;
          font-size:15px;
        ">${task}</strong>
      </div>

      <div style="
        border-top:1px solid #E2E8F0;
        padding-top:15px;
      ">
        <p style="
          color:#64748B;
          font-size:11px;
          margin:0 0 6px;
        ">DUE DATE</p>

        <strong style="
          color:#DC2626;
          font-size:17px;
        ">${dueDate}</strong>
      </div>

    </div>

    <p style="
      color:#475569;
      font-size:14px;
      line-height:1.7;
    ">
      Please prioritize this task and update its status
      in ERP once you have made progress.
    </p>

    <p style="
      color:#334155;
      font-size:14px;
      line-height:1.7;
      margin-top:25px;
    ">
      Best Regards,<br>
      <strong>ERP Team</strong>
    </p>
  `);
}

// ==========================================
// 5. PROJECT REMINDER EMAIL TEMPLATE
// ==========================================

function projectReminderTemplate(row) {
  const employee = escapeHtml(row.full_name || 'Employee');
  const project = escapeHtml(row.project_name);
  const projectCode = escapeHtml(row.project_code || 'N/A');
  const dueDate = escapeHtml(row.due_display || row.due_d);

  return emailLayout(`
    <div style="
      display:inline-block;
      background:#FFF7ED;
      color:#C2410C;
      padding:8px 14px;
      border-radius:20px;
      font-size:11px;
      font-weight:bold;
    ">
      PROJECT DEADLINE
    </div>

    <h2 style="
      color:#1E293B;
      font-size:23px;
      margin:20px 0 10px;
    ">
      Project deadline is approaching!
    </h2>

    <p style="
      color:#475569;
      font-size:14px;
      line-height:1.7;
    ">
      Hi <strong>${employee}</strong>,
      <br><br>
      This is a reminder that the following project
      is scheduled to reach its target completion date
      in 2 days.
    </p>

    <div style="
      background:#F8FAFC;
      border:1px solid #E2E8F0;
      border-radius:10px;
      padding:20px;
      margin:25px 0;
    ">

      <div style="margin-bottom:18px;">
        <p style="
          color:#64748B;
          font-size:11px;
          margin:0 0 6px;
        ">PROJECT NAME</p>

        <strong style="
          color:#1E293B;
          font-size:16px;
        ">${project}</strong>
      </div>

      <div style="margin-bottom:18px;">
        <p style="
          color:#64748B;
          font-size:11px;
          margin:0 0 6px;
        ">PROJECT CODE</p>

        <strong style="
          color:#1E293B;
          font-size:14px;
        ">${projectCode}</strong>
      </div>

      <div style="
        border-top:1px solid #E2E8F0;
        padding-top:15px;
      ">
        <p style="
          color:#64748B;
          font-size:11px;
          margin:0 0 6px;
        ">TARGET END DATE</p>

        <strong style="
          color:#DC2626;
          font-size:17px;
        ">${dueDate}</strong>
      </div>

    </div>

    <p style="
      color:#475569;
      font-size:14px;
      line-height:1.7;
    ">
      Please review the project progress and coordinate
      with your team to ensure timely completion.
    </p>

    <p style="
      color:#334155;
      font-size:14px;
      line-height:1.7;
      margin-top:25px;
    ">
      Best Regards,<br>
      <strong>ERP Team</strong>
    </p>
  `);
}

// ==========================================
// 6. SEND TASK DUE REMINDERS
// ==========================================

async function sendTaskDueReminders() {
  const [tasks] = await db.query(`
    SELECT
      t.task_id,
      t.title,
      DATE_FORMAT(t.due_date, '%Y-%m-%d') AS due_d,
      DATE_FORMAT(t.due_date, '%d %b %Y') AS due_display,
      p.project_name,
      e.employee_id,
      e.email,
      e.full_name

    FROM task t

    LEFT JOIN project p
      ON t.project_id = p.project_id

    JOIN EMPLOYEE e

    WHERE (
        e.employee_id = t.assigned_to
        OR EXISTS (
          SELECT 1
          FROM task_assignees ta
          WHERE ta.task_id = t.task_id
            AND ta.employee_id = e.employee_id
        )
      )
      AND t.due_date IS NOT NULL
      AND DATE(t.due_date) = DATE_ADD(CURDATE(), INTERVAL 2 DAY)

      AND UPPER(COALESCE(t.status, ''))
        NOT IN ('DONE', 'COMPLETED', 'COMPLETE')

      AND e.email IS NOT NULL
      AND TRIM(e.email) <> ''
  `);

  for (const row of tasks) {
    const [existing] = await db.query(
      `SELECT id
       FROM DUE_REMINDER_LOG
       WHERE entity_type = 'TASK'
         AND entity_id = ?
         AND employee_id = ?
         AND due_date = ?
       LIMIT 1`,
      [row.task_id, row.employee_id, row.due_d]
    );

    if (existing.length > 0) continue;

    const subject = row.project_name
      ? `ERP - Due in 2 Days: ${row.title} (${row.project_name})`
      : `ERP - Due in 2 Days: ${row.title}`;

    const res = await sendEmail({
      to: row.email,
      subject,

      text: `
Hi ${row.full_name || 'Employee'},

Reminder: ${row.project_name
  ? `Project "${row.project_name}" | `
  : ''
}Task "${row.title}" is due on ${row.due_display} (in 2 days).

Please ensure timely completion.

ERP Team
      `,

      html: taskReminderTemplate(row),
    });

    if (res.sent) {
      await db.query(
        `INSERT IGNORE INTO DUE_REMINDER_LOG
          (entity_type, entity_id, employee_id, due_date)
         VALUES ('TASK', ?, ?, ?)`,
        [row.task_id, row.employee_id, row.due_d]
      );
    }
  }
}

// ==========================================
// 7. SEND PROJECT DUE REMINDERS
// ==========================================

async function sendProjectDueReminders() {
  const [projects] = await db.query(`
    SELECT
      p.project_id,
      p.project_name,
      p.project_code,
      DATE_FORMAT(p.target_end_date, '%Y-%m-%d') AS due_d,
      DATE_FORMAT(p.target_end_date, '%d %b %Y') AS due_display,
      e.employee_id,
      e.email,
      e.full_name

    FROM project p

    JOIN EMPLOYEE e

    WHERE (
        e.employee_id = p.head_user_id
        OR e.employee_id = p.project_leader_id
        OR EXISTS (
          SELECT 1
          FROM project_member pm
          WHERE pm.project_id = p.project_id
            AND pm.employee_id = e.employee_id
        )
      )
      AND p.target_end_date IS NOT NULL
      AND DATE(p.target_end_date) = DATE_ADD(CURDATE(), INTERVAL 2 DAY)

      AND LOWER(COALESCE(p.status, ''))
        NOT IN ('completed', 'cancelled')

      AND e.email IS NOT NULL
      AND TRIM(e.email) <> ''
  `);

  for (const row of projects) {
    const [existing] = await db.query(
      `SELECT id
       FROM DUE_REMINDER_LOG
       WHERE entity_type = 'PROJECT'
         AND entity_id = ?
         AND employee_id = ?
         AND due_date = ?
       LIMIT 1`,
      [row.project_id, row.employee_id, row.due_d]
    );

    if (existing.length > 0) continue;

    const res = await sendEmail({
      to: row.email,

      subject: `ERP - Project Due in 2 Days: ${row.project_name}`,

      text: `
Hi ${row.full_name || 'Employee'},

Reminder: Project "${row.project_name}" (${row.project_code || 'N/A'})
is due on ${row.due_display} (in 2 days).

Please review the project progress and ensure timely completion.

ERP Team
      `,

      html: projectReminderTemplate(row),
    });

    if (res.sent) {
      await db.query(
        `INSERT IGNORE INTO DUE_REMINDER_LOG
          (entity_type, entity_id, employee_id, due_date)
         VALUES ('PROJECT', ?, ?, ?)`,
        [row.project_id, row.employee_id, row.due_d]
      );
    }
  }
}

// ==========================================
// 8. MAIN REMINDER JOB
// ==========================================

async function runDueDateReminders() {
  try {
    await ensureDueReminderLogTable();

    await sendTaskDueReminders();
    await sendProjectDueReminders();

  } catch (err) {
    console.warn(
      'Due date reminder job error:',
      err.message
    );
  }
}

// ==========================================
// 9. SCHEDULER
// ==========================================

function startDueDateReminderScheduler() {
  // First check 10 seconds after server startup
  setTimeout(runDueDateReminders, 10 * 1000);

  // Then check every 6 hours
  setInterval(runDueDateReminders, 6 * 60 * 60 * 1000);
}

module.exports = {
  startDueDateReminderScheduler,
  runDueDateReminders,
};
