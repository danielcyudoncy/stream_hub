import '../models/admin_models.dart';
import '../services/admin_remote_service.dart';

class AdminRepository {
  final AdminRemoteService _remoteService;

  AdminRepository({required AdminRemoteService remoteService})
      : _remoteService = remoteService;

  Future<AdminStats> fetchStats() => _remoteService.fetchStats();

  Future<AdminUsersPage> listUsers({
    int limit = 50,
    String? pageToken,
  }) =>
      _remoteService.listUsers(limit: limit, pageToken: pageToken);

  Future<AdminUserSubscription> grantSubscription({
    required String uid,
    required AdminGrantType grantType,
    int? days,
    String? reason,
  }) =>
      _remoteService.grantSubscription(
        uid: uid,
        grantType: grantType,
        days: days,
        reason: reason,
      );

  Future<AdminUserSubscription> revokeSubscription({
    required String uid,
    String? reason,
  }) =>
      _remoteService.revokeSubscription(
        uid: uid,
        reason: reason,
      );

  Future<AdminAuditLogsPage> fetchAuditLogs({
    int limit = 50,
    Object? startAfter,
  }) =>
      _remoteService.fetchAuditLogs(
        limit: limit,
        startAfter: startAfter,
      );
}
