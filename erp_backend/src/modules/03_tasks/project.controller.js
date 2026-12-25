const db = require('../../config/db');
const { resolveCompanyId, resolveRequesterInfo } = require('../../utils/tenant');
const { sendEmail } = require('../../utils/email_service');


// Notification table check and send helper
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
    console.warn('Notification send failed:', err.message);
  }
};

// Normalize project status to match MySQL ENUM('Active', 'Planning', 'Completed', 'On Hold', 'Archived')
function normalizeProjectStatus(raw, fallback = 'Active') {
  if (raw === undefined || raw === null || String(raw).trim() === '') return fallback;
  const key = String(raw).trim().toUpperCase().replace(/[\s_-]+/g, '_');
  switch (key) {
    case 'ACTIVE':
      return 'Active';
    case 'PLANNING':
      return 'Planning';
    case 'ON_HOLD':
    case 'ONHOLD':
      return 'On Hold';
    case 'COMPLETED':
    case 'COMPLETE':
    case 'DONE':
      return 'Completed';
    case 'ARCHIVED':
      return 'Archived';
    default:
      return fallback;
  }
}
function normalizeProjectPriority(raw, fallback = 'Medium') {
  const key = String(raw || '').trim().toUpperCase();
  if (key === 'LOW') return 'Low';
  if (key === 'HIGH') return 'High';
  if (key === 'URGENT' || key === 'CRITICAL') return 'Urgent';
  if (key === 'MEDIUM' || key === 'NORMAL') return 'Medium';
  return fallback;
}

async function grantProjectLeaderTaskPermission(employeeId) {
  if (!employeeId) return;
  try {
    await db.query(
      `INSERT INTO EMPLOYEE_PERMISSION (employee_id, permission_key, is_granted)
       VALUES (?, 'tasks_create_assign', 1)
       ON DUPLICATE KEY UPDATE is_granted = 1`,
      [employeeId]
    );
  } catch (err) {
    console.warn('Could not grant tasks_create_assign to project leader:', err.message);
  }
}

// 1. NAYA PROJECT CREATE KARNA (Leader & Team ke sath)
exports.createProject = async (req, res) => {
  try {
    const {
      project_code,
      project_name,
      client_name,
      description,
      department_id,
      head_user_id,
      project_leader_id,
      priority,
      status,
      start_date,
      target_end_date,
      member_ids // Array of employee_ids [1, 2, 3]
    } = req.body;

    const normalizedCode = project_code ? String(project_code).trim().toUpperCase() : '';
    const normalizedName = project_name ? String(project_name).trim() : '';

    if (!normalizedCode || !normalizedName) {
      return res.status(400).json({ success: false, message: 'Project Code and Name are required!' });
    }

    const companyId = resolveCompanyId(req) || req.body.company_id || 1;

    // Check if project_code already exists for this company
    const [existing] = await db.query(
      `SELECT project_id FROM project WHERE company_id = ? AND project_code = ? LIMIT 1`,
      [companyId, normalizedCode]
    );
    if (existing.length > 0) {
      return res.status(409).json({
        success: false,
        message: `Project code "${normalizedCode}" already exists for your company. Please choose a different project code.`
      });
    }

    const initialStatus = normalizeProjectStatus(status, 'Active');

    // A. Project table mein entry daali
    const [result] = await db.query(
      `INSERT INTO project (
        company_id, project_code, project_name, client_name, description,
        department_id, head_user_id, project_leader_id,
        priority, start_date, target_end_date, status
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      [
        companyId,
        normalizedCode,
        normalizedName,
        client_name || null,
        description || null,
        department_id || null,
        head_user_id || null,
        project_leader_id || null,
        normalizeProjectPriority(priority, 'Medium'),
        start_date || null,
        target_end_date || null,
        initialStatus
      ]
    );

    const projectId = result.insertId;

    // B. Agar Team Members select kiye hain toh unhe project_member mein add kiya
    if (Array.isArray(member_ids) && member_ids.length > 0) {
      for (const empId of member_ids) {
        await db.query(
          `INSERT IGNORE INTO project_member (project_id, employee_id, role_in_project) VALUES (?, ?, 'Member')`,
          [projectId, empId]
        );
      }
    }

    // C. Agar project manager / leader select kiya hai toh project_member mein add kiya & Create & Assign Tasks permission di
    if (project_leader_id) {
      await db.query(
        `INSERT INTO project_member (project_id, employee_id, role_in_project) VALUES (?, ?, 'Team Leader')
         ON DUPLICATE KEY UPDATE role_in_project = 'Team Leader'`,
        [projectId, project_leader_id]
      );
      await grantProjectLeaderTaskPermission(project_leader_id);
    }
    if (head_user_id) {
      await db.query(
        `INSERT INTO project_member (project_id, employee_id, role_in_project) VALUES (?, ?, 'Project Manager')
         ON DUPLICATE KEY UPDATE role_in_project = 'Project Manager'`,
        [projectId, head_user_id]
      );
      await grantProjectLeaderTaskPermission(head_user_id);
    }

    // D. Notification bhejna (Project Manager, Leader & Members ko)
    try {
           const notifiedUserIds = new Set();
           const notifiedEmails = new Set();
           const allEmpIds = [...(member_ids || [])];
           if (project_leader_id) allEmpIds.push(project_leader_id);
           if (head_user_id) allEmpIds.push(head_user_id);

           if (allEmpIds.length > 0) {
             const [empUsers] = await db.query(
               `SELECT employee_id, user_id, email, full_name FROM EMPLOYEE WHERE employee_id IN (?)`,
               [allEmpIds]
             );
             for (const eu of empUsers) {
               const isManager = head_user_id && eu.employee_id === Number(head_user_id);
               const isLeader = project_leader_id && eu.employee_id === Number(project_leader_id);
               const roleLabel = isManager ? 'Project Manager' : (isLeader ? 'Project Leader' : 'Team Member');

               if (eu.user_id && !notifiedUserIds.has(eu.user_id)) {
                 notifiedUserIds.add(eu.user_id);
                 await sendNotification({
                   companyId: companyId,
                   title: isManager
                     ? 'New Project Assigned as Manager 🚀'
                     : (isLeader ? 'New Project Assigned as Leader 🚀' : 'Added to Project 🚀'),
                   message: `You have been assigned to project "${project_name}" (${project_code}) as ${roleLabel}.`,
                   type: 'PROJECT_ASSIGNED',
                   referenceId: projectId,
                   targetUserId: eu.user_id
                 });
               }

               if (eu.email && !notifiedEmails.has(eu.email.toLowerCase())) {
                 notifiedEmails.add(eu.email.toLowerCase());
                 sendEmail({
                   to: eu.email,
                   subject: `ERP - Assigned to Project: ${project_name}`,
                   text: `Hi ${eu.full_name || 'Employee'}, you have been assigned to project "${project_name}" (${project_code}) as ${roleLabel}.`,
                   html: `
                     <div style="font-family: Arial, sans-serif; padding: 16px;">
                       <h2>New Project Assigned 🚀</h2>
                       <p>Hi ${eu.full_name || 'Employee'},</p>
                       <p>You have been assigned to project <b>${project_name}</b> (${project_code}) as <b>${roleLabel}</b>.</p>
                     </div>
                   `,
                 }).catch(() => {});
               }
             }
           }
    } catch (notifErr) {
      console.warn('Project notification error:', notifErr.message);
    }

    return res.status(201).json({
      success: true,
      message: 'Project created successfully with Team Leader and Members!',
      project_id: projectId
    });
  } catch (error) {
    if (error.code === 'ER_DUP_ENTRY') {
      return res.status(409).json({
        success: false,
        message: 'Project code already exists for your company. Please choose a different project code.'
      });
    }
    return res.status(500).json({ success: false, message: error.message });
  }
};
exports.getProjects = async (req, res) => {
  try {
    const { employee_id, user_id, role } = req.query;
    const normalizedRole = String(role || req.user?.role || req.user?.role_name || '')
      .trim()
      .toLowerCase();
    // Accept Admin / ADMIN / Super Admin consistently with permissions.js.
    const isSuperAdmin = normalizedRole.includes('admin');

    // Agar role ya employee_id ya user_id explicitly bheja hai tabhi filtering karenge
    const isFilteringRequested = Boolean(role || employee_id || user_id);

    let empId = employee_id ? parseInt(employee_id, 10) : (req.user?.employeeId || null);

    // Agar employee_id nahi mila par user_id mila hai, toh employee dhundo
    if (isFilteringRequested && !isSuperAdmin && !empId && (user_id || req.user?.id || req.user?.userId)) {
      const uId = user_id || req.user?.id || req.user?.userId;
      try {
        const [empRows] = await db.query(
          'SELECT employee_id FROM employee WHERE user_id = ? LIMIT 1',
          [uId]
        );
        if (empRows.length > 0) {
          empId = empRows[0].employee_id;
        }
      } catch (err) {
        console.warn('Error finding employee by user_id in getProjects:', err.message);
      }
    }

    let query = `
      SELECT
        p.*,
        leader.full_name as leader_name,
        head.full_name as head_name,
        dept.name as department_name,
        (SELECT COUNT(*) FROM project_member pm WHERE pm.project_id = p.project_id) as total_members,
        (SELECT COUNT(*) FROM task t WHERE t.project_id = p.project_id) as total_tasks,
        (SELECT COUNT(*) FROM task t WHERE t.project_id = p.project_id AND t.status = 'DONE') as completed_tasks
      FROM project p
      LEFT JOIN employee leader ON p.project_leader_id = leader.employee_id
      LEFT JOIN employee head ON p.head_user_id = head.employee_id
      LEFT JOIN department dept ON p.department_id = dept.department_id
    `;

    const companyId = resolveCompanyId(req);
    const whereConditions = [];
    const params = [];

    const includeInactive = req.query.include_inactive === '1' || req.query.include_inactive === 'true';
    try { await db.query('ALTER TABLE project ADD COLUMN is_active TINYINT(1) NOT NULL DEFAULT 1'); } catch (_) {}

    if (companyId) {
      whereConditions.push('(p.company_id = ? OR dept.company_id = ?)');
      params.push(companyId, companyId);
      if (!includeInactive) {
        whereConditions.push('COALESCE(p.is_active, 1) = 1');
      }
    } else {
      whereConditions.push('1 = 0');
    }

    // Agar filtering requested hai aur non-super-admin employee hai
    if (isFilteringRequested && !isSuperAdmin) {
      if (empId) {
        whereConditions.push(`(
            p.project_leader_id = ?
            OR p.head_user_id = ?
            OR EXISTS (SELECT 1 FROM project_member pm WHERE pm.project_id = p.project_id AND pm.employee_id = ?)
            OR EXISTS (
              SELECT 1 FROM task t
              LEFT JOIN task_assignees ta ON t.task_id = ta.task_id
              WHERE t.project_id = p.project_id AND (t.assigned_to = ? OR ta.employee_id = ?)
            )
          )`);
        params.push(empId, empId, empId, empId, empId);
      } else {
        // Non-admin employee jiska koi employee record linked nahi hai
        whereConditions.push('1 = 0');
      }
    }

    if (whereConditions.length > 0) {
      query += ` WHERE ${whereConditions.join(' AND ')} `;
    }

    query += ` ORDER BY p.project_id DESC`;

    const [projects] = await db.query(query, params);
    return res.status(200).json({ success: true, data: projects });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};

// 3. EK PROJECT KA PURA DATA (Tasks, Subtasks, Team, Timesheets, Materials)
exports.getProjectDetails = async (req, res) => {
  try {
    const { id } = req.params;
    const { employee_id, user_id, role } = req.query;
    const userRole = role || req.user?.role || req.user?.role_name;
    const isSuperAdmin = userRole === 'Super Admin' || userRole === 'admin';

    let empId = employee_id ? parseInt(employee_id, 10) : (req.user?.employeeId || null);
    if (!empId && (user_id || req.user?.id || req.user?.userId)) {
      const uId = user_id || req.user?.id || req.user?.userId;
      try {
        const [empRows] = await db.query(
          'SELECT employee_id FROM employee WHERE user_id = ? LIMIT 1',
          [uId]
        );
        if (empRows.length > 0) empId = empRows[0].employee_id;
      } catch (_) {}
    }

    // A. Project Info
    const [prj] = await db.query(`
      SELECT p.*, leader.full_name as leader_name, head.full_name as head_name, dept.name as department_name
      FROM project p
      LEFT JOIN employee leader ON p.project_leader_id = leader.employee_id
      LEFT JOIN employee head ON p.head_user_id = head.employee_id
      LEFT JOIN department dept ON p.department_id = dept.department_id
      WHERE p.project_id = ?
    `, [id]);

    if (prj.length === 0) {
      return res.status(404).json({ success: false, message: 'Project not found!' });
    }

    // B. Team Members
    const [members] = await db.query(`
      SELECT pm.id, pm.role_in_project, pm.assigned_at, e.employee_id, e.full_name, e.emp_code
      FROM project_member pm
      JOIN employee e ON pm.employee_id = e.employee_id
      WHERE pm.project_id = ?
    `, [id]);

    // C. Tasks aur unke Subtasks: All project tasks are visible to all project members (including self-assigned tasks)
    const [tasks] = await db.query(`
      SELECT t.*, DATE_FORMAT(t.due_date, '%Y-%m-%d') AS due_date, e.full_name as assigned_worker, e.emp_code
      FROM task t
      LEFT JOIN employee e ON t.assigned_to = e.employee_id
      WHERE t.project_id = ?
      ORDER BY t.task_id DESC
    `, [id]);

    // Har task ke subtasks aur assignees attach karna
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
    }

    // D. Timesheets (Kisne kitne ghante kaam kiya)
    const [timesheets] = await db.query(`
      SELECT ts.*, e.full_name as worker_name, t.title as task_title
      FROM project_timesheet ts
      JOIN employee e ON ts.employee_id = e.employee_id
      LEFT JOIN task t ON ts.task_id = t.task_id
      WHERE ts.project_id = ?
      ORDER BY ts.log_date DESC
    `, [id]);

    // E. Materials Required & Used
    const [materials] = await db.query(`
      SELECT * FROM project_material WHERE project_id = ? ORDER BY material_id DESC
    `, [id]);

    return res.status(200).json({
      success: true,
      data: {
        project: prj[0],
        members,
        tasks,
        timesheets,
        materials
      }
    });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};

// 4. US PROJECT KE ANDAR TASK + SUBTASKS CREATE KARNA
exports.createProjectTask = async (req, res) => {
  try {
    const { id } = req.params; // project_id
    const { title, description, assigned_to, priority, due_date, estimated_hours, subtasks } = req.body;

    if (!title || !assigned_to) {
      return res.status(400).json({ success: false, message: 'Task title and assignee are required!' });
    }

    const [taskRes] = await db.query(`
      INSERT INTO task (project_id, assigned_to, title, description, priority, status, due_date, estimated_hours)
      VALUES (?, ?, ?, ?, ?, 'TODO', ?, ?)
    `, [id, assigned_to, title, description || '',normalizeProjectPriority(priority, 'Medium'), due_date || null, estimated_hours || 0]);

    const taskId = taskRes.insertId;

    // Subtasks insert karna agar diye gaye hain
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

    try {
      const [projRows] = await db.query(
        'SELECT project_name FROM PROJECT WHERE project_id = ? LIMIT 1',
        [id]
      );
      const projectName = projRows.length > 0 ? projRows[0].project_name : '';
      const [empRows] = await db.query(
        'SELECT email, full_name FROM EMPLOYEE WHERE employee_id = ? LIMIT 1',
        [assigned_to]
      );
      if (empRows.length > 0 && empRows[0].email) {
        sendEmail({
          to: empRows[0].email,
          subject: projectName
            ? `ERP - New Task Assigned: ${title} (${projectName})`
            : `ERP - New Task Assigned: ${title}`,
          text: `Hi ${empRows[0].full_name || 'Employee'}, ${projectName ? `Project: ${projectName} | ` : ''}Task: "${title}" (Priority: ${priority || 'MEDIUM'}${due_date ? ', Due: ' + due_date : ''}).`,
          html: `
            <div style="font-family: Arial, sans-serif; padding: 16px;">
              <h2>New Task Assigned 📋</h2>
              <p>Hi ${empRows[0].full_name || 'Employee'},</p>
              ${projectName ? `<p><b>Project:</b> ${projectName}</p>` : ''}
              <p><b>Task:</b> ${title}</p>
              <p><b>Priority:</b> ${priority || 'MEDIUM'}${due_date ? ` &nbsp;|&nbsp; <b>Due Date:</b> ${due_date}` : ''}</p>
            </div>
          `,
        }).catch(() => {});
      }
    } catch (_) {}

    return res.status(201).json({
      success: true,
      message: 'Project task created with subtasks checklist!',
      task_id: taskId
    });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};

// 5. SUBTASK TICK/UNTICK KARNA (Checklist Toggle)
// STRICT REQUIREMENT: Only assigned employee(s) of the parent task OR Super Admin can toggle checklist items!
exports.toggleSubtask = async (req, res) => {
  try {
    const { subtaskId } = req.params;
    const { is_completed } = req.body; // true ya false (1 ya 0)

    // 1. Fetch subtask and its parent task
    const [subRows] = await db.query(
      `SELECT st.subtask_id, st.task_id, t.assigned_to
       FROM task_subtask st
       JOIN task t ON st.task_id = t.task_id
       WHERE st.subtask_id = ?`,
      [subtaskId]
    );

    if (subRows.length === 0) {
      return res.status(404).json({ success: false, message: 'Subtask not found!' });
    }

    const { task_id, assigned_to } = subRows[0];

    // 2. Resolve requester info
    const requester = await resolveRequesterInfo(req);

    // 3. Enforce permission: ONLY assigned employee OR admin can toggle checklist item
    if (!requester.isSuperAdmin) {
      const [assigneeRows] = await db.query(
        'SELECT employee_id FROM task_assignees WHERE task_id = ?',
        [task_id]
      );
      const assigneeIds = new Set(
        [assigned_to, ...assigneeRows.map(r => r.employee_id)]
          .filter(e => e !== null && e !== undefined)
          .map(e => parseInt(e, 10))
      );

      if (!requester.employeeId || !assigneeIds.has(requester.employeeId)) {
        return res.status(403).json({
          success: false,
          message: 'Access Denied: Only the assigned employee or admin can update checklist items!'
        });
      }
    }

    await db.query(
      `UPDATE task_subtask SET is_completed = ? WHERE subtask_id = ?`,
      [is_completed ? 1 : 0, subtaskId]
    );

    return res.status(200).json({ success: true, message: 'Subtask status updated!' });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};

// 5B. NAYA SUBTASK DIRECTLY ADD KARNA (Task ke andar)
// STRICT REQUIREMENT: Only assigned employee(s) of the parent task OR Super Admin can add checklist items!
exports.addSubtask = async (req, res) => {
  try {
    const { taskId } = req.params;
    const { title } = req.body;

    if (!title || !title.trim()) {
      return res.status(400).json({ success: false, message: 'Subtask title is required!' });
    }

    const requester = await resolveRequesterInfo(req);
    if (!requester.isSuperAdmin) {
      const [tRows] = await db.query('SELECT task_id, assigned_to FROM task WHERE task_id = ?', [taskId]);
      if (tRows.length > 0) {
        const [aRows] = await db.query('SELECT employee_id FROM task_assignees WHERE task_id = ?', [taskId]);
        const assigneeIds = new Set(
          [tRows[0].assigned_to, ...aRows.map(r => r.employee_id)]
            .filter(e => e !== null && e !== undefined)
            .map(e => parseInt(e, 10))
        );

        if (!requester.employeeId || !assigneeIds.has(requester.employeeId)) {
          return res.status(403).json({
            success: false,
            message: 'Access Denied: Only the assigned employee or admin can add checklist items!'
          });
        }
      }
    }

    const [result] = await db.query(
      `INSERT INTO task_subtask (task_id, title, is_completed) VALUES (?, ?, 0)`,
      [taskId, title.trim()]
    );

    return res.status(201).json({
      success: true,
      message: 'Subtask added successfully!',
      subtask_id: result.insertId
    });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};

// 6. TIMESHEET LOG KARNA (Hours spent)
// STRICT REQUIREMENT: Only assigned employee(s) of the task OR Super Admin can log time on a task!
exports.logTimesheet = async (req, res) => {
  try {
    const { id } = req.params; // project_id
    const { task_id, employee_id, log_date, hours_spent, description } = req.body;

    if (!employee_id || !hours_spent) {
      return res.status(400).json({ success: false, message: 'Worker and logged hours are required!' });
    }

    const requester = await resolveRequesterInfo(req);

    // If task_id is provided, enforce that only assigned employee or admin can log time
    if (task_id && !requester.isSuperAdmin) {
      const [tRows] = await db.query('SELECT task_id, assigned_to FROM task WHERE task_id = ?', [task_id]);
      if (tRows.length > 0) {
        const [aRows] = await db.query('SELECT employee_id FROM task_assignees WHERE task_id = ?', [task_id]);
        const assigneeIds = new Set(
          [tRows[0].assigned_to, ...aRows.map(r => r.employee_id)]
            .filter(e => e !== null && e !== undefined)
            .map(e => parseInt(e, 10))
        );

        if (!requester.employeeId || !assigneeIds.has(requester.employeeId)) {
          return res.status(403).json({
            success: false,
            message: 'Access Denied: Only the assigned employee or admin can log time on this task!'
          });
        }
      }
    }

    await db.query(`
      INSERT INTO project_timesheet (project_id, task_id, employee_id, log_date, hours_spent, description)
      VALUES (?, ?, ?, ?, ?, ?)
    `, [id, task_id || null, employee_id, log_date || new Date(), hours_spent, description || '']);

    // Agar task_id diya hai toh task ke actual_hours mein bhi add kiya
    if (task_id) {
      await db.query(`
        UPDATE task SET actual_hours = actual_hours + ? WHERE task_id = ?
      `, [hours_spent, task_id]);
    }

    return res.status(201).json({ success: true, message: 'Timesheet logged successfully!' });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};

// 7. PROJECT MATERIAL ADD KARNA
exports.addProjectMaterial = async (req, res) => {
  try {
    const { id } = req.params; // project_id
    const { material_name, unit, quantity_required, cost_per_unit } = req.body;

    if (!material_name || !quantity_required) {
      return res.status(400).json({ success: false, message: 'Material name and quantity are required!' });
    }

    await db.query(`
      INSERT INTO project_material (project_id, material_name, unit, quantity_required, quantity_used, cost_per_unit, status)
      VALUES (?, ?, ?, ?, 0.00, ?, 'Required')
    `, [id, material_name, unit || 'PCS', quantity_required, cost_per_unit || 0.00]);

    return res.status(201).json({ success: true, message: 'Material added to project requirements!' });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};
// 8. PROJECT UPDATE KARNA (Edit details & team)
exports.updateProject = async (req, res) => {
  try {
    const { id } = req.params;
    const {
      project_code,
      project_name,
      client_name,
      description,
      department_id,
      head_user_id,
      project_leader_id,
      priority,
      status,
      start_date,
      target_end_date,
      member_ids
    } = req.body;

    // A. Project details update ki
    await db.query(
      `UPDATE project SET
        project_code = COALESCE(?, project_code),
        project_name = COALESCE(?, project_name),
        client_name = ?,
        description = ?,
        department_id = ?,
        head_user_id = ?,
        project_leader_id = ?,
        priority = COALESCE(?, priority),
        status = COALESCE(?, status),
        start_date = ?,
        target_end_date = ?
      WHERE project_id = ?`,
      [
        project_code ? String(project_code).trim().toUpperCase() : null,
        project_name ? String(project_name).trim() : null,
        client_name !== undefined ? client_name : null,
        description !== undefined ? description : null,
        department_id !== undefined ? department_id : null,
        head_user_id !== undefined ? head_user_id : null,
        project_leader_id !== undefined ? project_leader_id : null,
        priority ? normalizeProjectPriority(priority, 'Medium') : null,
        status ? normalizeProjectStatus(status, null) : null,
        start_date ? String(start_date).split('T')[0] : null,
        target_end_date ? String(target_end_date).split('T')[0] : null,
        id
      ]
    );

    // B. Agar Team Members ki list aayi hai toh use project_member table mein sync kiya
    if (Array.isArray(member_ids)) {
      // Purane members hataye
      await db.query(`DELETE FROM project_member WHERE project_id = ?`, [id]);

      // Naye members jode
      for (const empId of member_ids) {
        if (empId) {
          await db.query(
            `INSERT IGNORE INTO project_member (project_id, employee_id, role_in_project) VALUES (?, ?, 'Member')`,
            [id, empId]
          );
        }
      }

      // Leader aur Manager ko bhi team member mein respective roles ke sath ensure kiya
      if (project_leader_id) {
        await db.query(
          `INSERT INTO project_member (project_id, employee_id, role_in_project) VALUES (?, ?, 'Team Leader')
           ON DUPLICATE KEY UPDATE role_in_project = 'Team Leader'`,
          [id, project_leader_id]
        );
      }
      if (head_user_id) {
        await db.query(
          `INSERT INTO project_member (project_id, employee_id, role_in_project) VALUES (?, ?, 'Project Manager')
           ON DUPLICATE KEY UPDATE role_in_project = 'Project Manager'`,
          [id, head_user_id]
        );
      }
    }

    if (project_leader_id) {
      await grantProjectLeaderTaskPermission(project_leader_id);
    }
    if (head_user_id) {
      await grantProjectLeaderTaskPermission(head_user_id);
    }

    return res.status(200).json({ success: true, message: 'Project updated successfully!' });
  } catch (error) {
    if (error.code === 'ER_DUP_ENTRY') {
      return res.status(409).json({
        success: false,
        message: 'Project code already exists for your company. Please choose a different project code.'
      });
    }
    return res.status(500).json({ success: false, message: error.message });
  }
};
// 9. PROJECT DEACTIVATE / REACTIVATE (replaces permanent delete)
exports.deleteProject = async (req, res) => {
  try {
    const { id } = req.params;
    try { await db.query('ALTER TABLE project ADD COLUMN is_active TINYINT(1) NOT NULL DEFAULT 1'); } catch (_) {}
    try { await db.query('ALTER TABLE task ADD COLUMN is_active TINYINT(1) NOT NULL DEFAULT 1'); } catch (_) {}

    const [rows] = await db.query('SELECT is_active FROM project WHERE project_id = ?', [id]);
    if (rows.length === 0) {
      return res.status(404).json({ success: false, message: 'Project not found!' });
    }
    const currentlyActive = rows[0].is_active === undefined || rows[0].is_active === null || Number(rows[0].is_active) === 1;
    const nextActive = (req.body && req.body.is_active !== undefined)
      ? (req.body.is_active ? 1 : 0)
      : (currentlyActive ? 0 : 1);

    await db.query('UPDATE project SET is_active = ? WHERE project_id = ?', [nextActive, id]);
    await db.query('UPDATE task SET is_active = ? WHERE project_id = ?', [nextActive, id]);

    return res.status(200).json({
      success: true,
      is_active: nextActive,
      message: nextActive === 1 ? 'Project reactivated successfully!' : 'Project deactivated successfully!',
    });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};
// 10. SUBTASK DELETE KARNA
// STRICT REQUIREMENT: Only assigned employee(s) of the parent task OR Super Admin can delete checklist items!
exports.deleteSubtask = async (req, res) => {
  try {
    const { subtaskId } = req.params;

    // 1. Fetch subtask and its parent task
    const [subRows] = await db.query(
      `SELECT st.subtask_id, st.task_id, t.assigned_to
       FROM task_subtask st
       JOIN task t ON st.task_id = t.task_id
       WHERE st.subtask_id = ?`,
      [subtaskId]
    );

    if (subRows.length === 0) {
      return res.status(404).json({ success: false, message: 'Subtask not found!' });
    }

    const { task_id, assigned_to } = subRows[0];
    const requester = await resolveRequesterInfo(req);

    if (!requester.isSuperAdmin) {
      const [assigneeRows] = await db.query(
        'SELECT employee_id FROM task_assignees WHERE task_id = ?',
        [task_id]
      );
      const assigneeIds = new Set(
        [assigned_to, ...assigneeRows.map(r => r.employee_id)]
          .filter(e => e !== null && e !== undefined)
          .map(e => parseInt(e, 10))
      );

      if (!requester.employeeId || !assigneeIds.has(requester.employeeId)) {
        return res.status(403).json({
          success: false,
          message: 'Access Denied: Only the assigned employee or admin can delete checklist items!'
        });
      }
    }

    const [result] = await db.query(`DELETE FROM task_subtask WHERE subtask_id = ?`, [subtaskId]);

    if (result.affectedRows === 0) {
      return res.status(404).json({ success: false, message: 'Subtask not found!' });
    }

    return res.status(200).json({ success: true, message: 'Subtask deleted successfully!' });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};

// 11. PROJECT MATERIAL / COMPONENT DELETE KARNA
exports.deleteProjectMaterial = async (req, res) => {
  try {
    const { materialId } = req.params;
    const [result] = await db.query(`DELETE FROM project_material WHERE material_id = ?`, [materialId]);

    if (result.affectedRows === 0) {
      return res.status(404).json({ success: false, message: 'Component not found!' });
    }

    return res.status(200).json({ success: true, message: 'Component successfully removed!' });
  } catch (error) {
    return res.status(500).json({ success: false, message: error.message });
  }
};
function buildDueDateFilter(col, year, monthNum, startDate, endDate) {
  if (startDate && endDate) {
    return {
      sql: ` AND ${col} IS NOT NULL AND DATE(${col}) BETWEEN ? AND ?`,
      params: [startDate, endDate],
    };
  }
  if (monthNum) {
    return {
      sql: ` AND ${col} IS NOT NULL AND YEAR(${col}) = ? AND MONTH(${col}) = ?`,
      params: [year, monthNum],
    };
  }
  return {
    sql: ` AND ${col} IS NOT NULL AND YEAR(${col}) = ?`,
    params: [year],
  };
}

// 12. EMPLOYEE REPORT LIST (Employees + Department + Projects count filtered by Year/Month on target_end_date)
exports.getEmployeeProjectReport = async (req, res) => {
  try {
    const companyId = resolveCompanyId(req) || 1;
    const now = new Date();
    const year = parseInt(req.query.year, 10) || now.getFullYear();
    const rawMonth = String(req.query.month ?? (now.getMonth() + 1)).trim().toLowerCase();
    const monthNum = rawMonth === 'all' ? null : (parseInt(rawMonth, 10) || (now.getMonth() + 1));
    const startDate = req.query.start_date ? String(req.query.start_date).slice(0, 10) : null;
    const endDate = req.query.end_date ? String(req.query.end_date).slice(0, 10) : null;
    const projFilter = buildDueDateFilter('p.created_at', year, monthNum, startDate, endDate);

    const [rows] = await db.query(
      `SELECT e.employee_id, e.emp_code, e.full_name, e.designation,
              COALESCE(NULLIF(TRIM(e.role), ''), r.name, e.designation, 'Employee') AS role_name,
              d.name AS department_name,
              (
                SELECT COUNT(DISTINCT p.project_id)
                FROM project p
                LEFT JOIN project_member pm ON pm.project_id = p.project_id
                LEFT JOIN task pt ON pt.project_id = p.project_id
                LEFT JOIN task_assignees pta ON pta.task_id = pt.task_id
                WHERE p.company_id = e.company_id
                  ${projFilter.sql}
                  AND (
                    p.head_user_id = e.employee_id
                    OR p.project_leader_id = e.employee_id
                    OR pm.employee_id = e.employee_id
                    OR pt.assigned_to = e.employee_id
                    OR pta.employee_id = e.employee_id
                  )
              ) AS projects_count
       FROM EMPLOYEE e
       LEFT JOIN DEPARTMENT d ON e.department_id = d.department_id
       LEFT JOIN USER u ON e.user_id = u.user_id
       LEFT JOIN ROLE r ON u.role_id = r.role_id
       WHERE e.company_id = ? AND LOWER(COALESCE(e.status, 'active')) = 'active'
       ORDER BY projects_count DESC, e.full_name ASC`,
      [...projFilter.params, companyId]
    );
    return res.status(200).json({ success: true, data: rows });
  } catch (err) {
    console.error('getEmployeeProjectReport error:', err);
    return res.status(500).json({ success: false, message: 'Failed to load employee report.' });
  }
};

// 13. EMPLOYEE REPORT DETAIL (Tasks + Projects counts for 1 employee filtered by Year/Month on due date)
exports.getEmployeeReportDetails = async (req, res) => {
  try {
    const companyId = resolveCompanyId(req) || 1;
    const empId = parseInt(req.params.employeeId, 10);
    if (!empId) {
      return res.status(400).json({ success: false, message: 'Valid employeeId is required.' });
    }

    const now = new Date();
    const year = parseInt(req.query.year, 10) || now.getFullYear();
    const rawMonth = String(req.query.month ?? (now.getMonth() + 1)).trim().toLowerCase();
    const monthNum = rawMonth === 'all' ? null : (parseInt(rawMonth, 10) || (now.getMonth() + 1));
    const startDate = req.query.start_date ? String(req.query.start_date).slice(0, 10) : null;
    const endDate = req.query.end_date ? String(req.query.end_date).slice(0, 10) : null;

    const [empRows] = await db.query(
      `SELECT e.employee_id, e.emp_code, e.full_name, e.designation,
              COALESCE(NULLIF(TRIM(e.role), ''), r.name, e.designation, 'Employee') AS role_name,
              d.name AS department_name
       FROM EMPLOYEE e
       LEFT JOIN DEPARTMENT d ON e.department_id = d.department_id
       LEFT JOIN USER u ON e.user_id = u.user_id
       LEFT JOIN ROLE r ON u.role_id = r.role_id
       WHERE e.employee_id = ? AND e.company_id = ?
       LIMIT 1`,
      [empId, companyId]
    );
    if (empRows.length === 0) {
      return res.status(404).json({ success: false, message: 'Employee not found.' });
    }

    const taskFilter = buildDueDateFilter('t.created_at', year, monthNum, startDate, endDate);
    const [taskRows] = await db.query(
      `SELECT DISTINCT t.task_id, UPPER(TRIM(COALESCE(t.status, 'TODO'))) AS status,
              DATE(t.due_date) AS due_d
       FROM task t
       LEFT JOIN task_assignees ta ON ta.task_id = t.task_id
       WHERE t.company_id = ?
         AND COALESCE(t.is_private, 0) = 0
         AND (t.assigned_to = ? OR ta.employee_id = ?)
         ${taskFilter.sql}`,
      [companyId, empId, empId, ...taskFilter.params]
    );

    const today = new Date().toISOString().slice(0, 10);
    const tasks = { in_progress: 0, for_review: 0, done: 0, overdue: 0 };
    for (const t of taskRows) {
      const st = t.status || 'TODO';
      const isDone = st === 'DONE' || st === 'COMPLETED' || st === 'COMPLETE';
      if (isDone) tasks.done++;
      else if (st === 'REVIEW' || st === 'IN_REVIEW' || st === 'FOR_REVIEW') tasks.for_review++;
      else tasks.in_progress++; // TODO + IN_PROGRESS

      const dueStr = t.due_d ? new Date(t.due_d).toISOString().slice(0, 10) : null;
      if (!isDone && dueStr && dueStr < today) {
        tasks.overdue++;
      }
    }
    
    const projFilter = buildDueDateFilter('p.created_at', year, monthNum, startDate, endDate);
    const [projRows] = await db.query(
      `SELECT DISTINCT p.project_id, UPPER(TRIM(COALESCE(p.status, 'ACTIVE'))) AS status,
              DATE(p.target_end_date) AS due_d
       FROM project p
       LEFT JOIN project_member pm ON pm.project_id = p.project_id
       LEFT JOIN task pt ON pt.project_id = p.project_id
       LEFT JOIN task_assignees pta ON pta.task_id = pt.task_id
       WHERE p.company_id = ?
         ${projFilter.sql}
         AND (
           p.head_user_id = ?
           OR p.project_leader_id = ?
           OR pm.employee_id = ?
           OR pt.assigned_to = ?
           OR pta.employee_id = ?
         )`,
      [companyId, ...projFilter.params, empId, empId, empId, empId, empId]
    );

    const projects = { planning: 0, on_hold: 0, completed: 0, overdue: 0 };
    for (const p of projRows) {
      const st = p.status || 'ACTIVE';
      const isDone = st === 'COMPLETED' || st === 'COMPLETE' || st === 'DONE';
      if (isDone) projects.completed++;
      else if (st === 'ON HOLD' || st === 'ON_HOLD' || st === 'ONHOLD') projects.on_hold++;
      else if (st === 'PLANNING' || st === 'ACTIVE') projects.planning++;

      const dueStr = p.due_d ? new Date(p.due_d).toISOString().slice(0, 10) : null;
      if (!isDone && st !== 'ARCHIVED' && dueStr && dueStr < today) {
        projects.overdue++;
      }
    }

    return res.status(200).json({
      success: true,
      data: {
        employee: empRows[0],
        tasks,
        projects,
      },
    });
  } catch (err) {
    console.error('getEmployeeReportDetails error:', err);
    return res.status(500).json({ success: false, message: 'Failed to load employee report details.' });
  }
};