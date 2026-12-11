/// Commonly used temporary / disposable email domains that must be blocked.
const List<String> blockedEmailDomains = [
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

final RegExp _validEmailRegex = RegExp(
  r'^[a-zA-Z0-9._%+\-]+@[a-zA-Z0-9.\-]+\.[a-zA-Z]{2,}$',
);

/// Validates that [raw] is a properly formatted email address with a valid
/// domain (e.g. Gmail, Outlook, Yahoo, company domain) and is not disposable.
String? validateOfficialEmail(
  String? raw, {
  bool allowEmpty = false,
  String requiredMessage = 'Official email is required',
}) {
  final val = (raw ?? '').trim();
  if (val.isEmpty) {
    return allowEmpty ? null : requiredMessage;
  }
  if (val.contains('..') || !val.contains('@') || !_validEmailRegex.hasMatch(val)) {
    return 'Enter a valid email address (e.g. name@company.com)';
  }
  final domain = val.split('@').last.toLowerCase();
  if (domain.startsWith('-') ||
      domain.endsWith('-') ||
      domain.startsWith('.') ||
      domain.endsWith('.')) {
    return 'Enter a valid email domain';
  }
  final isBlocked = blockedEmailDomains.any(
    (blocked) => domain == blocked || domain.endsWith('.$blocked'),
  );
  if (isBlocked) {
    return 'Temporary or disposable email addresses are not allowed';
  }
  return null;
}
