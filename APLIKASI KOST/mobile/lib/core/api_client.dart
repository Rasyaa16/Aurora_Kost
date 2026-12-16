import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'network_error.dart';

class ApiException implements Exception {
  final int statusCode;
  final String code;
  final String message;
  final bool isNetworkError;
  final bool isUnauthorized;

  ApiException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.isNetworkError = false,
    this.isUnauthorized = false,
  });

  @override
  String toString() => message;
}

class ApiClient {
  ApiClient._();
  static final ApiClient instance = ApiClient._();

  static const String _prefBaseUrlKey = 'aurora_api_base_url';
  static const String _prefEnvBaseUrlKey = 'aurora_compiled_api_base_url';
  static const String _accessTokenKey = 'aurora_access_token';
  static const String _refreshTokenKey = 'aurora_refresh_token';

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();
  final http.Client _http = http.Client();

  String _baseUrl = _defaultBaseUrl();
  String? _accessToken;
  String? _refreshToken;
  VoidCallback? onSessionExpired;

  static const String _envBaseUrl =
      String.fromEnvironment('API_BASE_URL', defaultValue: '');

  static String _defaultBaseUrl() {
    if (_envBaseUrl.isNotEmpty) {
      return _envBaseUrl.replaceAll(RegExp(r'/+$'), '');
    }
    if (kIsWeb) return 'http://localhost:3000';
    if (defaultTargetPlatform == TargetPlatform.android) return 'http://10.0.2.2:3000';
    return 'http://localhost:3000';
  }

  String get baseUrl => _baseUrl;
  String? get accessToken => _accessToken;

  String resolveUrl(String? pathOrUrl) {
    if (pathOrUrl == null || pathOrUrl.isEmpty) return '';
    if (pathOrUrl.startsWith('http://') || pathOrUrl.startsWith('https://')) {
      return pathOrUrl;
    }
    return '$_baseUrl$pathOrUrl';
  }

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    if (_envBaseUrl.isNotEmpty) {
      final prevCompiled = prefs.getString(_prefEnvBaseUrlKey);
      if (prevCompiled != _envBaseUrl) {
        await prefs.setString(_prefEnvBaseUrlKey, _envBaseUrl);
        await prefs.remove(_prefBaseUrlKey);
      }
    }
    final savedUrl = prefs.getString(_prefBaseUrlKey);
    if (savedUrl != null && savedUrl.isNotEmpty) {
      _baseUrl = savedUrl;
    }
    try {
      _accessToken = await _secureStorage.read(key: _accessTokenKey);
      _refreshToken = await _secureStorage.read(key: _refreshTokenKey);
    } catch (_) {
      _accessToken = prefs.getString(_accessTokenKey);
      _refreshToken = prefs.getString(_refreshTokenKey);
    }
  }

  Future<void> setBaseUrl(String url) async {
    final trimmed = url.trim().replaceAll(RegExp(r'/+$'), '');
    _baseUrl = trimmed;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefBaseUrlKey, trimmed);
  }

  Future<void> saveTokens(String access, String refresh) async {
    _accessToken = access;
    _refreshToken = refresh;
    try {
      await _secureStorage.write(key: _accessTokenKey, value: access);
      await _secureStorage.write(key: _refreshTokenKey, value: refresh);
    } catch (_) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_accessTokenKey, access);
      await prefs.setString(_refreshTokenKey, refresh);
    }
  }

  Future<void> clearTokens() async {
    _accessToken = null;
    _refreshToken = null;
    try {
      await _secureStorage.delete(key: _accessTokenKey);
      await _secureStorage.delete(key: _refreshTokenKey);
    } catch (_) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_accessTokenKey);
      await prefs.remove(_refreshTokenKey);
    }
  }

  Map<String, String> authHeaders() {
    if (_accessToken == null || _accessToken!.isEmpty) return {};
    return {'Authorization': 'Bearer $_accessToken'};
  }

  Future<dynamic> get(String path, {Map<String, String>? query}) async {
    return _send('GET', path, query: query);
  }

  Future<dynamic> post(
    String path, {
    Object? body,
    Map<String, String>? headers,
  }) async {
    return _send('POST', path, body: body, extraHeaders: headers);
  }

  Future<dynamic> patch(String path, {Object? body}) async {
    return _send('PATCH', path, body: body);
  }

  Future<dynamic> put(String path, {Object? body}) async {
    return _send('PUT', path, body: body);
  }

  Future<dynamic> delete(String path) async {
    return _send('DELETE', path);
  }

  Future<dynamic> postMultipart(
    String path, {
    required Map<String, String> fields,
    String fileField = 'proof',
    Uint8List? fileBytes,
    String? fileName,
    List<({String field, Uint8List bytes, String filename})>? files,
    Map<String, String>? extraHeaders,
  }) async {
    return _sendMultipart(
      path,
      fields: fields,
      fileField: fileField,
      fileBytes: fileBytes,
      fileName: fileName,
      files: files,
      extraHeaders: extraHeaders,
      canRetryRefresh: true,
    );
  }

  Future<Uint8List> getBinary(String path) async {
    final uri = Uri.parse('$_baseUrl/api/v1$path');
    final resp = await _http
        .get(uri, headers: authHeaders())
        .timeout(const Duration(seconds: 20));
    if (resp.statusCode == 401 && await _tryRefresh()) {
      final retry = await _http
          .get(uri, headers: authHeaders())
          .timeout(const Duration(seconds: 20));
      if (retry.statusCode >= 200 && retry.statusCode < 300) {
        return retry.bodyBytes;
      }
      throw _parseError(retry);
    }
    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return resp.bodyBytes;
    }
    throw _parseError(resp);
  }

  Future<dynamic> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    Map<String, String>? extraHeaders,
    bool canRetryRefresh = true,
  }) async {
    final uri = Uri.parse('$_baseUrl/api/v1$path').replace(
      queryParameters: query == null || query.isEmpty ? null : query,
    );
    final headers = <String, String>{
      'Accept': 'application/json',
      ...authHeaders(),
      ...?extraHeaders,
    };
    if (body != null) {
      headers['Content-Type'] = 'application/json';
    }

    http.Response resp;
    try {
      final encoded = body != null ? jsonEncode(body) : null;
      switch (method) {
        case 'GET':
          resp = await _http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
          break;
        case 'POST':
          resp = await _http
              .post(uri, headers: headers, body: encoded)
              .timeout(const Duration(seconds: 15));
          break;
        case 'PATCH':
          resp = await _http
              .patch(uri, headers: headers, body: encoded)
              .timeout(const Duration(seconds: 15));
          break;
        case 'PUT':
          resp = await _http
              .put(uri, headers: headers, body: encoded)
              .timeout(const Duration(seconds: 15));
          break;
        case 'DELETE':
          resp = await _http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));
          break;
        default:
          throw UnsupportedError('HTTP method $method');
      }
    } on TimeoutException {
      throw ApiException(
        statusCode: 0,
        code: 'TIMEOUT',
        message: 'Waktu koneksi habis. Periksa jaringan Anda dan coba lagi.',
        isNetworkError: true,
      );
    } catch (e) {
      if (isSocketNetworkError(e) || e is http.ClientException) {
        throw ApiException(
          statusCode: 0,
          code: 'OFFLINE',
          message: 'Tidak dapat terhubung ke server Aurora Kost. Periksa koneksi internet/server.',
          isNetworkError: true,
        );
      }
      throw ApiException(
        statusCode: 0,
        code: 'NETWORK_ERROR',
        message: 'Gagal menghubungi server: $e',
        isNetworkError: true,
      );
    }

    if (resp.statusCode == 401 && canRetryRefresh && _refreshToken != null) {
      final refreshed = await _tryRefresh();
      if (refreshed) {
        return _send(
          method,
          path,
          query: query,
          body: body,
          extraHeaders: extraHeaders,
          canRetryRefresh: false,
        );
      } else {
        await clearTokens();
        onSessionExpired?.call();
        throw ApiException(
          statusCode: 401,
          code: 'SESSION_EXPIRED',
          message: 'Sesi login Anda telah berakhir. Silakan login kembali.',
          isUnauthorized: true,
        );
      }
    }

    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      if (resp.body.isEmpty) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is Map<String, dynamic> && decoded.containsKey('data')) {
        return decoded;
      }
      return decoded;
    }

    throw _parseError(resp);
  }

  Future<dynamic> _sendMultipart(
    String path, {
    required Map<String, String> fields,
    required String fileField,
    Uint8List? fileBytes,
    String? fileName,
    List<({String field, Uint8List bytes, String filename})>? files,
    Map<String, String>? extraHeaders,
    required bool canRetryRefresh,
  }) async {
    final uri = Uri.parse('$_baseUrl/api/v1$path');
    final req = http.MultipartRequest('POST', uri);
    req.headers.addAll({
      'Accept': 'application/json',
      ...authHeaders(),
      ...?extraHeaders,
    });
    req.fields.addAll(fields);

    if (fileBytes != null) {
      req.files.add(http.MultipartFile.fromBytes(
        fileField,
        fileBytes,
        filename: fileName ?? 'upload.jpg',
      ));
    }
    if (files != null) {
      for (final f in files) {
        req.files.add(http.MultipartFile.fromBytes(f.field, f.bytes, filename: f.filename));
      }
    }

    http.Response resp;
    try {
      final streamed = await req.send().timeout(const Duration(seconds: 45));
      resp = await http.Response.fromStream(streamed);
    } on TimeoutException {
      throw ApiException(
        statusCode: 0,
        code: 'UPLOAD_TIMEOUT',
        message: 'Upload gagal karena timeout. Pastikan koneksi stabil lalu coba lagi.',
        isNetworkError: true,
      );
    } catch (e) {
      if (isSocketNetworkError(e) || e is http.ClientException) {
        throw ApiException(
          statusCode: 0,
          code: 'OFFLINE',
          message: 'Koneksi terputus saat mengunggah file. Tidak ada transaksi yang dikirim.',
          isNetworkError: true,
        );
      }
      rethrow;
    }

    if (resp.statusCode == 401 && canRetryRefresh && _refreshToken != null) {
      final refreshed = await _tryRefresh();
      if (refreshed) {
        return _sendMultipart(
          path,
          fields: fields,
          fileField: fileField,
          fileBytes: fileBytes,
          fileName: fileName,
          files: files,
          extraHeaders: extraHeaders,
          canRetryRefresh: false,
        );
      } else {
        await clearTokens();
        onSessionExpired?.call();
        throw ApiException(
          statusCode: 401,
          code: 'SESSION_EXPIRED',
          message: 'Sesi telah berakhir. Silakan login ulang.',
          isUnauthorized: true,
        );
      }
    }

    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return jsonDecode(resp.body);
    }
    throw _parseError(resp);
  }

  Future<bool> _tryRefresh() async {
    if (_refreshToken == null || _refreshToken!.isEmpty) return false;
    try {
      final uri = Uri.parse('$_baseUrl/api/v1/auth/refresh');
      final resp = await _http
          .post(
            uri,
            headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
            body: jsonEncode({'refresh_token': _refreshToken}),
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200) {
        final json = jsonDecode(resp.body) as Map<String, dynamic>;
        final data = json['data'] as Map<String, dynamic>;
        await saveTokens(
          data['access_token'] as String,
          data['refresh_token'] as String,
        );
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  ApiException _parseError(http.Response resp) {
    try {
      final body = jsonDecode(resp.body) as Map<String, dynamic>;
      final err = body['error'] as Map<String, dynamic>?;
      return ApiException(
        statusCode: resp.statusCode,
        code: (err?['code'] as String?) ?? 'HTTP_${resp.statusCode}',
        message: (err?['message'] as String?) ?? 'Permintaan gagal (${resp.statusCode}).',
        isUnauthorized: resp.statusCode == 401,
      );
    } catch (_) {
      return ApiException(
        statusCode: resp.statusCode,
        code: 'HTTP_${resp.statusCode}',
        message: 'Terjadi kesalahan server (${resp.statusCode}).',
        isUnauthorized: resp.statusCode == 401,
      );
    }
  }
}
