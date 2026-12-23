import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'session_manager.dart';

class ApiClient {
  static const String _prodEnvUrl = String.fromEnvironment('API_URL', defaultValue: '');
  static String _currentHost = _resolveInitialHost();
  static VoidCallback? onUnauthorized;
  static bool _handlingUnauthorized = false;

  static String _resolveInitialHost() {
    if (_prodEnvUrl.isNotEmpty) {
      return _prodEnvUrl.endsWith('/') ? _prodEnvUrl.substring(0, _prodEnvUrl.length - 1) : _prodEnvUrl;
    }
    // 💻 When running locally in debug mode on your PC / laptop:
    if (kDebugMode) {
      if (kIsWeb) return 'http://localhost:5000';
      // 📱 When running on Android via USB / `adb reverse`
      return 'http://127.0.0.1:5000';
    }
    // 🌐 When deployed in production (Vercel Web or Production Release APK):
    return 'https://erp-system-ggdk.onrender.com';
  }

  /// Current working backend host (e.g. http://localhost:5000 or https://erp-system-ggdk.onrender.com)
  static String get apiHost => _currentHost;

  /// Current working backend API base url (e.g. http://localhost:5000/api or https://erp-system-ggdk.onrender.com/api)
  static String get baseUrl => '$_currentHost/api';

  /// Standard Authenticated & Multi-Tenant Request Headers (passes JWT token & x-company-id)
  static Future<Map<String, String>> getHeaders([Map<String, String>? extra]) async {
    final session = await SessionManager.getUserSession();
    final headers = <String, String>{
      'Content-Type': 'application/json',
    };
    final token = session['token'] as String?;
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    final companyId = session['companyId'];
    if (companyId != null) {
      headers['x-company-id'] = companyId.toString();
    }
    if (extra != null) {
      headers.addAll(extra);
    }
    return headers;
  }

  /// Headers for multipart uploads. The browser/http package must set the
  /// Content-Type itself (including the multipart boundary), so it is removed.
  static Future<Map<String, String>> getMultipartHeaders() async {
    final headers = await getHeaders();
    headers.remove('Content-Type');
    return headers;
  }

  static Future<http.Response> _handleResponse(http.Response res) async {
    if (res.statusCode == 401 && !_handlingUnauthorized) {
      _handlingUnauthorized = true;
      try {
        final loggedIn = await SessionManager.isLoggedIn();
        if (loggedIn) {
          await SessionManager.clearSession();
          onUnauthorized?.call();
        }
      } finally {
        _handlingUnauthorized = false;
      }
    }
    return res;
  }

  /// Automatically authenticated and multi-tenant scoped GET request
  static Future<http.Response> get(Uri uri, {Map<String, String>? headers}) async {
    final h = await getHeaders(headers);
    return _handleResponse(await http.get(uri, headers: h));
  }

  /// Automatically authenticated and multi-tenant scoped POST request
  static Future<http.Response> post(Uri uri, {Map<String, String>? headers, Object? body, Encoding? encoding}) async {
    final h = await getHeaders(headers);
    return _handleResponse(await http.post(uri, headers: h, body: body, encoding: encoding));
  }

  /// Automatically authenticated and multi-tenant scoped PUT request
  static Future<http.Response> put(Uri uri, {Map<String, String>? headers, Object? body, Encoding? encoding}) async {
    final h = await getHeaders(headers);
    return _handleResponse(await http.put(uri, headers: h, body: body, encoding: encoding));
  }

  /// Automatically authenticated and multi-tenant scoped DELETE request
  static Future<http.Response> delete(Uri uri, {Map<String, String>? headers, Object? body, Encoding? encoding}) async {
    final h = await getHeaders(headers);
    return _handleResponse(await http.delete(uri, headers: h, body: body, encoding: encoding));
  }

  static List<String> get _candidateHosts {
    if (_prodEnvUrl.isNotEmpty) {
      return [_prodEnvUrl, 'https://erp-system-ggdk.onrender.com'];
    }
    if (kIsWeb) {
      if (kDebugMode) {
        return [
          'http://localhost:5000',
          'https://erp-system-ggdk.onrender.com',
        ];
      }
      return [
        'https://erp-system-ggdk.onrender.com',
      ];
    }
    if (kDebugMode) {
      return [
        'http://localhost:5000',   // 1. Local PC Web / Desktop
        'http://127.0.0.1:5000',   // 2. Physical Android phone via USB (`adb reverse`)
        'http://10.0.2.2:5000',     // 3. Android Studio Virtual Emulator
        'http://192.168.1.19:5000', // 4. Direct Wi-Fi LAN IP
        'https://erp-system-ggdk.onrender.com', // 5. Cloud fallback if local server is not running
      ];
    }
    return [
      'https://erp-system-ggdk.onrender.com',
    ];
  }

  // 1. Company Registration (First-Time Setup)
  static Future<Map<String, dynamic>> asyncRegisterCompany(Map<String, dynamic> data) async {
    final hostsToTry = <String>[
      _currentHost,
      ..._candidateHosts.where((h) => h != _currentHost),
    ];

    String lastError = '';
    for (final host in hostsToTry) {
      try {
        final response = await http.post(
          Uri.parse('$host/api/auth/register-company'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(data),
        ).timeout(const Duration(seconds: 15)); // Render cold start needs generous timeout

        _currentHost = host;
        return jsonDecode(response.body);
      } catch (e) {
        lastError = e.toString();
      }
    }
    return {'success': false, 'message': 'Network Connection Error: $lastError'};
  }

  // 2. User Login
  static Future<Map<String, dynamic>> asyncLogin(String email, String password) async {
    final hostsToTry = <String>[
      _currentHost,
      ..._candidateHosts.where((h) => h != _currentHost),
    ];

    String lastError = '';
    for (final host in hostsToTry) {
      try {
        final response = await http.post(
          Uri.parse('$host/api/auth/login'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'email': email, 'password': password}),
        ).timeout(const Duration(seconds: 15)); // Render cold start needs generous timeout

        _currentHost = host;
        return jsonDecode(response.body);
      } catch (e) {
        lastError = e.toString();
      }
    }
    return {'success': false, 'message': 'Network Connection Error: $lastError'};
  }

  // 3. Forgot Password (Send OTP)
  static Future<Map<String, dynamic>> asyncForgotPassword(String email) async {
    final hostsToTry = <String>[
      _currentHost,
      ..._candidateHosts.where((h) => h != _currentHost),
    ];
    String lastError = '';
    for (final host in hostsToTry) {
      try {
        final response = await http.post(
          Uri.parse('$host/api/auth/forgot-password'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'email': email}),
        ).timeout(const Duration(seconds: 15));
        _currentHost = host;
        return jsonDecode(response.body);
      } catch (e) {
        lastError = e.toString();
      }
    }
    return {'success': false, 'message': 'Network Connection Error: $lastError'};
  }

  // 4. Reset Password (Verify OTP & Update Password)
  static Future<Map<String, dynamic>> asyncResetPassword(
    String email,
    String otp,
    String newPassword,
  ) async {
    final hostsToTry = <String>[
      _currentHost,
      ..._candidateHosts.where((h) => h != _currentHost),
    ];
    String lastError = '';
    for (final host in hostsToTry) {
      try {
        final response = await http.post(
          Uri.parse('$host/api/auth/reset-password'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'email': email,
            'otp': otp,
            'new_password': newPassword,
          }),
        ).timeout(const Duration(seconds: 15));
        _currentHost = host;
        return jsonDecode(response.body);
      } catch (e) {
        lastError = e.toString();
      }
    }
    return {'success': false, 'message': 'Network Connection Error: $lastError'};
  }
}
