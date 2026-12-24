const db = require('../../config/db');
const jwt = require('jsonwebtoken');
const { sendEmail } = require('../../utils/email_service');
const { resolveCompanyId, resolveRequesterInfo } = require('../../utils/tenant');
const { effectivePermissions } = require('../../utils/auth');
const {
  normalizeEmployeeIds,
  normalizeStatus,
  initialTaskStatus,
  canAssigneeSetStatus,
  canApproveTask,
} = require('../../utils/task_workflow');

function normalizeTaskPriority(raw, fallback = 'Medium') {
  const key = String(raw || '').trim().toUpperCase();
  if (key === 'LOW') return 'Low';
  if (key === 'HIGH') return 'High';
  if (key === 'URGENT' || key === 'CRITICAL') return 'Urgent';
  if (key === 'MEDIUM' || key === 'NORMAL') return 'Medium';
  return fallback;
}

async function resolveRequesterEmployee(req) {
  // 1. Direct req.user
  if (req.user && (req.user.employeeId || req.user.employee_id)) {
    return parseInt(req.user.employeeId || req.user.employee_id, 10);
  }

  // 2. Authorization Bearer Token
  if (req.headers && req.headers.authorization && req.headers.authorization.startsWith('Bearer ')) {
    try {
      const token = req.headers.authorization.split(' ')[1];
      const decoded = jwt.verify(token, process.env.JWT_SECRET || 'secret');
      if (decoded && (decoded.employeeId || decoded.employee_id)) {
        return parseInt(decoded.employeeId || decoded.employee_id, 10);
      }
      if (decoded && (decoded.userId || decoded.user_id)) {
        const uId = parseInt(decoded.userId || decoded.user_id, 10);
        const [empRows] = await db.query('SELECT employee_id FROM employee WHERE user_id = ? LIMIT 1', [uId]);
        if (empRows.length > 0) return empRows[0].employee_id;
      }
    } catch (_) {}
  }

  // 3. Headers
  if (req.headers && req.headers['x-employee-id']) {
    const eid = parseInt(req.headers['x-employee-id'], 10);
    if (!isNaN(eid)) return eid;
  }
  if (req.headers && req.headers['x-user-id']) {
    const uid = parseInt(req.headers['x-user-id'], 10);
    if (!isNaN(uid)) {
      const [empRows] = await db.query('SELECT employee_id FROM employee WHERE user_id = ? LIMIT 1', [uid]);
      if (empRows.length > 0) return empRows[0].employee_id;
    }
  }

  // 4. Body / Query
  const rawEmpId = req.body?.employee_id || req.query?.employee_id;
  if (rawEmpId) {
    const eid = parseInt(rawEmpId, 10);
    if (!isNaN(eid)) return eid;
  }
  const rawUserId = req.body?.user_id || req.query?.user_id || req.user?.id || req.user?.userId;
  if (rawUserId) {
    const uid = parseInt(rawUserId, 10);
    if (!isNaN(uid)) {
      const [empRows] = await db.query('SELECT employee_id FROM employee WHERE user_id = ? LIMIT 1', [uid]);
      if (empRows.length > 0) return empRows[0].employee_id;
    }
  }

  return null;
}

const sendNotification = async ({ companyId = 1, title, message, type, referenceId, targetUserId }) => {
  try {
    await db.query(`
      CREATE TABLE IF NOT EXISTS NOTIFICATION (
        notification_id INT AUTO_INCREMENT PRIMARY KEY,
        company_id INT NOT NULL DEFAULT 1,
        title VARCHAR(150) NOT NULL,
        message TEXT NOT NULL,
        type VARCHAR(50) DEFAULT 'GENERAL',
        reference_id INT DEFAULT NULL,
        target_user_id INT DEFAULT NULL,
        target_role VARCHAR(50) DEFAULT NULL,
        sender_user_id INT DEFAULT NULL,
        is_read TINYINT(1) DEFAULT 0,
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
      )
    `);
    await db.query(`
      INSERT INTO NOTIFICATION (company_id, title, message, type, reference_id, target_user_id)
      VALUES (?, ?, ?, ?, ?, ?)
    `, [companyId, title, message, type, referenceId, targetUserId]);
  } catch (err) {
    console.warn('Task notification failed:', err.message);
  }
};

async function fetchTaskReviewers(taskId) {
  try {
    const [rows] = await db.query(
      `SELECT e.employee_id, e.full_name, e.emp_code, e.designation
       FROM task_reviewers tr
       JOIN employee e ON tr.employee_id = e.employee_id
       WHERE tr.task_id = ?`,
      [taskId]
    );
    return rows;
  } catch (_) {
    return [];
  }
}

// 1. NAYA TASK ASSIGN KARNA (General ya Project Task - Supports Single or Multiple Assignees)
exports.createTask = async (req, res) => {
  try {
    const { assigned_to, assignees, reviewers, title, description, priority, status, due_date, project_id, estimated_hours, subtasks, is_private } = req.body;

    // Handle multiple assignees or single assigned_to
    let assigneeList = [];
    if (Array.isArray(assignees) && assignees.length > 0) {
      assigneeList = assignees.map(id => parseInt(id)).filter(id => !isNaN(id));
    } else if (assigned_to) {
      assigneeList = [parseInt(assigned_to)];
    }

    if (assigneeList.length === 0 || !title) {
      return res.status(400).json({ success: false, message: 'At least 1 Assignee and Task Title are required!' });
    }

    const reviewerList = normalizeEmployeeIds(reviewers);
    // Reviewer tasks go straight to REVIEW; without reviewers the form's choice is kept.
    const initialStatus = initialTaskStatus(status, reviewerList);

    const requester = await resolveRequesterInfo(req);
    const assignedBy = requester.employeeId || null;

    const primaryAssignee = assigneeList[0];
    let effCompanyId = resolveCompanyId(req) || req.body.company_id;
    if (!effCompanyId && project_id) {
      try {
        const [pRows] = await db.query('SELECT company_id FROM project WHERE project_id = ?', [project_id]);
        if (pRows.length > 0 && pRows[0].company_id) effCompanyId = pRows[0].company_id;
      } catch (_) {}
    }
    effCompanyId = effCompanyId || 1;

    const [result] = await db.query(
      `INSERT INTO task (company_id, assigned_to, assigned_by, project_id, title, description, priority, status, due_date, estimated_hours, is_private)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      [effCompanyId, primaryAssignee, assignedBy, project_id || null, title, description || '', normalizeTaskPriority(priority, 'Medium'), initialStatus, due_date || null, estimated_hours || 0, is_private ? 1 : 0]
    );

    const taskId = result.insertId;

        // Notification to assigned employees
        if (assigneeList.length > 0) {
          let projectName = '';
          if (project_id) {
            const [pRows] = await db.query(
              'SELECT project_name FROM PROJECT WHERE project_id = ? LIMIT 1',
              [project_id]
            );
            if (pRows.length > 0) projectName = pRows[0].project_name || '';
          }

          const [empUsers] = await db.query(
            `SELECT employee_id, user_id, email, full_name FROM EMPLOYEE WHERE employee_id IN (?)`,
            [assigneeList]
          );
          for (const eu of empUsers) {
            if (eu.user_id) {
              await sendNotification({
                companyId: effCompanyId,
                title: 'New Task Assigned 📋',
                message: `You have been assigned a new task "${title}" (Priority: ${priority || 'MEDIUM'}).`,
                type: 'TASK_ASSIGNED',
                referenceId: taskId,
                targetUserId: eu.user_id
              });
            }
            if (eu.email) {
              sendEmail({
                to: eu.email,
                subject: projectName
                  ? `ERP - New Task Assigned: ${title} (${projectName})`
                  : `ERP - New Task Assigned: ${title}`,
                text: `Hi ${eu.full_name || 'Employee'}, ${projectName ? `Project: ${projectName} | ` : ''}Task: "${title}" (Priority: ${priority || 'MEDIUM'}${due_date ? ', Due: ' + due_date : ''}).`,
                html: `
                  <div style="font-family: Arial, sans-serif; padding: 16px;">
                    <h2>New Task Assigned 📋</h2>
                    <p>Hi ${eu.full_name || 'Employee'},</p>
                    ${projectName ? `<p><b>Project:</b> ${projectName}</p>` : ''}
                    <p><b>Task:</b> ${title}</p>
                    <p><b>Priority:</b> ${priority || 'MEDIUM'}${due_date ? ` &nbsp;|&nbsp; <b>Due Date:</b> ${due_date}` : ''}</p>
                  </div>
                `,
              }).catch(() => {});
            }
          }
        }

    // Insert all assignees into task_assignees table
    for (const empId of assigneeList) {
      await db.query(
        `INSERT IGNORE INTO task_assignees (task_id, employee_id) VALUES (?, ?)`,
        [taskId, empId]
      );
    }

    // Insert chosen reviewers and inform them that approval may be requested.
    if (reviewerList.length > 0) {
      try {
        for (const empId of reviewerList) {
          await db.query(
            `INSERT IGNORE INTO task_reviewers (task_id, employee_id) VALUES (?, ?)`,
            [taskId, empId]
          );
        }
      } catch (err) {
        console.warn('Could not save task reviewers:', err.message);
      }
      try {
        const [reviewerUsers] = await db.query(
          `SELECT employee_id, user_id FROM EMPLOYEE WHERE employee_id IN (?)`,
          [reviewerList]
        );
        for (const ru of reviewerUsers) {
          if (ru.user_id) {
            const isImmediateReview = initialStatus === 'REVIEW';
            await sendNotification({
              companyId: effCompanyId,
              title: isImmediateReview ? 'Task Ready for Review 🔎' : 'Task Review Assigned 🔎',
              message: isImmediateReview
                ? `Task "${title}" is waiting for your approval.`
                : `You are a reviewer for task "${title}". You can approve it once it is sent for review.`,
              type: isImmediateReview ? 'TASK_REVIEW_REQUEST' : 'TASK_REVIEW_ASSIGNED',
              referenceId: taskId,
              targetUserId: ru.user_id
            });
          }
        }
      } catch (err) {
        console.warn('Reviewer notification failed:', err.message);
      }
    }

    if (Array.isArray(subtasks) && subtasks.length > 0) {
      for (const st of subtasks) {
        if (st && st.trim()) {
          await db.query(
            `INSERT INTO task_subtask (task_id, title, is_completed) VALUES (?, ?, 0)`,
            [taskId, st.trim()]
          );
        }
      }
    }

    return res.status(201).json({
      success: true,
      message: 'Task successfully created!',
      task_id: taskId
    });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};

// 2. SAARE TASKS KI LIST DEKHNA (Get All Tasks with Project name & Multi-Assignees)
exports.getTasks = async (req, res) => {
  try {
    const { employee_id, user_id, role, project_id } = req.query;
    const requester = await resolveRequesterInfo(req);
    const normalizedRole = String(role || requester.role || '')
      .trim()
      .toLowerCase();
    // Accept Admin / ADMIN / Super Admin consistently with permissions.js.
    const isSuperAdmin = normalizedRole.includes('admin');

    // Agar role ya employee_id ya user_id explicitly bheja hai tabhi filtering karenge
    const isFilteringRequested = Boolean(role || employee_id || user_id);

    // Always resolve requester's employeeId so private personal tasks (is_private = 1)
    // remain visible to their owner even when a Module Manager fetches without query params.
    const parsedQueryEmpId = employee_id ? parseInt(employee_id, 10) : NaN;
    const empId = !isNaN(parsedQueryEmpId) ? parsedQueryEmpId : requester.employeeId;

    let query = `
      SELECT t.*,
             DATE_FORMAT(t.due_date, '%Y-%m-%d') AS due_date,
             e.employee_id, e.full_name as assigned_worker, e.emp_code,
             p.project_name, p.project_code, p.project_leader_id, p.head_user_id
      FROM task t
      LEFT JOIN employee e ON t.assigned_to = e.employee_id
      LEFT JOIN project p ON t.project_id = p.project_id
    `;

    const companyId = resolveCompanyId(req);
    const whereConditions = [];
    const params = [];

    const includeInactive = req.query.include_inactive === '1' || req.query.include_inactive === 'true';
    try { await db.query('ALTER TABLE task ADD COLUMN is_active TINYINT(1) NOT NULL DEFAULT 1'); } catch (_) {}

    if (companyId) {
      whereConditions.push('(t.company_id = ? OR p.company_id = ?)');
      params.push(companyId, companyId);
      if (!includeInactive) {
        whereConditions.push('COALESCE(t.is_active, 1) = 1');
      }
    } else {
      whereConditions.push('1 = 0');
    }

    if (project_id) {
      whereConditions.push('t.project_id = ?');
      params.push(project_id);
    }

    // Strict task privacy rules:
    // 1. If a task belongs to a project (project_id IS NOT NULL), it is visible to all members of that project (including self-assigned tasks).
    // 2. If it is a General Task (project_id IS NULL), private tasks (is_private = 1) remain visible ONLY to the assigned employee!
    whereConditions.push(`(
      t.project_id IS NOT NULL
      OR (t.is_private = 0 OR t.is_private IS NULL)
      OR (
        ? IS NOT NULL AND (
          t.assigned_to = ?
          OR EXISTS (SELECT 1 FROM task_assignees ta WHERE ta.task_id = t.task_id AND ta.employee_id = ?)
        )
      )
    )`);
    params.push(empId, empId, empId);

    // Agar filtering requested hai aur non-super-admin employee hai
    if (isFilteringRequested && !isSuperAdmin) {
      if (empId) {
        whereConditions.push(`(
            t.assigned_to = ?
            OR t.assigned_by = ?
            OR EXISTS (SELECT 1 FROM task_assignees ta WHERE ta.task_id = t.task_id AND ta.employee_id = ?)
            OR EXISTS (SELECT 1 FROM task_reviewers tr WHERE tr.task_id = t.task_id AND tr.employee_id = ?)
            OR EXISTS (
              SELECT 1 FROM project_member pm
              WHERE pm.project_id = t.project_id AND pm.employee_id = ?
            )
            OR EXISTS (
              SELECT 1 FROM project pr
              WHERE pr.project_id = t.project_id AND (pr.project_leader_id = ? OR pr.head_user_id = ?)
            )
          )`);
        params.push(empId, empId, empId, empId, empId, empId, empId);
      } else {
        // Non-admin employee jiska koi employee record linked nahi hai
        whereConditions.push('1 = 0');
      }
    }

    if (whereConditions.length > 0) {
      query += ` WHERE ${whereConditions.join(' AND ')} `;
    }

    query += ` ORDER BY t.task_id DESC`;

    const [tasks] = await db.query(query, params);

    for (const task of tasks) {
      const [subtasks] = await db.query(
        `SELECT * FROM task_subtask WHERE task_id = ? ORDER BY subtask_id ASC`,
        [task.task_id]
      );
      task.subtasks = subtasks;

      const [assignees] = await db.query(
        `SELECT e.employee_id, e.full_name, e.emp_code, e.designation
         FROM task_assignees ta
         JOIN employee e ON ta.employee_id = e.employee_id
         WHERE ta.task_id = ?`,
        [task.task_id]
      );
      task.assignees = assignees;
      if (assignees.length > 0) {
        task.assigned_worker = assignees.map(a => a.full_name).join(', ');
      }
      task.reviewers = await fetchTaskReviewers(task.task_id);
    }

    return res.status(200).json({ success: true, data: tasks });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};


// 2B. EK TASK KI DETAIL DATA (Single Task Details with subtasks, timesheets, assignees, project)
exports.getTaskDetails = async (req, res) => {
  try {
    const { id } = req.params;
    const [tasks] = await db.query(
      `SELECT t.*,
              DATE_FORMAT(t.due_date, '%Y-%m-%d') AS due_date,
              e.employee_id, e.full_name as assigned_worker, e.emp_code, e.designation as worker_designation,
              ab.full_name as assigned_by_name,
              p.project_name, p.project_code, p.project_leader_id, p.head_user_id, p.status as project_status
       FROM task t
       LEFT JOIN employee e ON t.assigned_to = e.employee_id
       LEFT JOIN employee ab ON t.assigned_by = ab.employee_id
       LEFT JOIN project p ON t.project_id = p.project_id
       WHERE t.task_id = ?`,
      [id]
    );

    if (tasks.length === 0) {
      return res.status(404).json({ success: false, message: 'Task not found!' });
    }

    const task = tasks[0];

    // Subtasks
    const [subtasks] = await db.query(
      `SELECT * FROM task_subtask WHERE task_id = ? ORDER BY subtask_id ASC`,
      [id]
    );
    task.subtasks = subtasks;

    // Multi-Assignees
    const [assignees] = await db.query(
      `SELECT e.employee_id, e.full_name, e.emp_code, e.designation
       FROM task_assignees ta
       JOIN employee e ON ta.employee_id = e.employee_id
       WHERE ta.task_id = ?`,
      [id]
    );
    task.assignees = assignees;
    if (assignees.length > 0) {
      task.assigned_worker = assignees.map(a => a.full_name).join(', ');
    }

    // Multi-Reviewers
    task.reviewers = await fetchTaskReviewers(id);

    // Timesheets (hours logged for this specific task)
    let timesheets = [];
    try {
      const [ts] = await db.query(
        `SELECT ts.*, e.full_name as worker_name, e.emp_code
         FROM project_timesheet ts
         LEFT JOIN employee e ON ts.employee_id = e.employee_id
         WHERE ts.task_id = ?
         ORDER BY ts.log_date DESC`,
        [id]
      );
      timesheets = ts;
    } catch (_) {}
    task.timesheets = timesheets;

 // Attachments (metadata only, without LONGBLOB bytes)
 let attachments = [];
 try {
   const [attRows] = await db.query(
     `SELECT a.attachment_id, a.task_id, a.uploaded_by, a.file_name, a.mime_type, a.file_size, a.created_at,
             e.full_name AS uploader_name
      FROM task_attachments a
      LEFT JOIN employee e ON a.uploaded_by = e.employee_id
      WHERE a.task_id = ?
      ORDER BY a.created_at DESC`,
     [id]
   );
   attachments = attRows;
 } catch (_) {}
 task.attachments = attachments;

    return res.status(200).json({ success: true, data: task });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};

// 3. TASK STATUS: TODO -> IN_PROGRESS -> REVIEW -> DONE
// Assignees can move a task to REVIEW; a chosen reviewer must approve to reach DONE.
exports.updateTaskStatus = async (req, res) => {
  try {
    const { id } = req.params;
    const targetStatus = normalizeStatus(req.body?.status, null);

    if (!targetStatus) {
      return res.status(400).json({
        success: false,
        message: 'Invalid status! Allowed: TODO, IN_PROGRESS, REVIEW, DONE.'
      });
    }

    // A. Fetch task details
    const [tasks] = await db.query(
      'SELECT task_id, assigned_to, assigned_by, company_id, title, status FROM task WHERE task_id = ?',
      [id]
    );
    if (tasks.length === 0) {
      return res.status(404).json({ success: false, message: 'Task not found!' });
    }
    const currentTask = tasks[0];

    // B. Collect all assigned employee IDs
    const [assigneeRows] = await db.query('SELECT employee_id FROM task_assignees WHERE task_id = ?', [id]);
    const assigneeIds = new Set(
      [currentTask.assigned_to, ...assigneeRows.map(r => r.employee_id)]
        .filter(e => e !== null && e !== undefined)
        .map(e => parseInt(e, 10))
    );

    // C. Resolve authenticated requester employee ID & admin status
    const requester = await resolveRequesterInfo(req);

    // D. Enforce permission: ONLY assigned user OR Super Admin can update status
    if (!requester.isSuperAdmin && (!requester.employeeId || !assigneeIds.has(requester.employeeId))) {
      return res.status(403).json({
        success: false,
        message: 'Access Denied: Only the assigned employee or admin can change task status!'
      });
    }

    // E. Non-private tasks require review approval before completion (even without explicit reviewers).
    const reviewers = await fetchTaskReviewers(id);
    const reviewerIds = reviewers.map(r => r.employee_id);
    const isPrivateTask = Boolean(currentTask.is_private);
    if (!requester.isSuperAdmin && !canAssigneeSetStatus(targetStatus, reviewerIds, { isPrivate: isPrivateTask })) {
      return res.status(403).json({
        success: false,
        message: 'Review approval required: send this task for review so the assigner, reviewer, or admin can approve it.'
      });
    }

    if (targetStatus === 'DONE') {
      await db.query('UPDATE task SET status = ?, reviewed_at = NULL WHERE task_id = ?', [targetStatus, id]);
    } else {
      await db.query(
        'UPDATE task SET status = ?, reviewed_by = NULL, reviewed_at = NULL WHERE task_id = ?',
        [targetStatus, id]
      );
    }

    // F. Notify reviewers AND assigned_by (plus project leader / admins if no specific reviewer) when sent for review.
    if (targetStatus === 'REVIEW') {
      try {
        const targetUserIds = new Set();
        const directReviewerEmpIds = normalizeEmployeeIds([...reviewerIds, currentTask.assigned_by]);
        if (directReviewerEmpIds.length > 0) {
          const [reviewerUsers] = await db.query(
            `SELECT employee_id, user_id FROM EMPLOYEE WHERE employee_id IN (?)`,
            [directReviewerEmpIds]
          );
          for (const ru of reviewerUsers) {
            if (ru.user_id) targetUserIds.add(ru.user_id);
          }
        }
        if (currentTask.project_id) {
          const [taskMeta] = await db.query(
            `SELECT p.project_leader_id, p.head_user_id,
                    e.user_id AS leader_user_id, m.user_id AS manager_user_id
             FROM task t
             LEFT JOIN project p ON p.project_id = t.project_id
             LEFT JOIN EMPLOYEE e ON e.employee_id = p.project_leader_id
             LEFT JOIN EMPLOYEE m ON m.employee_id = p.head_user_id
             WHERE t.task_id = ? LIMIT 1`,
            [id]
          );
          if (taskMeta[0]?.leader_user_id) {
            targetUserIds.add(taskMeta[0].leader_user_id);
          }
          if (taskMeta[0]?.manager_user_id) {
            targetUserIds.add(taskMeta[0].manager_user_id);
          }
        }
        if (reviewerIds.length === 0) {
          const [adminUsers] = await db.query(
            `SELECT u.user_id FROM USER u
             JOIN ROLE r ON u.role_id = r.role_id
             WHERE u.company_id = ? AND LOWER(r.name) IN ('super admin', 'admin')`,
            [currentTask.company_id || 1]
          );
          for (const au of adminUsers) {
            if (au.user_id) targetUserIds.add(au.user_id);
          }
        }
        for (const uid of targetUserIds) {
          await sendNotification({
            companyId: currentTask.company_id || 1,
            title: 'Task Sent for Review 🔎',
            message: `Task "${currentTask.title}" is waiting for your approval.`,
            type: 'TASK_REVIEW_REQUEST',
            referenceId: id,
            targetUserId: uid
          });
        }
      } catch (err) {
        console.warn('Review request notification failed:', err.message);
      }
    }

    return res.status(200).json({ success: true, message: `Task status changed to ${targetStatus}!` });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};

// 3C. TASK PRIORITY UPDATE KARNA (Only assigned employee or admin)
exports.updateTaskPriority = async (req, res) => {
  try {
    const { id } = req.params;
    const rawPriority = String(req.body?.priority || '').trim().toUpperCase();
    const allowedPriorities = new Set(['LOW', 'MEDIUM', 'HIGH', 'URGENT']);
    if (!allowedPriorities.has(rawPriority)) {
      return res.status(400).json({
        success: false,
        message: 'Invalid priority! Allowed: LOW, MEDIUM, HIGH, URGENT.'
      });
    }

    const [tasks] = await db.query('SELECT task_id, assigned_to FROM task WHERE task_id = ?', [id]);
    if (tasks.length === 0) {
      return res.status(404).json({ success: false, message: 'Task not found!' });
    }
    const currentTask = tasks[0];

    const requester = await resolveRequesterInfo(req);
    if (!requester.isSuperAdmin) {
      const [assigneeRows] = await db.query('SELECT employee_id FROM task_assignees WHERE task_id = ?', [id]);
      const assigneeIds = new Set(
        [currentTask.assigned_to, ...assigneeRows.map(r => r.employee_id)]
          .filter(e => e !== null && e !== undefined)
          .map(e => parseInt(e, 10))
      );
      if (!requester.employeeId || !assigneeIds.has(requester.employeeId)) {
        return res.status(403).json({
          success: false,
          message: 'Access Denied: Only the assigned employee or admin can change task priority!'
        });
      }
    }

    await db.query('UPDATE task SET priority = ? WHERE task_id = ?', [normalizeTaskPriority(rawPriority, 'Medium'), id]);
    return res.status(200).json({ success: true, message: `Task priority changed to ${rawPriority}!` });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};

// 4. TASK UPDATE KARNA (Title, Description, Multiple Assignees, Priority, Status, Hours)
exports.updateTask = async (req, res) => {
  try {
    const { id } = req.params;
    const { assigned_to, assignees, reviewers, project_id, title, description, priority, status, due_date, estimated_hours, subtasks } = req.body;

    // Fetch existing task
    const [existingTasks] = await db.query('SELECT task_id, assigned_to, assigned_by, status FROM task WHERE task_id = ?', [id]);
    if (existingTasks.length === 0) {
      return res.status(404).json({ success: false, message: 'Task not found!' });
    }
    const existing = existingTasks[0];

    // Resolve requester once for all checks
    const requester = await resolveRequesterInfo(req);

    // PERMISSION CHECK: Admin, users with tasks_edit permission, task assigner (assigned_by), or assigned employee can edit.
    if (!requester.isSuperAdmin) {
      let hasTasksEditPerm = false;
      try {
        const permReq = {
          user: {
            employeeId: requester.employeeId || null,
            role: requester.role || '',
          },
        };
        const perms = await effectivePermissions(permReq);
        hasTasksEditPerm = perms.tasks_edit === true;
      } catch (_) {}

      const isAssigner = Boolean(
        requester.employeeId &&
        existing.assigned_by &&
        Number(existing.assigned_by) === Number(requester.employeeId)
      );

      if (!hasTasksEditPerm && !isAssigner) {
        const [assigneeRows] = await db.query('SELECT employee_id FROM task_assignees WHERE task_id = ?', [id]);
        const assigneeIds = new Set(
          [existing.assigned_to, ...assigneeRows.map(r => r.employee_id)]
            .filter(e => e !== null && e !== undefined)
            .map(e => parseInt(e, 10))
        );
        if (!requester.employeeId || !assigneeIds.has(requester.employeeId)) {
          return res.status(403).json({
            success: false,
            message: 'Access Denied: Only the assigned employee, task assigner, or a manager with Edit Tasks permission can edit this task!'
          });
        }
      }
    }

    // Handle multiple assignees or single assigned_to
    let assigneeList = [];
    if (Array.isArray(assignees) && assignees.length > 0) {
      assigneeList = assignees.map(empId => parseInt(empId)).filter(empId => !isNaN(empId));
    } else if (assigned_to) {
      assigneeList = [parseInt(assigned_to)];
    }

    if (!title || assigneeList.length === 0) {
      return res.status(400).json({ success: false, message: 'At least 1 Assignee and Title are required!' });
    }

    // Effective reviewers (edit form always sends the full list).
    const reviewerList = reviewers === undefined
      ? (await fetchTaskReviewers(id)).map(r => r.employee_id)
      : normalizeEmployeeIds(reviewers);

    // Status change: already verified requester is assigned or admin.
    let targetStatus = existing.status;
    if (status) {
      const requestedStatus = normalizeStatus(status, existing.status);
      const isPrivateTask = Boolean(existing.is_private);
      if (!requester.isSuperAdmin && !canAssigneeSetStatus(requestedStatus, reviewerList, { isPrivate: isPrivateTask })) {
        return res.status(403).json({
          success: false,
          message: 'Review approval required: send this task for review so the assigner, reviewer, or admin can approve it.'
        });
      }
      targetStatus = requestedStatus;
    }

    const primaryAssignee = assigneeList[0];

    await db.query(
      `UPDATE task SET
        assigned_to = ?,
        project_id = ?,
        title = ?,
        description = ?,
        priority = COALESCE(?, priority),
        status = ?,
        due_date = ?,
        estimated_hours = COALESCE(?, estimated_hours)
      WHERE task_id = ?`,
      [
        primaryAssignee,
        project_id !== undefined ? project_id : null,
        title,
        description !== undefined ? description : '',
        priority ? normalizeTaskPriority(priority, 'Medium') : null,
        targetStatus,
        due_date !== undefined ? due_date : null,
        estimated_hours !== undefined ? estimated_hours : 0,
        id
      ]
    );

    // Sync task_assignees table
    await db.query('DELETE FROM task_assignees WHERE task_id = ?', [id]);
    for (const empId of assigneeList) {
      await db.query('INSERT IGNORE INTO task_assignees (task_id, employee_id) VALUES (?, ?)', [id, empId]);
    }

    // Sync task_reviewers table when the form provides the list
    if (reviewers !== undefined) {
      try {
        await db.query('DELETE FROM task_reviewers WHERE task_id = ?', [id]);
        for (const empId of reviewerList) {
          await db.query('INSERT IGNORE INTO task_reviewers (task_id, employee_id) VALUES (?, ?)', [id, empId]);
        }
      } catch (err) {
        console.warn('Could not sync task reviewers:', err.message);
      }
    }

    // Sync task_subtask table when subtasks list is provided
    if (Array.isArray(subtasks)) {
      const [existingSubs] = await db.query(
        'SELECT title, is_completed FROM task_subtask WHERE task_id = ?',
        [id]
      );
      const completedMap = new Map(
        existingSubs.map(s => [String(s.title || '').trim(), s.is_completed ? 1 : 0])
      );
      await db.query('DELETE FROM task_subtask WHERE task_id = ?', [id]);
      for (const st of subtasks) {
        const clean = String(st || '').trim();
        if (clean) {
          const wasDone = completedMap.get(clean) || 0;
          await db.query(
            'INSERT INTO task_subtask (task_id, title, is_completed) VALUES (?, ?, ?)',
            [id, clean, wasDone]
          );
        }
      }
    }

    return res.status(200).json({ success: true, message: 'Task updated successfully!' });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};

// 4B. REVIEW APPROVAL - a chosen reviewer, assigned_by, or admin may complete a REVIEW task.
exports.approveTask = async (req, res) => {
  try {
    const { id } = req.params;
    const [tasks] = await db.query(
      `SELECT t.task_id, t.assigned_to, t.assigned_by, t.company_id, t.title, t.status, t.project_id,
              p.project_leader_id, p.head_user_id
       FROM task t
       LEFT JOIN project p ON p.project_id = t.project_id
       WHERE t.task_id = ?`,
      [id]
    );
    if (tasks.length === 0) {
      return res.status(404).json({ success: false, message: 'Task not found!' });
    }
    const task = tasks[0];
    const reviewers = await fetchTaskReviewers(id);
    const requester = await resolveRequesterInfo(req);

    if (!canApproveTask({
      isSuperAdmin: requester.isSuperAdmin,
      employeeId: requester.employeeId,
      reviewerIds: reviewers.map(r => r.employee_id),
      assignedBy: task.assigned_by,
      projectLeaderId: task.project_id ? task.project_leader_id : null,
      projectManagerId: task.project_id ? task.head_user_id : null,
      currentStatus: task.status,
    })) {
      const status = normalizeStatus(task.status, '');
      return res.status(403).json({
        success: false,
        message: status === 'REVIEW'
          ? 'Access Denied: Only a chosen reviewer, task assigner, or admin can approve this task!'
          : 'This task is not waiting for review!'
      });
    }

    await db.query(
      `UPDATE task SET status = 'DONE', reviewed_by = ?, reviewed_at = NOW() WHERE task_id = ?`,
      [requester.employeeId || requester.userId || null, id]
    );

    // Clear unread review notifications for this task so the review dot disappears.
    try {
      await db.query(
        `UPDATE NOTIFICATION SET is_read = 1
         WHERE reference_id = ? AND type IN ('TASK_REVIEW_REQUEST', 'TASK_REVIEW_ASSIGNED')`,
        [id]
      );
    } catch (err) {
      console.warn('Could not clear review notifications:', err.message);
    }

    // Inform assignees that their work was approved.
    try {
      const assigneeIds = normalizeEmployeeIds([task.assigned_to]);
      if (assigneeIds.length > 0) {
        const [empUsers] = await db.query(
          `SELECT employee_id, user_id FROM EMPLOYEE WHERE employee_id IN (?)`,
          [assigneeIds]
        );
        for (const eu of empUsers) {
          if (eu.user_id) {
            await sendNotification({
              companyId: task.company_id || 1,
              title: 'Task Approved ✅',
              message: `Task "${task.title}" was approved and marked complete.`,
              type: 'TASK_APPROVED',
              referenceId: task.task_id,
              targetUserId: eu.user_id
            });
          }
        }
      }
    } catch (err) {
      console.warn('Task approval notification failed:', err.message);
    }

    return res.status(200).json({ success: true, message: 'Task approved and marked complete!' });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};

// 4C. RETURN A TASK FOR REVISION (reviewer or assigned_by sends it back to the assignee)
exports.rejectTaskReview = async (req, res) => {
  try {
    const { id } = req.params;
    const [tasks] = await db.query(
      `SELECT t.task_id, t.assigned_to, t.assigned_by, t.company_id, t.title, t.status, t.project_id,
              p.project_leader_id, p.head_user_id
       FROM task t
       LEFT JOIN project p ON p.project_id = t.project_id
       WHERE t.task_id = ?`,
      [id]
    );
    if (tasks.length === 0) {
      return res.status(404).json({ success: false, message: 'Task not found!' });
    }
    const task = tasks[0];
    const reviewers = await fetchTaskReviewers(id);
    const requester = await resolveRequesterInfo(req);

    if (!canApproveTask({
      isSuperAdmin: requester.isSuperAdmin,
      employeeId: requester.employeeId,
      reviewerIds: reviewers.map(r => r.employee_id),
      assignedBy: task.assigned_by,
      projectLeaderId: task.project_id ? task.project_leader_id : null,
      projectManagerId: task.project_id ? task.head_user_id : null,
      currentStatus: task.status,
    })) {
      return res.status(403).json({
        success: false,
        message: 'Only a chosen reviewer, task assigner, or admin can return this task for revision!'
      });
    }

    await db.query(
      `UPDATE task SET status = 'IN_PROGRESS', reviewed_by = NULL, reviewed_at = NULL WHERE task_id = ?`,
      [id]
    );

    // Clear unread review notifications for this task so the review dot disappears.
    try {
      await db.query(
        `UPDATE NOTIFICATION SET is_read = 1
         WHERE reference_id = ? AND type IN ('TASK_REVIEW_REQUEST', 'TASK_REVIEW_ASSIGNED')`,
        [id]
      );
    } catch (err) {
      console.warn('Could not clear review notifications:', err.message);
    }

    return res.status(200).json({ success: true, message: 'Task returned for revision.' });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};

// 5. TASK DEACTIVATE / REACTIVATE (replaces permanent delete)
exports.deleteTask = async (req, res) => {
  try {
    const { id } = req.params;
    try { await db.query('ALTER TABLE task ADD COLUMN is_active TINYINT(1) NOT NULL DEFAULT 1'); } catch (_) {}

    const [rows] = await db.query('SELECT is_active FROM task WHERE task_id = ?', [id]);
    if (rows.length === 0) {
      return res.status(404).json({ success: false, message: 'Task not found!' });
    }
    const currentlyActive = rows[0].is_active === undefined || rows[0].is_active === null || Number(rows[0].is_active) === 1;
    const nextActive = (req.body && req.body.is_active !== undefined)
      ? (req.body.is_active ? 1 : 0)
      : (currentlyActive ? 0 : 1);

    await db.query('UPDATE task SET is_active = ? WHERE task_id = ?', [nextActive, id]);

    return res.status(200).json({
      success: true,
      is_active: nextActive,
      message: nextActive === 1 ? 'Task reactivated successfully!' : 'Task deactivated successfully!',
    });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};


  // 6. TASK FILE UPLOAD (Assigned Employee / Reviewer / Admin)
  exports.uploadTaskAttachment = async (req, res) => {
    try {
      const { id } = req.params;
      if (!req.file) {
        return res.status(400).json({ success: false, message: 'Please select a file to upload.' });
      }
      const companyId = resolveCompanyId(req) || 1;
      const requester = await resolveRequesterInfo(req);

      const [result] = await db.query(
        `INSERT INTO task_attachments (company_id, task_id, uploaded_by, file_name, mime_type, file_size, file_data)
         VALUES (?, ?, ?, ?, ?, ?, ?)`,
        [
          companyId,
          id,
          requester.employeeId || null,
          req.file.originalname,
          req.file.mimetype || 'application/octet-stream',
          req.file.size || 0,
          req.file.buffer,
        ]
      );

      return res.status(201).json({
        success: true,
        message: 'File uploaded to task!',
        attachment_id: result.insertId,
      });
    } catch (error) {
      return res.status(500).json({ success: false, message: error.message });
    }
  };

  // 7. TASK FILE DOWNLOAD / PREVIEW
  exports.downloadTaskAttachment = async (req, res) => {
    try {
      const { id, attachmentId } = req.params;
      const [rows] = await db.query(
        `SELECT file_name, mime_type, file_data FROM task_attachments WHERE attachment_id = ? AND task_id = ? LIMIT 1`,
        [attachmentId, id]
      );
      if (rows.length === 0) {
        return res.status(404).json({ success: false, message: 'File not found.' });
      }
      const file = rows[0];
      res.setHeader('Content-Type', file.mime_type || 'application/octet-stream');
      res.setHeader('Content-Disposition', `attachment; filename="${encodeURIComponent(file.file_name)}"`);
      return res.send(file.file_data);
    } catch (error) {
      return res.status(500).json({ success: false, message: error.message });
    }
  };

  // 8. TASK FILE DELETE
  exports.deleteTaskAttachment = async (req, res) => {
    try {
      const { id, attachmentId } = req.params;
      const [taskRows] = await db.query('SELECT status FROM task WHERE task_id = ? LIMIT 1', [id]);
      if (taskRows.length > 0 && String(taskRows[0].status || '').toUpperCase() === 'DONE') {
        return res.status(400).json({
          success: false,
          message: 'Attachments cannot be removed after the task is marked DONE.',
        });
      }
      await db.query('DELETE FROM task_attachments WHERE attachment_id = ? AND task_id = ?', [attachmentId, id]);
      return res.status(200).json({ success: true, message: 'Attachment deleted.' });
    } catch (error) {
      return res.status(500).json({ success: false, message: error.message });
    }
  };

