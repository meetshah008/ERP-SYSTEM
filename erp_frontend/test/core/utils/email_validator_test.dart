import 'package:erp_frontend/core/utils/email_validator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('allows gmail, outlook, yahoo, and company domains', () {
    for (final email in const [
      'john.doe@gmail.com',
      'hr@outlook.com',
      'sales@yahoo.com',
      'priya@acme-corp.com',
      'ops@company.co.in',
    ]) {
      expect(validateOfficialEmail(email), isNull, reason: email);
    }
  });

  test('rejects malformed email addresses', () {
    for (final email in const ['invalid', 'user@localhost', 'a..b@gmail.com', 'user@-bad.com']) {
      expect(validateOfficialEmail(email), isNotNull, reason: email);
    }
  });

  test('blocks disposable/temporary email domains', () {
    for (final domain in blockedEmailDomains) {
      expect(validateOfficialEmail('user@$domain'), isNotNull, reason: domain);
      expect(validateOfficialEmail('user@sub.$domain'), isNotNull, reason: 'sub.$domain');
    }
  });
}
