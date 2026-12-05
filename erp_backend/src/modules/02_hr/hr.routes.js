const express = require('express');
const router = express.Router();
const hrController = require('./hr.controller');
const multer = require('multer');
const upload = multer({ storage: multer.memoryStorage() }); // File memory mein rakhega
const { authenticate, requirePermission } = require('../../utils/auth');

// Naya employee save karne ka route (POST)
router.post('/employees', hrController.addEmployee);

// Excel upload endpoint
router.get('/attendance-imports', hrController.getAttendanceImports);
router.post('/upload-attendance', upload.single('file'), hrController.uploadBiometricSheet);
router.post('/preview-attendance', upload.single('file'), hrController.previewBiometricSheet);

// Attendance records & manual override routes
router.get('/attendance', hrController.getAttendanceRecords);
router.put('/attendance/:id', hrController.updateAttendanceRecord);

// Attendance Settings & Auto-Recalculation Routes
router.get('/attendance-settings', hrController.getAttendanceSettings);
router.post('/attendance-settings', hrController.saveAttendanceSettings);

// Attendance Master Routes (Holiday Master + Future Masters)
router.get('/attendance-master', hrController.getAttendanceMasters);
router.post('/attendance-master/holiday/bulk', hrController.bulkAddHolidays);
router.post('/attendance-master/holiday/import', upload.single('file'), hrController.importHolidaysExcel);
router.post('/attendance-master/:type', hrController.addAttendanceMasterItem);
router.delete('/attendance-master/:type/:id', hrController.deleteAttendanceMasterItem);

// Saare employees ki list mangwane ka route (GET)
router.get('/employees', hrController.getEmployees);

router.get('/stats', hrController.getEmployeeStats);
router.get('/team-performance', hrController.getTeamPerformanceSummary);

// Salary Increment & Appraisal Routes
router.post('/increments', hrController.createIncrement);
router.get('/increments', hrController.getIncrements);

// Leave Management Routes
router.post('/leaves', hrController.applyLeave);
router.get('/leaves', hrController.getLeaves);
router.put('/leaves/:leaveId/status', hrController.updateLeaveStatus);
router.delete('/leaves/:leaveId', hrController.deleteLeave);
// Employee Lifecycle & Termination Routes
router.put('/employees/:id/role', hrController.updateEmployeeRole);   // Promote / Change Role (Admin/Manager/Employee)
router.put('/employees/:id/status', hrController.updateEmployeeStatus); // Terminate / Ban / Activate
router.put('/employees/:id', hrController.updateEmployee);             // Edit Profile
router.delete('/employees/:id', hrController.deleteEmployee);          // Delete
router.get('/increments/overview', authenticate, requirePermission('salary_manage_increment', 'hr_view_directory'), hrController.getIncrementOverview);

// Employee Live Performance Analysis
router.get('/employees/:id/performance', hrController.getEmployeePerformance);

// Department Management Routes
router.get('/departments', hrController.getDepartments);
router.post('/departments', hrController.addDepartment);
router.put('/departments/:id', hrController.updateDepartment);
router.delete('/departments/:id', hrController.deleteDepartment);

// Employee Full Profile & Permissions Routes
router.get('/employees/:id/full-profile', hrController.getEmployeeFullProfile);
router.put('/employees/:id/permissions', hrController.updateEmployeePermissions);
router.put('/employees/:id/lifecycle', hrController.updateEmployeeLifecycle);
router.post('/employees/:id/create-login', hrController.createEmployeeLoginAccount);
router.post('/employees/:id/reset-password', hrController.resetEmployeePassword);
router.put('/employees/:id/reset-password', hrController.resetEmployeePassword);

// Notification Routes
router.get('/notifications', hrController.getNotifications);
router.put('/notifications/mark-all-read', hrController.markAllNotificationsAsRead);
router.put('/notifications/:id/read', hrController.markNotificationAsRead);

// My Portal & Module Access Requests
router.get('/my-portal', authenticate, hrController.getMyPortal);
router.get('/requests', authenticate, hrController.getUnifiedRequests);
router.post('/access-requests', authenticate, hrController.createAccessRequest);
router.get('/pending-approvals', authenticate, hrController.getPendingApprovals);
router.put('/access-requests/:id/status', authenticate, hrController.updateAccessRequestStatus);


// Employee Lifecycle & Role Routes
router.put('/employees/:id/role', hrController.updateEmployeeRole);   // Promote / Change Role (Admin/Manager/Employee)
router.put('/employees/:id/status', hrController.updateEmployeeStatus); // Terminate / Ban / Activate
router.put('/employees/:id', hrController.updateEmployee);             // Edit Profile
router.delete('/employees/:id', hrController.deleteEmployee);          // Delete
router.get('/increments/overview', authenticate, requirePermission('salary_manage_increment', 'hr_view_directory'), hrController.getIncrementOverview);


/* HR Category Master Routes (disabled)
router.get('/categories', authenticate, requirePermission('hr_view_directory', 'hr_manage_staff'), hrController.getHrCategories);
router.post('/categories', authenticate, requirePermission('hr_manage_staff', 'hr_manage_departments'), hrController.createHrCategory);
router.put('/categories/:id', authenticate, requirePermission('hr_manage_staff', 'hr_manage_departments'), hrController.updateHrCategory);
router.delete('/categories/:id', authenticate, requirePermission('hr_manage_staff', 'hr_manage_departments'), hrController.deleteHrCategory);
router.post('/categories/:id/assign-members', authenticate, requirePermission('hr_manage_staff', 'hr_manage_departments'), hrController.assignCategoryMembers);
*/


module.exports = router;
