import 'dart:convert';

import 'package:erp_frontend/core/network/session_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _makeJwt({required int expSeconds}) {
  final header = base64Url.encode(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'})));
  final payload = base64Url.encode(utf8.encode(jsonEncode({'userId': 1, 'exp': expSeconds})));
  return '$header.$payload.sig';
}

void main() {
  test('isTokenExpired detects past and future exp claims', () {
    final now = DateTime.utc(2026, 12, 8, 10, 0, 0);
    final pastSec = now.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch ~/ 1000;
    final futureSec = now.add(const Duration(minutes: 10)).millisecondsSinceEpoch ~/ 1000;

    expect(SessionManager.isTokenExpired(_makeJwt(expSeconds: pastSec), now: now), isTrue);
    expect(SessionManager.isTokenExpired(_makeJwt(expSeconds: futureSec), now: now), isFalse);
    expect(SessionManager.isTokenExpired('', now: now), isTrue);
  });

  test('isSessionExpired returns true after 30 minutes of inactivity and clears on getUserSession', () async {
    final now = DateTime.utc(2026, 12, 8, 10, 0, 0);
    final futureSec = now.add(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000;
    final token = _makeJwt(expSeconds: futureSec);

    SharedPreferences.setMockInitialValues({
      SessionManager.keyIsLoggedIn: true,
      SessionManager.keyToken: token,
      SessionManager.keyLastActivity:
          now.subtract(const Duration(minutes: 31)).millisecondsSinceEpoch,
    });

    expect(await SessionManager.isSessionExpired(now: now), isTrue);

    final session = await SessionManager.getUserSession(now: now);
    expect(session['isLoggedIn'], isFalse);
    expect(session['token'], '');
  });

  test('isSessionExpired returns false within 30 minutes of activity', () async {
    final now = DateTime.utc(2026, 12, 8, 10, 0, 0);
    final futureSec = now.add(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000;
    final token = _makeJwt(expSeconds: futureSec);

    SharedPreferences.setMockInitialValues({
      SessionManager.keyIsLoggedIn: true,
      SessionManager.keyToken: token,
      SessionManager.keyLastActivity:
          now.subtract(const Duration(minutes: 10)).millisecondsSinceEpoch,
    });

    expect(await SessionManager.isSessionExpired(now: now), isFalse);
  });
}
