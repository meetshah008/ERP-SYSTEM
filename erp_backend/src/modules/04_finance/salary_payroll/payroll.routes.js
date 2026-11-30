const express = require('express');
const router = express.Router();
const { authenticate, requirePermission } = require('../../../utils/auth');
const payroll = require('./payroll.controller');

const canView = requirePermission('payroll_view', 'finance_view_reports', 'finance_manage_accounts');
const canManage = requirePermission('payroll_manage', 'finance_manage_accounts');
const canApprove = requirePermission('payroll_approve');
const canPay = requirePermission('payroll_pay', 'finance_record_payment');

router.use(authenticate);

router.get('/settings', canView, payroll.getSettings);
router.put('/settings', canManage, payroll.saveSettings);

router.get('/runs', canView, payroll.listRuns);
router.post('/runs', canManage, payroll.createRun);
router.get('/runs/:id', canView, payroll.getRunDetail);
router.put('/runs/:runId/employees/:runEmpId', canManage, payroll.updateRunEmployee);
router.post('/runs/:id/recalculate', canManage, payroll.recalculateRun);
router.post('/runs/:id/status', canApprove, payroll.changeRunStatus);

router.post('/payments', canPay, payroll.recordPayment);
router.get('/payslip/:runEmpId', canView, payroll.getPayslip);
router.get('/reports', canView, payroll.getReports);

module.exports = router;