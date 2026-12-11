const express = require('express');
const router = express.Router();
const hrController = require('./hr.controller');
const multer = require('multer');
const upload = multer({ storage: multer.memoryStorage() }); // File memory mein rakhega
const { authenticate, requirePermission, requireSelfOrPermission } = require('../../utils/auth');

const canReadStaffDirectory = requirePermission(
  'hr_view_directory',
  'hr_manage_staff',
  'tasks_view',
  'tasks_create_assign',
  'projects_create',
  'projects_edit'
);
const canManageStaff = requirePermission('hr_manage_staff', 'hr_view_lifecycle');
const canManageDepartments = requirePermission('hr_manage_departments');
const canManageAttendanceSettings = requirePermission('attendance_settings_manage', 'hr_manage_staff');

// Enforce JWT authentication on all HR endpoints
router.use(authenticate);

// Naya employee save karne ka route (POST)
router.post('/employees', canManageStaff, hrController.addEmployee);

// Excel upload endpoint
router.get('/attendance-imports', requirePermission('attendance_view_logs', 'attendance_import_excel', 'hr_manage_staff'), hrController.getAttendanceImports);
router.post('/upload-attendance', requirePermission('attendance_import_excel', 'hr_manage_staff'), upload.single('file'), hrController.uploadBiometricSheet);
router.post('/preview-attendance', requirePermission('attendance_import_excel', 'hr_manage_staff'), upload.single('file'), hrController.previewBiometricSheet);

// Attendance records & manual override routes
router.get('/attendance', requireSelfOrPermission((req) => req.query && req.query.employee_id, 'attendance_view_logs', 'attendance_import_excel', 'hr_manage_staff'), hrController.getAttendanceRecords);
router.put('/attendance/:id', requirePermission('attendance_override', 'attendance_view_logs', 'hr_manage_staff'), hrController.updateAttendanceRecord);

// Attendance Settings & Auto-Recalculation Routes
router.get('/attendance-settings', requirePermission('attendance_settings_manage', 'attendance_view_logs', 'hr_manage_staff'), hrController.getAttendanceSettings);
router.post('/attendance-settings', canManageAttendanceSettings, hrController.saveAttendanceSettings);

// Attendance Master Routes (Holiday Master + Future Masters)
router.get('/attendance-master', hrController.getAttendanceMasters);
router.post('/attendance-master/holiday/bulk', canManageAttendanceSettings, hrController.bulkAddHolidays);
router.post('/attendance-master/holiday/import', canManageAttendanceSettings, upload.single('file'), hrController.importHolidaysExcel);
router.post('/attendance-master/:type', canManageAttendanceSettings, hrController.addAttendanceMasterItem);
router.delete('/attendance-master/:type/:id', canManageAttendanceSettings, hrController.deleteAttendanceMasterItem);

// Saare employees ki list mangwane ka route (GET)
router.get('/employees', canReadStaffDirectory, hrController.getEmployees);

router.get('/stats', canReadStaffDirectory, hrController.getEmployeeStats);
router.get('/team-performance', canReadStaffDirectory, hrController.getTeamPerformanceSummary);

// Salary Increment & Appraisal Routes
router.post('/increments', requirePermission('salary_manage_increment', 'hr_manage_staff'), hrController.createIncrement);
router.get('/increments', requirePermission('salary_manage_increment', 'hr_manage_staff'), hrController.getIncrements);

// Leave Management Routes (two-way manager approval checked inside controller)
router.post('/leaves', requirePermission('leaves_apply', 'hr_manage_staff'), hrController.applyLeave);
router.get('/leaves', hrController.getLeaves);
router.put('/leaves/:leaveId/status', hrController.updateLeaveStatus);
router.delete('/leaves/:leaveId', hrController.deleteLeave);

// Employee Lifecycle & Termination Routes
router.put('/employees/:id/role', canManageStaff, hrController.updateEmployeeRole);   // Promote / Change Role (Admin/Manager/Employee)
router.put('/employees/:id/status', canManageStaff, hrController.updateEmployeeStatus); // Terminate / Ban / Activate
router.put('/employees/:id', canManageStaff, hrController.updateEmployee);             // Edit Profile
router.delete('/employees/:id', canManageStaff, hrController.deleteEmployee);          // Delete
router.get('/increments/overview', requirePermission('salary_manage_increment', 'hr_view_directory'), hrController.getIncrementOverview);

// Employee Live Performance Analysis
router.get('/employees/:id/performance', canReadStaffDirectory, hrController.getEmployeePerformance);

// Department Management Routes
router.get('/departments', canReadStaffDirectory, hrController.getDepartments);
router.post('/departments', canManageDepartments, hrController.addDepartment);
router.put('/departments/:id', canManageDepartments, hrController.updateDepartment);
router.delete('/departments/:id', canManageDepartments, hrController.deleteDepartment);

// Employee Full Profile & Permissions Routes
router.get('/employees/:id/full-profile', requireSelfOrPermission((req) => req.params && req.params.id, 'hr_manage_staff', 'hr_view_lifecycle'), hrController.getEmployeeFullProfile);
router.put('/employees/:id/permissions', canManageStaff, hrController.updateEmployeePermissions);
router.put('/employees/:id/lifecycle', canManageStaff, hrController.updateEmployeeLifecycle);
router.post('/employees/:id/create-login', canManageStaff, hrController.createEmployeeLoginAccount);
router.post('/employees/:id/reset-password', canManageStaff, hrController.resetEmployeePassword);
router.put('/employees/:id/reset-password', canManageStaff, hrController.resetEmployeePassword);

// Notification Routes
router.get('/notifications', hrController.getNotifications);
router.put('/notifications/mark-all-read', hrController.markAllNotificationsAsRead);
router.put('/notifications/:id/read', hrController.markNotificationAsRead);

// My Portal & Module Access Requests
router.get('/my-portal', hrController.getMyPortal);
router.get('/requests', hrController.getUnifiedRequests);
router.post('/access-requests', hrController.createAccessRequest);
router.get('/pending-approvals', hrController.getPendingApprovals);
router.put('/access-requests/:id/status', hrController.updateAccessRequestStatus);


/* HR Category Master Routes (disabled)
router.get('/categories', authenticate, requirePermission('hr_view_directory', 'hr_manage_staff'), hrController.getHrCategories);
router.post('/categories', authenticate, requirePermission('hr_manage_staff', 'hr_manage_departments'), hrController.createHrCategory);
router.put('/categories/:id', authenticate, requirePermission('hr_manage_staff', 'hr_manage_departments'), hrController.updateHrCategory);
router.delete('/categories/:id', authenticate, requirePermission('hr_manage_staff', 'hr_manage_departments'), hrController.deleteHrCategory);
router.post('/categories/:id/assign-members', authenticate, requirePermission('hr_manage_staff', 'hr_manage_departments'), hrController.assignCategoryMembers);
*/


module.exports = router;
