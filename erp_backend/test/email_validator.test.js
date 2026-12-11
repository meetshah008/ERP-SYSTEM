const test = require('node:test');
const assert = require('node:assert/strict');
const { getEmailValidationError, blockedDomains } = require('../src/utils/email_validator');

test('allows legitimate gmail, outlook, yahoo, and company email addresses', () => {
  for (const email of [
    'john.doe@gmail.com',
    'hr@outlook.com',
    'sales@yahoo.com',
    'priya@acme-corp.com',
    'ops@company.co.in',
  ]) {
    assert.equal(getEmailValidationError(email), null, `Expected valid: ${email}`);
  }
});

test('rejects malformed emails without @ or valid domain', () => {
  for (const email of ['', 'invalid', 'user@localhost', 'user..name@gmail.com', 'user@.com']) {
    assert.notEqual(getEmailValidationError(email), null, `Expected invalid: ${email}`);
  }
});

test('blocks all temporary/disposable email domains and subdomains', () => {
  for (const domain of blockedDomains) {
    assert.notEqual(getEmailValidationError(`test@${domain}`), null, `Expected blocked: ${domain}`);
    assert.notEqual(getEmailValidationError(`test@sub.${domain}`), null, `Expected blocked subdomain: ${domain}`);
  }
});
