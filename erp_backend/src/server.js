const express = require('express');
const cors = require('cors');
const dotenv = require('dotenv');

const path = require('path');
dotenv.config({ path: path.resolve(__dirname, '../.env') });
dotenv.config();

const app = express();
const PORT = process.env.PORT || 5000;

// Middleware
app.use(cors());
app.use(express.json());

// Routes
const authRoutes = require('./modules/01_auth/auth.routes');
app.use('/api/auth', authRoutes);

const hrRoutes = require('./modules/02_hr/hr.routes');
app.use('/api/hr',hrRoutes)

const taskRoutes = require('./modules/03_tasks/task.routes');
app.use('/api/tasks', taskRoutes);

const projectRoutes = require('./modules/03_tasks/project.routes');
app.use('/api/projects', projectRoutes);

const financeRoutes = require('./modules/04_finance/accounting/finance.routes');
app.use('/api/finance', financeRoutes);

const salaryComponentRoutes = require('./modules/04_finance/salary_components/components.routes');
app.use('/api/payroll/components', salaryComponentRoutes);

const salaryRulesRoutes = require('./modules/04_finance/salary_rules/rules.routes');
app.use('/api/payroll/rules', salaryRulesRoutes);

const salaryTemplateRoutes = require('./modules/04_finance/salary_templates/templates.routes');
app.use('/api/payroll', salaryTemplateRoutes);

const payrollProcessingRoutes = require('./modules/04_finance/salary_payroll/payroll.routes');
app.use('/api/payroll/processing', payrollProcessingRoutes);

// Health Check
app.get('/api/health', (req, res) => {
  res.json({ status: 'UP', message: 'Manufacturing ERP Backend Server is running smoothly!' });
});

app.use('/api/expense-claims', require('./modules/04_finance/salary_payroll/expenseClaims.routes'));


const { startDueDateReminderScheduler } = require('./utils/due_reminder_job');
const { startEmailQueueWorker } = require('./utils/email_service');

// Start Server
app.listen(PORT, () => {
  console.log(`🚀 ERP Backend Server running on http://localhost:${PORT}`);
  startDueDateReminderScheduler();
  startEmailQueueWorker();
});
