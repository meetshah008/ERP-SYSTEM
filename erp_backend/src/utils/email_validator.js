const blockedDomains = [
  'tempmail.com',
  '10minutemail.com',
  'guerrillamail.com',
  'mailinator.com',
  'yopmail.com',
  'temp-mail.org',
  'throwawaymail.com',
  'getnada.com',
  'dispostable.com',
  'fakeinbox.com',
  'trashmail.com',
  'maildrop.cc',
  'sharklasers.com',
  'tempmail.net',
  'temp-mail.io',
];

const EMAIL_REGEX = /^[a-zA-Z0-9._%+\-]+@[a-zA-Z0-9.\-]+\.[a-zA-Z]{2,}$/;

function getEmailValidationError(rawEmail) {
  const email = String(rawEmail || '').trim();
  if (!email || email.includes('..') || !email.includes('@')) {
    return 'Please enter a valid email address (e.g. name@company.com).';
  }
  if (!EMAIL_REGEX.test(email)) {
    return 'Please enter a valid email address with a valid domain (e.g. name@company.com).';
  }
  const domain = email.split('@').pop().toLowerCase();
  if (
    domain.startsWith('-') ||
    domain.endsWith('-') ||
    domain.startsWith('.') ||
    domain.endsWith('.')
  ) {
    return 'Please enter a valid email domain.';
  }
  const isBlocked = blockedDomains.some(
    (blocked) => domain === blocked || domain.endsWith(`.${blocked}`)
  );
  if (isBlocked) {
    return 'Temporary or disposable email addresses are not allowed.';
  }
  return null;
}

module.exports = {
  blockedDomains,
  EMAIL_REGEX,
  getEmailValidationError,
};
