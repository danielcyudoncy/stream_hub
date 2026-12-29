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
  })  : _firebaseService = firebaseService ?? (Get.isRegistered<FirebaseService>() ? Get.find<FirebaseService>() : null),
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

  /// Initiates a transaction on Paystack via the authenticated Cloud Function.
  /// Pricing and currency are determined strictly by the server-side plan catalog.
  Future<PaystackInitResponse> initializeSubscription({
    required String email,
    required String userId,
    String? planCode,
    int? amount,
  }) async {
    final effectivePlan = planCode ?? AppConstants.paystackDefaultPlanCode;
    final idToken = await _getFirebaseIdToken();
    if (idToken == null || idToken.isEmpty) {
      throw const AuthenticationException(
        message: 'Please sign in before starting a subscription checkout.',
        code: 'AUTH_REQUIRED',
      );
    }

    final json = await _postCloudFunction(
      'initializePaystackTransaction',
      {
        'email': email,
        'planCode': effectivePlan,
      },
      idToken,
    );
    return PaystackInitResponse.fromJson(json);
  }

  /// Verifies a Paystack transaction via the authenticated Cloud Function and
  /// returns the server-persisted [SubscriptionModel].
  Future<SubscriptionModel?> verifyAndBuildSubscription({
    required String reference,
    required String userId,
    required String email,
  }) async {
    final idToken = await _getFirebaseIdToken();
    if (idToken == null || idToken.isEmpty) {
      throw const AuthenticationException(
        message: 'Please sign in before verifying a payment.',
        code: 'AUTH_REQUIRED',
      );
    }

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

  /// Requests a one-time server-enforced 30-day free trial for the signed-in user.
  Future<SubscriptionModel?> grantTrialSubscription() async {
    final idToken = await _getFirebaseIdToken();
    if (idToken == null || idToken.isEmpty) return null;

    try {
      final json = await _postCloudFunction(
        'grantTrialSubscription',
        const <String, dynamic>{},
        idToken,
      );
      final subMap = json['subscription'] as Map<String, dynamic>?;
      if (subMap != null) {
        return SubscriptionModel.fromJson(subMap);
      }
      return null;
    } catch (e) {
      _logger.warning(
        'Failed to request server trial subscription',
        tag: 'SubscriptionRemoteService',
        error: e,
      );
      return null;
    }
  }

  /// Deprecated: Firestore security rules deny client writes to
  /// `/users/{userId}/subscription/{document=**}`. All writes happen server-side
  /// via Cloud Functions / Paystack webhooks.
  Future<void> syncToFirestore(SubscriptionModel subscription) async {
    _logger.debug(
      'Skipping client Firestore write for subscription (server-managed)',
      tag: 'SubscriptionRemoteService',
    );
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

  /// Streams real-time subscription updates from Firestore for [userId].
  ///
  /// Returns an empty stream when Firestore is unavailable or the caller is not
  /// authorized to read [userId]'s subscription document.
  Stream<SubscriptionModel?> watchFirestoreSubscription(String userId) {
    final firestore = _effectiveFirestore;
    if (firestore == null || !_canAccessRemoteUser(userId)) {
      return const Stream<SubscriptionModel?>.empty();
    }

    return firestore
        .collection('users')
        .doc(userId)
        .collection('subscription')
        .doc('current')
        .snapshots()
        .map((doc) {
          if (!doc.exists || doc.data() == null) return null;
          return SubscriptionModel.fromJson(doc.data()!);
        })
        .handleError((Object error) {
          _logger.warning(
            'Real-time subscription listener error',
            tag: 'SubscriptionRemoteService',
            error: error,
          );
        });
  }

  /// Disables recurring subscription via Cloud Function using the user's
  /// server-stored subscription code and Paystack email_token.
  Future<bool> disableSubscription({required String subscriptionCode, String? token}) async {
    try {
      final idToken = await _getFirebaseIdToken();
      if (idToken == null || idToken.isEmpty) {
        return false;
      }
      final json = await _postCloudFunction(
        'disablePaystackSubscription',
        {
          if (token != null && token.isNotEmpty) 'token': token,
        },
        idToken,
      );
      return json['success'] == true;
    } catch (e) {
      _logger.warning('Failed to disable subscription via Paystack', tag: 'SubscriptionRemoteService', error: e);
      return false;
    }
  }

  /// Generates a customer management link via Cloud Function.
  Future<String?> getManageLink(String subscriptionCode) async {
    try {
      final idToken = await _getFirebaseIdToken();
      if (idToken == null || idToken.isEmpty) {
        return null;
      }
      final json = await _postCloudFunction(
        'getPaystackManageLink',
        const <String, dynamic>{},
        idToken,
      );
      return json['link'] as String?;
    } catch (e) {
      _logger.warning('Failed to fetch manage link from Paystack', tag: 'SubscriptionRemoteService', error: e);
      return null;
    }
  }
}
