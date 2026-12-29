import 'dart:convert';
import 'dart:io';

import 'package:get/get.dart';
import '../../../core/errors/exceptions.dart';
import '../../../core/logging/logging_service.dart';
import '../../../core/network/doh_http_client.dart';
import '../../authentication/services/auth_service.dart';
import '../models/admin_models.dart';

/// Remote service communicating with super-admin Firebase Cloud Functions.
class AdminRemoteService extends GetxService {
  static const String _envApiBaseUrl = String.fromEnvironment(
    'SUBSCRIPTION_API_BASE_URL',
    defaultValue: 'https://us-central1-stream-hub-fecfa.cloudfunctions.net',
  );

  final AuthService _authService;
  final LoggingService _logger;
  final HttpClient _httpClient;
  final String _functionsBaseUrl;

  AdminRemoteService({
    AuthService? authService,
    LoggingService? logger,
    HttpClient? httpClient,
    String? functionsBaseUrl,
  })  : _authService = authService ?? Get.find<AuthService>(),
        _logger = logger ??
            (Get.isRegistered<LoggingService>()
                ? Get.find<LoggingService>()
                : LoggingService()),
        _httpClient = httpClient ?? createDohAwareHttpClient(),
        _functionsBaseUrl = functionsBaseUrl ?? _envApiBaseUrl;

  @override
  void onClose() {
    _httpClient.close(force: true);
    super.onClose();
  }

  Future<AdminStats> fetchStats() async {
    final json = await _sendRequest(method: 'GET', path: 'adminGetStats');
    return AdminStats.fromJson(json);
  }

  Future<AdminUsersPage> listUsers({
    int limit = 50,
    String? pageToken,
  }) async {
    final query = <String, String>{
      'limit': limit.toString(),
      if (pageToken != null && pageToken.isNotEmpty) 'pageToken': pageToken,
    };
    final json = await _sendRequest(
      method: 'GET',
      path: 'adminListUsers',
      queryParameters: query,
    );
    final rawUsers = json['users'];
    final users = rawUsers is List
        ? rawUsers
            .whereType<Map<String, dynamic>>()
            .map(AdminUserRecord.fromJson)
            .toList(growable: false)
        : const <AdminUserRecord>[];
    final nextToken = json['nextPageToken'] as String?;
    return AdminUsersPage(
      users: users,
      nextPageToken: (nextToken != null && nextToken.isNotEmpty) ? nextToken : null,
    );
  }

  Future<AdminUserSubscription> grantSubscription({
    required String uid,
    required AdminGrantType grantType,
    int? days,
    String? reason,
  }) async {
    final body = <String, dynamic>{
      'uid': uid,
      'grantType': grantType.apiValue,
      if (grantType == AdminGrantType.days && days != null) 'days': days,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    };
    final json = await _sendRequest(
      method: 'POST',
      path: 'adminGrantSubscription',
      body: body,
    );
    final rawSub = json['subscription'];
    if (rawSub is! Map<String, dynamic>) {
      throw const NetworkException(
        message: 'Unexpected response from grant subscription endpoint.',
      );
    }
    return AdminUserSubscription.fromJson(rawSub);
  }

  Future<AdminUserSubscription> revokeSubscription({
    required String uid,
    String? reason,
  }) async {
    final body = <String, dynamic>{
      'uid': uid,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    };
    final json = await _sendRequest(
      method: 'POST',
      path: 'adminRevokeSubscription',
      body: body,
    );
    final rawSub = json['subscription'];
    if (rawSub is! Map<String, dynamic>) {
      throw const NetworkException(
        message: 'Unexpected response from revoke subscription endpoint.',
      );
    }
    return AdminUserSubscription.fromJson(rawSub);
  }

  Future<Map<String, dynamic>> _sendRequest({
    required String method,
    required String path,
    Map<String, String>? queryParameters,
    Map<String, dynamic>? body,
  }) async {
    final idToken = await _authService.getIdToken();
    if (idToken == null || idToken.isEmpty) {
      throw const AuthenticationException(
        message: 'Please sign in with your super-admin account.',
      );
    }

    final baseUri = Uri.parse('$_functionsBaseUrl/$path');
    final uri = queryParameters != null && queryParameters.isNotEmpty
        ? baseUri.replace(queryParameters: queryParameters)
        : baseUri;

    try {
      final request = method == 'POST'
          ? await _httpClient.postUrl(uri)
          : await _httpClient.getUrl(uri);
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');

      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }

      final response = await request.close().timeout(const Duration(seconds: 20));
      final rawText = await response.transform(utf8.decoder).join();
      final decoded = rawText.isNotEmpty ? jsonDecode(rawText) : <String, dynamic>{};
      final map = decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return map;
      }

      final serverError = map['error'] as String?;
      if (response.statusCode == 401) {
        throw AuthenticationException(
          message: serverError ?? 'Your session expired. Please sign in again.',
          code: '401',
        );
      }
      if (response.statusCode == 403) {
        throw AuthenticationException(
          message: serverError ?? 'Super admin privileges required.',
          code: '403',
        );
      }
      throw NetworkException(
        message: serverError ?? 'Request failed (HTTP ${response.statusCode}).',
        code: response.statusCode.toString(),
      );
    } on ApplicationException {
      rethrow;
    } on SocketException catch (e) {
      _logger.warning('Admin API network failure: $path', tag: 'AdminRemoteService', error: e);
      throw NetworkException(
        message: 'Network error while contacting admin server.',
        originalError: e,
      );
    } catch (e) {
      _logger.error('Admin API request failed: $path', tag: 'AdminRemoteService', error: e);
      throw NetworkException(
        message: 'Could not reach admin server.',
        originalError: e,
      );
    }
  }
}
