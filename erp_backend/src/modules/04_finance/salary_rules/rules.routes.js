const express = require('express');
const router = express.Router();
const { authenticate, requirePermission } = require('../../../utils/auth');
const rules = require('./rules.controller');

const canView = requirePermission(
  'salary_rules_view',
  'salary_components_manage',
  'hr_manage_staff',
  'salary_calc_view',
  'finance_view_reports',
  'finance_manage_accounts'
);

router.use(authenticate);

router.get('/', canView, rules.getSalaryRules);
router.put('/', rules.saveSalaryRules);
router.post('/custom', rules.createCustomRule);
router.put('/custom/:id', rules.updateCustomRule);
router.delete('/custom/:id', rules.deleteCustomRule);

module.exports = router;
