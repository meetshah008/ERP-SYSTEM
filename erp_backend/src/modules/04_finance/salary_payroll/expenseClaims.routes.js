const express = require('express');
const router = express.Router();
const multer = require('multer');
const { authenticate, requirePermission } = require('../../../utils/auth');
const claims = require('./expenseClaims.controller');

const upload = multer({
  storage: multer.memoryStorage(),
  limits: { fileSize: 10 * 1024 * 1024 }
});

const canCreate = requirePermission('expense_claim_create');
const canApprove = requirePermission('expense_claim_approve', 'expense_claim_approve_all');
const canViewAll = requirePermission('expense_claim_view_all');
const canSeeBill = requirePermission(
  'expense_claim_create',
  'expense_claim_approve',
  'expense_claim_approve_all',
  'expense_claim_view_all'
);

router.use(authenticate);

// Employee
router.get('/categories', canCreate, claims.getCategories);
router.get('/mine', canCreate, claims.getMyClaims);
router.post('/', canCreate, claims.createClaim);
router.post('/:id/attachment', canCreate, upload.single('file'), claims.uploadAttachment);


// Accounts history
router.get('/', canViewAll, claims.getAllClaims);

// Bill download (owner, approvers, accounts)
router.get('/:id/attachment', canSeeBill, claims.downloadAttachment);

// Approvers (HR, Admin, reporting managers — checked inside controller)
router.get('/pending', claims.getPendingClaims);
router.post('/:id/decision', claims.decideClaim);

module.exports = router;