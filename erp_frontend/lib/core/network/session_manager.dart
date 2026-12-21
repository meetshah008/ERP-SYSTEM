import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/display_name.dart';

/// SessionManager handles storing and retrieving user login state, JWT tokens,
/// and profile info across Web LocalStorage, Windows, and Mobile.
class SessionManager {
  static const String keyToken = 'jwt_token';
  static const String keyIsLoggedIn = 'is_logged_in';
  static const String keyEmail = 'user_email';
  static const String keyRole = 'user_role';
  static const String keyCompanyName = 'company_name';
  static const String keyUserId = 'user_id';
  static const String keyCompanyId = 'company_id';
  static const String keyPermissions = 'user_permissions';
  static const String keyEmployeeId = 'employee_id';
  static const String keyFullName = 'user_full_name';
  static const String keyLastActivity = 'last_activity_ms';
  static const Duration inactivityTimeout = Duration(minutes: 30);
  static int _lastTouchMs = 0;


  // 1. LOGIN HONE PAR DATA SAVE KARNA
  static Future<void> saveSession({
    required String token,
    required String email,
    required String role,
    required String companyName,
    String? fullName,
    int? userId,
    int? companyId,
    int? employeeId,
    Map<String, dynamic>? permissions, // <-- Naya parameter
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyToken, token);
    await prefs.setBool(keyIsLoggedIn, true);
    await prefs.setString(keyEmail, email);
    await prefs.setString(keyRole, role);
    await prefs.setString(keyCompanyName, cleanCompanyName(companyName));
    if (fullName != null && fullName.isNotEmpty) {
      await prefs.setString(keyFullName, fullName);
    }
    if (userId != null) await prefs.setInt(keyUserId, userId);
    if (companyId != null) await prefs.setInt(keyCompanyId, companyId);
    if (employeeId != null) await prefs.setInt(keyEmployeeId, employeeId);
    if (permissions != null) {
      await prefs.setString(keyPermissions, jsonEncode(permissions));
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _lastTouchMs = nowMs;
    await prefs.setInt(keyLastActivity, nowMs);
  }

  /// Checks whether a JWT token's `exp` claim is in the past.
  static bool isTokenExpired(String token, {DateTime? now}) {
    if (token.trim().isEmpty) return true;
    final parts = token.split('.');
    if (parts.length < 2) return false;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final payload = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (payload is Map && payload['exp'] != null) {
        final expSeconds = int.tryParse(payload['exp'].toString());
        if (expSeconds != null) {
          final currentMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
          return currentMs >= expSeconds * 1000;
        }
      }
    } catch (_) {}
    return false;
  }

  /// Records user activity, throttled so frequent pointer/key events don't
  /// spam storage writes.
  static Future<void> touchActivity({bool force = false, DateTime? now}) async {
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    if (!force && (nowMs - _lastTouchMs) < 10000) return;
    _lastTouchMs = nowMs;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(keyIsLoggedIn) ?? false) {
      await prefs.setInt(keyLastActivity, nowMs);
    }
  }

  /// Returns true if the stored JWT is expired or the user has been idle
  /// longer than [inactivityTimeout].
  static Future<bool> isSessionExpired({DateTime? now}) async {
    final prefs = await SharedPreferences.getInstance();
    final loggedIn = prefs.getBool(keyIsLoggedIn) ?? false;
    if (!loggedIn) return false;
    final token = prefs.getString(keyToken) ?? '';
    if (isTokenExpired(token, now: now)) return true;

    final lastMs = prefs.getInt(keyLastActivity);
    if (lastMs == null) return false;
    final currentMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    return (currentMs - lastMs) >= inactivityTimeout.inMilliseconds;
  }

  static Future<void> savePermissions(Map<String, bool> permissions) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyPermissions, jsonEncode(permissions));
  }

  // Saari permissions get karna
  static Future<Map<String, bool>> getPermissions() async {
    final prefs = await SharedPreferences.getInstance();
    // account module deactivated: Super Admin empty-map bypass comment kiya hai
    // final role = prefs.getString(keyRole) ?? '';
    // if (role == 'Super Admin') return {}; // Super admin has full access
    final raw = prefs.getString(keyPermissions);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k, v == true || v == 1));
    } catch (_) {
      return {};
    }
  }

  static const Set<String> optInAdminPermissions = {
    'finance_view_reports',
    'chart_of_accounts_view',
    'finance_manage_accounts',
    'finance_create_voucher',
    'finance_manage_bills',
    'finance_manage_invoices',
    'finance_record_payment',
    'finance_close_fy',
    'salary_manage_increment',
    'salary_templates_manage',
    'salary_components_manage',
    'salary_rules_view',
    'salary_calc_view',
    'salary_calc_create',
    'salary_calc_edit',
    'salary_calc_delete',
    'payroll_approval_view',
    'payroll_approval_approve',
    'salary_payment_view',
    'salary_payment_create',
    'salary_payment_edit',
    'salary_payment_delete',
    'payslip_view_self',
    'expense_claim_create',
    'expense_claim_approve',
    'expense_claim_approve_all',
    'expense_claim_view_all',
  };

  // Kisi specific permission ko check karna
  static Future<bool> hasPermission(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final role = prefs.getString(keyRole) ?? '';
    // account module deactivated: Super Admin full-true bypass comment kiya hai
    // if (role == 'Super Admin') return true;
    if (role == 'Super Admin' && !optInAdminPermissions.contains(key)) {
      return true;
    }

    final perms = await getPermissions();
    return perms[key] ?? false;
  }

  // 2. CHECK KARNA KI KYA PEHLE SE LOGGED IN HAI?
  static Future<bool> isLoggedIn() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(keyIsLoggedIn) ?? false;
  }

  // 3. STORED USER DATA RETRIEVE KARNA
  static Future<Map<String, dynamic>> getUserSession({DateTime? now}) async {
    final prefs = await SharedPreferences.getInstance();
    final loggedIn = prefs.getBool(keyIsLoggedIn) ?? false;
    final token = prefs.getString(keyToken) ?? '';
    if (loggedIn && (token.isEmpty || await isSessionExpired(now: now))) {
      await clearSession();
      return {
        'token': '',
        'isLoggedIn': false,
        'email': '',
        'fullName': '',
        'role': '',
        'companyName': '',
        'userId': null,
        'companyId': null,
        'employeeId': null,
      };
    }
    return {
      'token': token,
      'isLoggedIn': loggedIn,
      'email': prefs.getString(keyEmail) ?? '',
      'fullName': prefs.getString(keyFullName) ?? '',
      'role': prefs.getString(keyRole) ?? '',
      'companyName': prefs.getString(keyCompanyName) ?? '',
      'userId': prefs.getInt(keyUserId),
      'companyId': prefs.getInt(keyCompanyId),
      'employeeId': prefs.getInt(keyEmployeeId),
    };
  }

  // 4. LOGOUT KARNE PAR DATA CLEAR KARNA
  static Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(keyToken);
    await prefs.remove(keyIsLoggedIn);
    await prefs.remove(keyEmail);
    await prefs.remove(keyFullName);
    await prefs.remove(keyRole);
    await prefs.remove(keyCompanyName);
    await prefs.remove(keyUserId);
    await prefs.remove(keyCompanyId);
    await prefs.remove(keyEmployeeId);
    await prefs.remove(keyPermissions);
    await prefs.remove(keyLastActivity);
    _lastTouchMs = 0;
  }
}
