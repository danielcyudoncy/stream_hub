import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import '../../core/constants/app_constants.dart';
import '../../core/errors/exceptions.dart';
import '../../core/logging/logging_service.dart';
import '../models/subscription/paystack_transaction_response.dart';
import '../models/subscription/subscription_model.dart';
import '../services/subscription_local_service.dart';
import '../services/subscription_remote_service.dart';

abstract class SubscriptionRepository {
  SubscriptionModel get currentSubscription;
  bool get isSubscribed;
  bool get isOwnerVip;
  Future<SubscriptionModel> getSubscription({bool forceRefresh = false});
  Stream<SubscriptionModel> watchSubscription();
  Future<PaystackInitResponse> initializeSubscription({required String email, String? planCode});
  Future<SubscriptionModel> verifyAndActivate({required String reference, required String email});
  Future<void> activateOwnerVip();
  Future<void> deactivateOwnerVip();
  Future<void> cancelSubscription();
  Future<String?> getManageLink();
  Future<void> refresh();
  Future<void> savePendingCheckout({required String reference, required String email});
  ({String reference, String email})? getPendingCheckout();
  Future<void> clearPendingCheckout();
  Future<void> clearLocalState();
}

class SubscriptionRepositoryImpl extends GetxService implements SubscriptionRepository {
  final SubscriptionLocalService _localService;
  final SubscriptionRemoteService _remoteService;
  final LoggingService _logger;

  final StreamController<SubscriptionModel> _subscriptionStreamController =
      StreamController<SubscriptionModel>.broadcast();

  SubscriptionModel _currentSubscription = SubscriptionModel.free(userId: '', email: '');
  StreamSubscription<User?>? _authSub;
  StreamSubscription<SubscriptionModel?>? _remoteSub;
  String? _watchingUserId;

  SubscriptionRepositoryImpl({
    SubscriptionLocalService? localService,
    SubscriptionRemoteService? remoteService,
    LoggingService? logger,
  })  : _localService = localService ?? Get.find<SubscriptionLocalService>(),
        _remoteService = remoteService ?? Get.find<SubscriptionRemoteService>(),
        _logger = logger ?? (Get.isRegistered<LoggingService>() ? Get.find<LoggingService>() : LoggingService());

  @override
  SubscriptionModel get currentSubscription => _currentSubscription;

  @override
  bool get isSubscribed => _currentSubscription.isPremium;

  @override
  bool get isOwnerVip => _currentSubscription.isOwnerVip;

  @override
  Stream<SubscriptionModel> watchSubscription() => _subscriptionStreamController.stream;

  @override
  void onInit() {
    super.onInit();
    _loadInitialState();
    _listenToAuthChanges();
    final initialUid = _getEffectiveUserId();
    if (initialUid != SubscriptionRemoteService.localUserId) {
      _startRemoteSubscriptionWatch(initialUid);
    }
  }

  void _startRemoteSubscriptionWatch(String userId) {
    if (userId == SubscriptionRemoteService.localUserId || _watchingUserId == userId) {
      return;
    }
    _stopRemoteSubscriptionWatch();
    _watchingUserId = userId;
    try {
      _remoteSub = _remoteService.watchFirestoreSubscription(userId).listen(
        (remoteModel) async {
          if (remoteModel == null) return;
          if (_watchingUserId != userId) return;
          await _localService.saveSubscription(remoteModel);
          _updateCurrent(remoteModel);
        },
        onError: (Object error) {
          _logger.warning(
            'Subscription stream error for $userId',
            tag: 'SubscriptionRepository',
            error: error,
          );
        },
      );
    } catch (e) {
      _logger.warning(
        'Could not start real-time subscription watch',
        tag: 'SubscriptionRepository',
        error: e,
      );
    }
  }

  void _stopRemoteSubscriptionWatch() {
    _remoteSub?.cancel();
    _remoteSub = null;
    _watchingUserId = null;
  }

  void _listenToAuthChanges() {
    try {
      if (Firebase.apps.isEmpty) return;
      _authSub?.cancel();
      _authSub = FirebaseAuth.instance.authStateChanges().listen((user) async {
        final nextUid = (user != null && user.uid.isNotEmpty)
            ? user.uid
            : SubscriptionRemoteService.localUserId;
        if (nextUid == SubscriptionRemoteService.localUserId) {
          _stopRemoteSubscriptionWatch();
          if (_currentSubscription.userId != SubscriptionRemoteService.localUserId) {
            await clearLocalState();
          }
          return;
        }
        _startRemoteSubscriptionWatch(nextUid);
        if (_currentSubscription.userId != nextUid) {
          await getSubscription(forceRefresh: true);
        }
      });
    } catch (_) {
      // Safe no-op when Firebase is unavailable (tests / offline desktop).
    }
  }

  Future<void> _loadInitialState() async {
    final userId = _getEffectiveUserId();
    final cached = await _localService.getSubscription();
    if (cached != null && cached.userId == userId) {
      _updateCurrent(cached);
    } else {
      if (cached != null && cached.userId != userId) {
        await _localService.clearSubscription(cached.userId);
      }
      // Do not mint local infinite trials; signed-in users claim their
      // one-time trial from the server Cloud Function in getSubscription().
      if (userId != SubscriptionRemoteService.localUserId) {
        final serverTrial = await _remoteService.grantTrialSubscription();
        if (serverTrial != null) {
          await _localService.saveSubscription(serverTrial);
          _updateCurrent(serverTrial);
          return;
        }
      }
      _updateCurrent(SubscriptionModel.free(userId: userId, email: ''));
    }
  }

  void _updateCurrent(SubscriptionModel model) {
    _currentSubscription = model;
    _subscriptionStreamController.add(model);
  }

  String _getEffectiveUserId() {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null && user.uid.isNotEmpty) {
        return user.uid;
      }
    } catch (_) {}
    return SubscriptionRemoteService.localUserId;
  }

  @override
  Future<SubscriptionModel> getSubscription({bool forceRefresh = false}) async {
    final userId = _getEffectiveUserId();

    // 1. Return cached instantly only if it belongs to the current user (no cross-user leak).
    if (!forceRefresh &&
        _currentSubscription.userId == userId &&
        _currentSubscription.status != SubscriptionStatus.none) {
      return _currentSubscription;
    }

    final local = await _localService.getSubscription();
    if (local != null && local.userId == userId) {
      _updateCurrent(local);
      if (!forceRefresh) return local;
    } else if (local != null && local.userId != userId) {
      await _localService.clearSubscription(local.userId);
    }

    // 2. Refresh from Firestore if signed in and available
    final isSignedIn = userId != SubscriptionRemoteService.localUserId;
    if (isSignedIn) {
      final remote = await _remoteService.fetchFromFirestore(userId);
      if (remote != null) {
        await _localService.saveSubscription(remote);
        _updateCurrent(remote);
        return remote;
      }

      // 3. Request one-time server-enforced 30-day free trial if none exists remotely.
      if (_currentSubscription.userId != userId ||
          _currentSubscription.status == SubscriptionStatus.none) {
        final serverTrial = await _remoteService.grantTrialSubscription();
        if (serverTrial != null) {
          await _localService.saveSubscription(serverTrial);
          _updateCurrent(serverTrial);
          return serverTrial;
        }
      }
    }

    if (_currentSubscription.userId != userId) {
      final freeSub = SubscriptionModel.free(userId: userId, email: '');
      _updateCurrent(freeSub);
      return freeSub;
    }

    return _currentSubscription;
  }

  @override
  Future<PaystackInitResponse> initializeSubscription({
    required String email,
    String? planCode,
  }) async {
    final userId = _getEffectiveUserId();
    _logger.info('Initializing subscription checkout for $email', tag: 'SubscriptionRepository');
    try {
      return await _remoteService.initializeSubscription(
        email: email,
        userId: userId,
        planCode: planCode ?? AppConstants.paystackDefaultPlanCode,
        amount: AppConstants.paystackDefaultPlanAmount,
      );
    } catch (e) {
      _logger.error('Failed to initialize subscription checkout', tag: 'SubscriptionRepository', error: e);
      rethrow;
    }
  }

  @override
  Future<SubscriptionModel> verifyAndActivate({
    required String reference,
    required String email,
  }) async {
    final userId = _getEffectiveUserId();
    _logger.info('Verifying and activating subscription (ref: $reference)', tag: 'SubscriptionRepository');
    try {
      final activeSub = await _remoteService.verifyAndBuildSubscription(
        reference: reference,
        userId: userId,
        email: email,
      );

      if (activeSub == null) {
        throw const ValidationException(message: 'Payment verification failed or transaction was not completed.');
      }

      await _localService.saveSubscription(activeSub);
      _updateCurrent(activeSub);
      _logger.info('Subscription successfully activated: ${activeSub.planName}', tag: 'SubscriptionRepository');
      return activeSub;
    } catch (e) {
      _logger.error('Error activating subscription', tag: 'SubscriptionRepository', error: e);
      if (e is ApplicationException) rethrow;
      throw UnknownException(originalError: e);
    }
  }

  @override
  Future<void> activateOwnerVip() async {
    if (!kDebugMode) {
      _logger.warning(
        'Ignored local Owner VIP activation in non-debug build',
        tag: 'SubscriptionRepository',
      );
      return;
    }
    final userId = _getEffectiveUserId();
    final ownerSub = SubscriptionModel.ownerVip(userId: userId);
    await _localService.saveSubscription(ownerSub);
    _updateCurrent(ownerSub);
    _logger.info('Owner Lifetime VIP activated locally (debug mode)', tag: 'SubscriptionRepository');
  }

  @override
  Future<void> deactivateOwnerVip() async {
    final userId = _getEffectiveUserId();
    final freeSub = SubscriptionModel.free(userId: userId, email: '');
    await _localService.saveSubscription(freeSub);
    _updateCurrent(freeSub);
    _logger.info('Deactivated Owner VIP; reverted to Free tier', tag: 'SubscriptionRepository');
  }

  @override
  Future<void> cancelSubscription() async {
    _logger.info('Cancelling subscription auto-renewal', tag: 'SubscriptionRepository');
    final subCode = _currentSubscription.subscriptionCode;
    if (subCode == null || subCode.isEmpty) {
      throw const ValidationException(
        message: 'Subscription details are still syncing. Please refresh status or use the manage link in your Paystack receipt email to cancel auto-renewal.',
      );
    }

    final disabled = await _remoteService.disableSubscription(
      subscriptionCode: subCode,
    );
    if (!disabled) {
      throw const NetworkException(
        message: 'Could not cancel recurring billing on Paystack. Please use the manage link in your receipt email.',
      );
    }

    final updated = _currentSubscription.copyWith(
      status: SubscriptionStatus.cancelled,
      isAutoRenewing: false,
      updatedAt: DateTime.now(),
    );
    await _localService.saveSubscription(updated);
    _updateCurrent(updated);
  }

  @override
  Future<void> savePendingCheckout({
    required String reference,
    required String email,
  }) =>
      _localService.savePendingCheckout(reference: reference, email: email);

  @override
  ({String reference, String email})? getPendingCheckout() =>
      _localService.getPendingCheckout();

  @override
  Future<void> clearPendingCheckout() => _localService.clearPendingCheckout();

  @override
  Future<void> clearLocalState() async {
    final prevUserId = _currentSubscription.userId;
    await _localService.clearSubscription(prevUserId.isNotEmpty ? prevUserId : null);
    _updateCurrent(SubscriptionModel.free(
      userId: SubscriptionRemoteService.localUserId,
      email: '',
    ));
  }

  @override
  Future<String?> getManageLink() async {
    final subCode = _currentSubscription.subscriptionCode;
    if (subCode == null || subCode.isEmpty) return null;
    return await _remoteService.getManageLink(subCode);
  }

  @override
  Future<void> refresh() async {
    await getSubscription(forceRefresh: true);
  }

  @override
  void onClose() {
    _stopRemoteSubscriptionWatch();
    _authSub?.cancel();
    _subscriptionStreamController.close();
    super.onClose();
  }
}
