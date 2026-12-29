import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../../core/errors/exceptions.dart';
import '../../../core/logging/logging_service.dart';
import '../../authentication/services/auth_service.dart';
import '../models/admin_models.dart';
import '../repositories/admin_repository.dart';

class AdminController extends GetxController {
  final AdminRepository _repository;
  final AuthService _authService;
  final LoggingService _logger;

  AdminController({
    required AdminRepository repository,
    AuthService? authService,
    LoggingService? logger,
  })  : _repository = repository,
        _authService = authService ?? Get.find<AuthService>(),
        _logger = logger ??
            (Get.isRegistered<LoggingService>()
                ? Get.find<LoggingService>()
                : LoggingService());

  final RxBool isCheckingAccess = true.obs;
  final RxBool isAuthorized = false.obs;
  final RxBool isLoading = false.obs;
  final RxBool isLoadingMore = false.obs;
  final RxBool isMutating = false.obs;
  final RxString errorMessage = ''.obs;
  final RxString searchQuery = ''.obs;

  final Rxn<AdminStats> stats = Rxn<AdminStats>();
  final RxList<AdminUserRecord> users = <AdminUserRecord>[].obs;
  final RxnString nextPageToken = RxnString();

  List<AdminUserRecord> get filteredUsers {
    final query = searchQuery.value.trim().toLowerCase();
    if (query.isEmpty) return users;
    return users.where((u) {
      final email = (u.email ?? '').toLowerCase();
      final name = (u.displayName ?? '').toLowerCase();
      final uid = u.uid.toLowerCase();
      return email.contains(query) || name.contains(query) || uid.contains(query);
    }).toList(growable: false);
  }

  @override
  void onInit() {
    super.onInit();
    _verifyAndLoad();
  }

  Future<void> _verifyAndLoad() async {
    isCheckingAccess.value = true;
    final allowed = await _authService.refreshSuperAdminClaim(forceRefresh: true);
    isAuthorized.value = allowed;
    isCheckingAccess.value = false;
    if (!allowed) {
      errorMessage.value = 'Super admin privileges are required to view this screen.';
      return;
    }
    await refreshAll();
  }

  Future<void> refreshAll() async {
    if (!isAuthorized.value) return;
    isLoading.value = true;
    errorMessage.value = '';
    try {
      final results = await Future.wait<Object>([
        _repository.fetchStats(),
        _repository.listUsers(limit: 50),
      ]);
      stats.value = results[0] as AdminStats;
      final page = results[1] as AdminUsersPage;
      users.assignAll(page.users);
      nextPageToken.value = page.nextPageToken;
    } on ApplicationException catch (e) {
      errorMessage.value = e.message;
    } catch (e) {
      _logger.error('Failed to load admin dashboard', tag: 'AdminController', error: e);
      errorMessage.value = 'Failed to load admin dashboard data.';
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> loadMoreUsers() async {
    final token = nextPageToken.value;
    if (token == null || token.isEmpty || isLoadingMore.value) return;
    isLoadingMore.value = true;
    try {
      final page = await _repository.listUsers(limit: 50, pageToken: token);
      users.addAll(page.users);
      nextPageToken.value = page.nextPageToken;
    } on ApplicationException catch (e) {
      _showError(e.message);
    } catch (e) {
      _logger.error('Failed to load more users', tag: 'AdminController', error: e);
      _showError('Failed to load more users.');
    } finally {
      isLoadingMore.value = false;
    }
  }

  Future<void> grantSubscription({
    required AdminUserRecord user,
    required AdminGrantType grantType,
    int? days,
    String? reason,
  }) async {
    if (isMutating.value) return;
    isMutating.value = true;
    try {
      final updatedSub = await _repository.grantSubscription(
        uid: user.uid,
        grantType: grantType,
        days: days,
        reason: reason,
      );
      _replaceUserSubscription(user.uid, updatedSub);
      await _refreshStatsQuietly();
      Get.snackbar(
        'Access Granted',
        'Updated ${user.displayLabel} to ${updatedSub.planName}.',
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Colors.green.withValues(alpha: 0.9),
        colorText: Colors.white,
      );
    } on ApplicationException catch (e) {
      _showError(e.message);
    } catch (e) {
      _logger.error('Failed to grant subscription', tag: 'AdminController', error: e);
      _showError('Could not grant subscription.');
    } finally {
      isMutating.value = false;
    }
  }

  Future<void> revokeSubscription({
    required AdminUserRecord user,
    String? reason,
  }) async {
    if (isMutating.value) return;
    isMutating.value = true;
    try {
      final updatedSub = await _repository.revokeSubscription(
        uid: user.uid,
        reason: reason,
      );
      _replaceUserSubscription(user.uid, updatedSub);
      await _refreshStatsQuietly();
      Get.snackbar(
        'Access Revoked',
        'Revoked premium access for ${user.displayLabel}.',
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Colors.orange.withValues(alpha: 0.9),
        colorText: Colors.white,
      );
    } on ApplicationException catch (e) {
      _showError(e.message);
    } catch (e) {
      _logger.error('Failed to revoke subscription', tag: 'AdminController', error: e);
      _showError('Could not revoke subscription.');
    } finally {
      isMutating.value = false;
    }
  }

  void _replaceUserSubscription(String uid, AdminUserSubscription updatedSub) {
    final index = users.indexWhere((u) => u.uid == uid);
    if (index == -1) return;
    users[index] = users[index].copyWith(subscription: updatedSub);
  }

  Future<void> _refreshStatsQuietly() async {
    try {
      stats.value = await _repository.fetchStats();
    } catch (e) {
      _logger.warning('Failed to refresh admin stats', tag: 'AdminController', error: e);
    }
  }

  void _showError(String message) {
    Get.snackbar(
      'Admin Error',
      message,
      snackPosition: SnackPosition.BOTTOM,
      backgroundColor: Colors.redAccent.withValues(alpha: 0.9),
      colorText: Colors.white,
    );
  }
}
