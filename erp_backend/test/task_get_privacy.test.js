const test = require('node:test');
const assert = require('node:assert/strict');
const jwt = require('jsonwebtoken');
const db = require('../src/config/db');
const { getTasks } = require('../src/modules/03_tasks/task.controller');

test('getTasks resolves requester employeeId for Module Manager without query params so private personal tasks remain visible', async (t) => {
  const capturedQueries = [];
  t.mock.method(db, 'query', async (sql, params) => {
    capturedQueries.push({ sql: String(sql), params });
    if (String(sql).includes('FROM USER u')) {
      return [[{ user_id: 10, role_name: 'Module Manager', employee_id: 3, emp_role: 'Module Manager' }]];
    }
    return [[]];
  });

  const token = jwt.sign(
    { userId: 10, role: 'Module Manager', companyId: 2 },
    process.env.JWT_SECRET || 'secret'
  );

  const req = {
    query: {},
    headers: {
      authorization: `Bearer ${token}`,
      'x-company-id': '2',
    },
  };

  let statusCode = 200;
  let body = null;
  const res = {
    status(code) {
      statusCode = code;
      return this;
    },
    json(payload) {
      body = payload;
      return this;
    },
  };

  await getTasks(req, res);

  assert.equal(statusCode, 200);
  assert.equal(body.success, true);

  const taskQuery = capturedQueries.find((q) => q.sql.includes('FROM task t'));
  assert.ok(taskQuery, 'Expected main task SELECT query');
  // params = [companyId, companyId, empId, empId, empId]
  assert.deepEqual(taskQuery.params, [2, 2, 3, 3, 3]);
});
