const express = require('express');
const router = express.Router();
const authController = require('./auth.controller');
const { authenticate } = require('../../utils/auth');

// Route 1: Register Company (First-time setup)
router.post('/register-company', authController.registerCompany);

// Route 2: Daily Login
router.post('/login', authController.login);

// Route 3: Complete Admin Employee Profile after first login
router.post('/complete-admin-profile', authenticate, authController.completeAdminProfile);

// Route 4 & 5: Forgot & Reset Password
router.post('/forgot-password', authController.forgotPassword);
router.post('/reset-password', authController.resetPassword);

module.exports = router;


