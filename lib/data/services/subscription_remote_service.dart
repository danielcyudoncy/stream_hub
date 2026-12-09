import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:get/get.dart';
import '../../core/constants/app_constants.dart';
import '../../core/errors/exceptions.dart';
import '../../core/logging/logging_service.dart';
import '../../core/network/doh_http_client.dart';
import '../models/subscription/paystack_transaction_response.dart';
import '../models/subscription/subscription_model.dart';
import 'firebase_service.dart';
import 'paystack_service.dart';

/// Service responsible for remote operations: Paystack API & Cloud Firestore syncing.
class SubscriptionRemoteService extends GetxService {
  /// Fallback user ID used when no Firebase Auth user is signed in.
  static const String localUserId = 'local_user';
  static const String _envApiBaseUrl = String.fromEnvironment(
    'SUBSCRIPTION_API_BASE_URL',
    defaultValue: 'https://us-central1-stream-hub-fecfa.cloudfunctions.net',
  );

  final PaystackService _paystackService;
  final FirebaseService? _firebaseService;
  final FirebaseFirestore? _firestore;
  final String? Function()? _currentUserIdProvider;
  final LoggingService _logger;
  final HttpClient _httpClient;
  final String _functionsBaseUrl;

  SubscriptionRemoteService({
    PaystackService? paystackService,
    FirebaseService? firebaseService,
    FirebaseFirestore? firestore,
    String? Function()? currentUserIdProvider,
    LoggingService? logger,
    HttpClient? httpClient,
    String? functionsBaseUrl,
  })  : _paystackService = paystackService ?? (Get.isRegistered<PaystackService>() ? Get.find<PaystackService>() : PaystackService()),
        _firebaseService = firebaseService ?? (Get.isRegistered<FirebaseService>() ? Get.find<FirebaseService>() : null),
        _firestore = firestore,
        _currentUserIdProvider = currentUserIdProvider,
        _logger = logger ?? (Get.isRegistered<LoggingService>() ? Get.find<LoggingService>() : LoggingService()),
        _httpClient = httpClient ?? createDohAwareHttpClient(),
        _functionsBaseUrl = functionsBaseUrl ?? _envApiBaseUrl;

  @override
  void onClose() {
    _httpClient.close(force: true);
    super.onClose();
  }

  Future<String?> _getFirebaseIdToken() async {
    try {
      if (Firebase.apps.isEmpty) return null;
      return await FirebaseAuth.instance.currentUser?.getIdToken();
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _postCloudFunction(
    String functionName,
    Map<String, dynamic> body,
    String idToken,
  ) async {
    final uri = Uri.parse('$_functionsBaseUrl/$functionName');
    final request =
        await _httpClient.postUrl(uri).timeout(AppConstants.connectTimeout);
    request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
    request.add(utf8.encode(jsonEncode(body)));

    final response =
        await request.close().timeout(AppConstants.receiveTimeout);
    final raw = await utf8.decodeStream(response);
    final decoded = raw.isNotEmpty
        ? (jsonDecode(raw) as Map<String, dynamic>)
        : <String, dynamic>{};

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw NetworkException(
        message: decoded['error']?.toString() ??
            decoded['message']?.toString() ??
            'Subscription backend request failed',
        code: 'SUBSCRIPTION_API_${response.statusCode}',
      );
    }
    return decoded;
  }

  FirebaseFirestore? get _effectiveFirestore {
    if (!(_firebaseService?.isAvailable ?? false)) return null;
    try {
      return _firestore ?? FirebaseFirestore.instance;
    } catch (_) {
      return null;
    }
  }

  String? _currentAuthenticatedUserId() {
    final provider = _currentUserIdProvider;
    if (provider != null) {
      return provider();
    }
    try {
      if (Firebase.apps.isEmpty) return null;
      return FirebaseAuth.instance.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  /// Firestore rules under `users/{userId}` require `request.auth != null && request.auth.uid == userId`.
  /// Skip remote reads/writes for signed-out sessions (`local_user`) or mismatched UIDs.
  bool _canAccessRemoteUser(String userId) {
    if (userId.isEmpty || userId == localUserId) return false;
    final authUid = _currentAuthenticatedUserId();
    return authUid != null && authUid.isNotEmpty && authUid == userId;
  }

  /// Initiates a transaction on Paystack for the subscription plan.
  Future<PaystackInitResponse> initializeSubscription({
    required String email,
    required String userId,
    String? planCode,
    int? amount,
  }) async {
    final effectivePlan = planCode ?? AppConstants.paystackDefaultPlanCode;
    final effectiveAmount = amount ?? AppConstants.paystackDefaultPlanAmount;

    if (!_paystackService.isConfigured) {
      final idToken = await _getFirebaseIdToken();
      if (idToken != null && idToken.isNotEmpty) {
        final json = await _postCloudFunction(
          'initializePaystackTransaction',
          {
            'email': email,
            'amount': effectiveAmount,
            'planCode': effectivePlan,
          },
          idToken,
        );
        return PaystackInitResponse.fromJson(json);
      }
    }

    return await _paystackService.initializeTransaction(
      email: email,
      amount: effectiveAmount,
      planCode: effectivePlan,
      metadata: {
        'user_id': userId,
        'app': AppConstants.appName,
      },
    );
  }

  /// Verifies transaction on Paystack and converts it into a canonical [SubscriptionModel].
  Future<SubscriptionModel?> verifyAndBuildSubscription({
    required String reference,
    required String userId,
    required String email,
  }) async {
    if (!_paystackService.isConfigured) {
      final idToken = await _getFirebaseIdToken();
      if (idToken != null && idToken.isNotEmpty) {
        final json = await _postCloudFunction(
          'verifyPaystackTransaction',
          {'reference': reference},
          idToken,
        );
        final subMap = json['subscription'] as Map<String, dynamic>?;
        if (subMap != null) {
          return SubscriptionModel.fromJson(subMap);
        }
        return null;
      }
    }

    final verifyRes = await _paystackService.verifyTransaction(reference);
    if (!verifyRes.isSuccessful) {
      _logger.warning(
        'Transaction verification returned non-success status: ${verifyRes.transactionStatus}',
        tag: 'SubscriptionRemoteService',
      );
      return null;
    }

    final now = DateTime.now();
    // Default 30-day monthly cycle for PLN_e4jdnvxfa9khg47
    final expiryDate = now.add(const Duration(days: 30));

    final subscription = SubscriptionModel(
      userId: userId,
      email: email,
      status: SubscriptionStatus.active,
      tier: SubscriptionTier.premium,
      planCode: verifyRes.planCode ?? AppConstants.paystackDefaultPlanCode,
      planName: AppConstants.paystackDefaultPlanName,
      amount: verifyRes.amount ?? AppConstants.paystackDefaultPlanAmount,
      currency: verifyRes.currency ?? AppConstants.paystackDefaultPlanCurrency,
      interval: AppConstants.paystackDefaultPlanInterval,
      subscriptionCode: verifyRes.subscriptionCode,
      customerCode: verifyRes.customerCode,
      reference: reference,
      startDate: verifyRes.paidAt ?? now,
      expiryDate: expiryDate,
      createdAt: now,
      updatedAt: now,
      isAutoRenewing: true,
    );

    // Save to Firestore in background if available
    await syncToFirestore(subscription);

    return subscription;
  }

  /// Synchronizes subscription document to Firestore under users/{userId}/subscription
  Future<void> syncToFirestore(SubscriptionModel subscription) async {
    final firestore = _effectiveFirestore;
    if (firestore == null || !_canAccessRemoteUser(subscription.userId)) return;

    try {
      await firestore
          .collection('users')
          .doc(subscription.userId)
          .collection('subscription')
          .doc('current')
          .set(subscription.toJson(), SetOptions(merge: true));
      _logger.info('Subscription successfully synced to Firestore', tag: 'SubscriptionRemoteService');
    } catch (e) {
      _logger.warning('Failed to sync subscription to Firestore', tag: 'SubscriptionRemoteService', error: e);
    }
  }

  /// Reads remote subscription state from Firestore.
  Future<SubscriptionModel?> fetchFromFirestore(String userId) async {
    final firestore = _effectiveFirestore;
    if (firestore == null || !_canAccessRemoteUser(userId)) return null;

    try {
      final doc = await firestore
          .collection('users')
          .doc(userId)
          .collection('subscription')
          .doc('current')
          .get();

      if (doc.exists && doc.data() != null) {
        return SubscriptionModel.fromJson(doc.data()!);
      }
    } catch (e) {
      _logger.warning('Could not fetch subscription from Firestore', tag: 'SubscriptionRemoteService', error: e);
    }
    return null;
  }

  /// Disables recurring subscription via Paystack API if subscription code is present.
  Future<bool> disableSubscription({required String subscriptionCode, String? token}) async {
    try {
      if (!_paystackService.isConfigured) {
        final idToken = await _getFirebaseIdToken();
        if (idToken != null && idToken.isNotEmpty) {
          final json = await _postCloudFunction(
            'disablePaystackSubscription',
            {
              'code': subscriptionCode,
              if (token != null && token.isNotEmpty) 'token': token,
            },
            idToken,
          );
          return json['success'] == true;
        }
      }
      return await _paystackService.disableSubscription(code: subscriptionCode, token: token);
    } catch (e) {
      _logger.warning('Failed to disable subscription via Paystack', tag: 'SubscriptionRemoteService', error: e);
      return false;
    }
  }

  /// Generates a customer management link on Paystack.
  Future<String?> getManageLink(String subscriptionCode) async {
    try {
      if (!_paystackService.isConfigured) {
        final idToken = await _getFirebaseIdToken();
        if (idToken != null && idToken.isNotEmpty) {
          final json = await _postCloudFunction(
            'getPaystackManageLink',
            {'code': subscriptionCode},
            idToken,
          );
          return json['link'] as String?;
        }
      }
      return await _paystackService.fetchSubscriptionManageLink(subscriptionCode);
    } catch (e) {
      _logger.warning('Failed to fetch manage link from Paystack', tag: 'SubscriptionRemoteService', error: e);
      return null;
    }
  }
}
