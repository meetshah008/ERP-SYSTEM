const express = require('express');
const router = express.Router();
const { authenticate, requirePermission } = require('../../../utils/auth');
const payroll = require('./payroll.controller');

const canViewAnyPayrollScreen = requirePermission(
  'salary_calc_view',
  'payroll_approval_view',
  'salary_payment_view'
);
const canCreateCalc = requirePermission('salary_calc_create');
const canEditCalc = requirePermission('salary_calc_edit');
const canDeleteCalc = requirePermission('salary_calc_delete');
const canChangeStatus = requirePermission('payroll_approval_approve', 'salary_calc_edit');
const canViewPayments = requirePermission('salary_payment_view');
const canCreatePayment = requirePermission('salary_payment_create');
const canEditPayment = requirePermission('salary_payment_edit');
const canDeletePayment = requirePermission('salary_payment_delete');

router.use(authenticate);

router.get('/settings', canViewAnyPayrollScreen, payroll.getSettings);
router.put('/settings', canEditCalc, payroll.saveSettings);

router.get('/runs', canViewAnyPayrollScreen, payroll.listRuns);
router.post('/runs', canCreateCalc, payroll.createRun);
router.get('/runs/:id', canViewAnyPayrollScreen, payroll.getRunDetail);
router.put('/runs/:runId/employees/:runEmpId', canEditCalc, payroll.updateRunEmployee);
router.post('/runs/:id/recalculate', canEditCalc, payroll.recalculateRun);
router.delete('/runs/:id', canDeleteCalc, payroll.deleteRun);
router.post('/runs/:id/status', canChangeStatus, payroll.changeRunStatus);

router.get('/payments', canViewPayments, payroll.listPayments);
router.post('/payments', canCreatePayment, payroll.recordPayment);
router.put('/payments/:runEmpId', canEditPayment, payroll.updatePaymentStatus);
router.delete('/payments/:paymentId', canDeletePayment, payroll.deletePayment);

router.get('/payslip/:runEmpId', canViewAnyPayrollScreen, payroll.getPayslip);
router.get('/reports', canViewAnyPayrollScreen, payroll.getReports);

module.exports = router;