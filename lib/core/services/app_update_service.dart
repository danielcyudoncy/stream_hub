import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/models/app_update_info.dart';
import '../../shared/dialogs/app_update_dialog.dart';
import '../constants/app_constants.dart';
import '../helpers/platform_helper.dart';
import '../logging/logging_service.dart';
import '../routes/app_routes.dart';

enum AppUpdateStatus {
  idle,
  checking,
  updateAvailable,
  upToDate,
  downloading,
  downloaded,
  installing,
  error,
}

/// Global owner of app update discovery, real-time Remote Config listening,
/// FCM topic subscription for closed-app notifications, lifecycle resume checks,
/// APK download/checksum verification, and Android installer handoff.
class AppUpdateService extends GetxService with WidgetsBindingObserver {
  final LoggingService? _logger;
  final FirebaseRemoteConfig? _remoteConfig;
  static const MethodChannel _platformChannel =
      MethodChannel('stream_hub/app_update');

  static const Duration _resumeCheckCooldown = Duration(minutes: 2);
  static const Duration _releaseFetchInterval = Duration(minutes: 15);

  final Rx<AppUpdateStatus> status = AppUpdateStatus.idle.obs;
  final Rxn<AppUpdateInfo> updateInfo = Rxn<AppUpdateInfo>();
  final RxDouble downloadProgress = 0.0.obs;
  final RxString downloadStatusMessage = ''.obs;
  final RxString errorMessage = ''.obs;
  final RxString currentVersion = AppConstants.appVersion.obs;
  final RxInt currentBuildNumber = int.parse(AppConstants.appBuildNumber).obs;
  final RxnString lastDownloadedApkPath = RxnString();

  HttpClientRequest? _activeDownloadRequest;
  IOSink? _activeDownloadSink;
  bool _isCancelled = false;

  Future<void>? _appInfoFuture;
  Future<AppUpdateInfo?>? _inFlightCheck;
  StreamSubscription<RemoteConfigUpdate>? _remoteConfigUpdateSub;
  StreamSubscription<RemoteMessage>? _fcmForegroundSub;
  StreamSubscription<RemoteMessage>? _fcmOpenedSub;
  bool _isDialogShowing = false;
  bool _monitoringStarted = false;
  bool _observerAttached = false;
  DateTime? _lastResumeCheckAt;

  AppUpdateService({
    LoggingService? logger,
    FirebaseRemoteConfig? remoteConfig,
  })  : _logger = logger ??
            (Get.isRegistered<LoggingService>()
                ? Get.find<LoggingService>()
                : null),
        _remoteConfig = remoteConfig;

  @override
  void onInit() {
    super.onInit();
    _appInfoFuture = _loadCurrentAppInfo();
    try {
      WidgetsBinding.instance.addObserver(this);
      _observerAttached = true;
    } catch (_) {
      // Safe in pure unit tests without a widget binding.
    }
    unawaited(startRealtimeMonitoring());
  }

  @override
  void onClose() {
    if (_observerAttached) {
      WidgetsBinding.instance.removeObserver(this);
      _observerAttached = false;
    }
    _remoteConfigUpdateSub?.cancel();
    _remoteConfigUpdateSub = null;
    _fcmForegroundSub?.cancel();
    _fcmForegroundSub = null;
    _fcmOpenedSub?.cancel();
    _fcmOpenedSub = null;
    super.onClose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (_isDialogShowing || status.value == AppUpdateStatus.downloading) {
      return;
    }
    final now = DateTime.now();
    if (_lastResumeCheckAt != null &&
        now.difference(_lastResumeCheckAt!) < _resumeCheckCooldown) {
      return;
    }
    _lastResumeCheckAt = now;
    unawaited(checkAndPrompt(silent: true));
  }

  /// Ensures `PackageInfo.fromPlatform()` has completed before any version
  /// comparison runs, eliminating races against stale `AppConstants` fallbacks.
  Future<void> _ensureAppInfoLoaded() async {
    _appInfoFuture ??= _loadCurrentAppInfo();
    await _appInfoFuture;
  }

  /// Normalizes Flutter Android `--split-per-abi` versionCode offsets
  /// (`+1000` armeabi-v7a, `+2000` arm64-v8a, `+3000` x86, `+4000` x86_64)
  /// back to the logical pubspec build number so comparisons against a single
  /// Remote Config `latest_version_code` stay accurate across all APKs.
  static int normalizeBuildNumber(int rawBuild) {
    if (rawBuild >= 1000) {
      final normalized = rawBuild % 1000;
      if (normalized > 0) return normalized;
    }
    return rawBuild;
  }

  Future<void> _loadCurrentAppInfo() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.isNotEmpty) {
        currentVersion.value = info.version;
      }
      final parsedBuild = int.tryParse(info.buildNumber);
      if (parsedBuild != null && parsedBuild > 0) {
        final normalizedBuild = normalizeBuildNumber(parsedBuild);
        currentBuildNumber.value = normalizedBuild;
        _logger?.info(
          'Current application version: ${currentVersion.value}+$normalizedBuild (rawBuild=$parsedBuild)',
          tag: 'AppUpdateService',
        );
        return;
      }
      _logger?.info(
        'Current application version: ${currentVersion.value}+${currentBuildNumber.value}',
        tag: 'AppUpdateService',
      );
    } catch (e) {
      _logger?.warning(
        'Failed to read PackageInfo; using fallback ${currentVersion.value}+${currentBuildNumber.value}',
        tag: 'AppUpdateService',
        error: e,
      );
    }
  }

  /// Starts real-time update monitoring:
  /// 1. Subscribes to Firebase Remote Config `onConfigUpdated`.
  /// 2. Subscribes to FCM `app_updates` topic and tap/foreground handlers.
  /// 3. Performs an initial non-blocking check once the first frame is ready.
  Future<void> startRealtimeMonitoring() async {
    if (_monitoringStarted) return;
    _monitoringStarted = true;

    await _ensureAppInfoLoaded();

    if (Firebase.apps.isEmpty) {
      _logger?.info(
        'Firebase not initialized yet; skipping real-time update listeners.',
        tag: 'AppUpdateService',
      );
      return;
    }

    _attachRemoteConfigListener();
    unawaited(_setupFcmUpdateNotifications());

    // Defer the initial prompt until the UI frame & navigator leave /splash.
    try {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(checkAndPrompt(silent: true));
      });
    } catch (_) {}
  }

  void _attachRemoteConfigListener() {
    if (_remoteConfigUpdateSub != null) return;
    if (kIsWeb || Platform.isWindows || Platform.isLinux) return;

    try {
      final remoteConfig = _remoteConfig ?? FirebaseRemoteConfig.instance;
      _remoteConfigUpdateSub = remoteConfig.onConfigUpdated.listen(
        (RemoteConfigUpdate event) async {
          _logger?.info(
            'Real-time Remote Config update received (keys: ${event.updatedKeys.join(", ")})',
            tag: 'AppUpdateService',
          );
          try {
            await remoteConfig.activate();
            final info = await _evaluateRemoteConfig(
              remoteConfig,
              source: 'remote_config_realtime',
            );
            if (info != null) {
              await presentUpdateIfNeeded(info);
            }
          } catch (e) {
            _logger?.warning(
              'Failed to activate real-time Remote Config update',
              tag: 'AppUpdateService',
              error: e,
            );
          }
        },
        onError: (Object error) {
          _logger?.warning(
            'Remote Config real-time listener error',
            tag: 'AppUpdateService',
            error: error,
          );
        },
      );
      _logger?.info(
        'Subscribed to Firebase Remote Config real-time updates.',
        tag: 'AppUpdateService',
      );
    } catch (e) {
      _logger?.warning(
        'Could not attach Remote Config real-time listener',
        tag: 'AppUpdateService',
        error: e,
      );
    }
  }

  Future<void> _setupFcmUpdateNotifications() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) {
      return;
    }

    try {
      final messaging = FirebaseMessaging.instance;

      // Request notification permission on Android 13+ / iOS (non-blocking).
      try {
        final settings = await messaging.requestPermission(
          alert: true,
          badge: true,
          sound: true,
        );
        _logger?.info(
          'FCM notification permission status: ${settings.authorizationStatus.name}',
          tag: 'AppUpdateService',
        );
      } catch (e) {
        _logger?.warning(
          'FCM permission request failed',
          tag: 'AppUpdateService',
          error: e,
        );
      }

      // Subscribe all devices to the app_updates broadcast topic.
      await messaging.subscribeToTopic(AppConstants.fcmTopicAppUpdates);
      _logger?.info(
        'Subscribed to FCM topic "${AppConstants.fcmTopicAppUpdates}".',
        tag: 'AppUpdateService',
      );

      _fcmForegroundSub ??= FirebaseMessaging.onMessage.listen((message) {
        if (_isAppUpdateMessage(message)) {
          _logger?.info(
            'Received foreground FCM app_update notification.',
            tag: 'AppUpdateService',
          );
          unawaited(checkAndPrompt(silent: true, forceRefresh: true));
        }
      });

      _fcmOpenedSub ??=
          FirebaseMessaging.onMessageOpenedApp.listen((message) {
        if (_isAppUpdateMessage(message)) {
          _logger?.info(
            'App opened from background via app_update notification.',
            tag: 'AppUpdateService',
          );
          unawaited(
            checkAndPrompt(
              silent: true,
              forceRefresh: true,
              ignoreDismissed: true,
            ),
          );
        }
      });

      // Handle cold-start tap from a terminated-state update notification.
      final initialMessage = await messaging.getInitialMessage();
      if (initialMessage != null && _isAppUpdateMessage(initialMessage)) {
        _logger?.info(
          'App cold-started from app_update notification.',
          tag: 'AppUpdateService',
        );
        unawaited(
          checkAndPrompt(
            silent: true,
            forceRefresh: true,
            ignoreDismissed: true,
          ),
        );
      }
    } catch (e) {
      _logger?.warning(
        'Failed to initialize FCM update notifications',
        tag: 'AppUpdateService',
        error: e,
      );
    }
  }

  bool _isAppUpdateMessage(RemoteMessage message) {
    final type = message.data['type']?.toString().trim().toLowerCase();
    return type == 'app_update';
  }

  /// Checks for an update and immediately displays [AppUpdateDialog] if one is
  /// available and not suppressed by an optional dismissal.
  Future<void> checkAndPrompt({
    bool silent = true,
    bool forceRefresh = false,
    bool ignoreDismissed = false,
  }) async {
    final info = await checkForUpdate(
      silent: silent,
      forceRefresh: forceRefresh,
    );
    if (info != null) {
      await presentUpdateIfNeeded(info, ignoreDismissed: ignoreDismissed);
    }
  }

  /// Displays [AppUpdateDialog] once the app has left `/splash` and a
  /// navigator overlay is available, without stacking duplicate dialogs.
  Future<void> presentUpdateIfNeeded(
    AppUpdateInfo info, {
    bool ignoreDismissed = false,
  }) async {
    if (_isDialogShowing) return;

    if (!info.forceUpdate &&
        !ignoreDismissed &&
        isVersionDismissed(info.buildNumber)) {
      _logger?.info(
        'Optional update build ${info.buildNumber} was previously dismissed by user; skipping prompt.',
        tag: 'AppUpdateService',
      );
      return;
    }

    // Wait for splash navigation (Get.offAllNamed) to finish so the update
    // dialog is not immediately destroyed by route replacement.
    final ready = await _waitForReadyNavigator();
    if (!ready) {
      _logger?.warning(
        'Cannot display AppUpdateDialog yet: navigator not ready after splash.',
        tag: 'AppUpdateService',
      );
      return;
    }

    if (_isDialogShowing) return;
    _isDialogShowing = true;
    try {
      await AppUpdateDialog.show(updateInfo: info);
    } finally {
      _isDialogShowing = false;
    }
  }

  Future<bool> _waitForReadyNavigator() async {
    const maxAttempts = 25; // up to ~10s
    for (var i = 0; i < maxAttempts; i++) {
      final hasContext = Get.overlayContext != null || Get.context != null;
      final route = Get.currentRoute;
      final onSplash = route.isEmpty || route == AppRoutes.splash;
      if (hasContext && !onSplash) {
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    return (Get.overlayContext != null || Get.context != null) &&
        Get.currentRoute != AppRoutes.splash;
  }

  /// Records that the user dismissed an optional update for [buildNumber].
  /// Forced updates ignore this value.
  Future<void> dismissOptionalUpdate(int buildNumber) async {
    try {
      final box = Hive.isBoxOpen(AppConstants.boxSettings)
          ? Hive.box(AppConstants.boxSettings)
          : await Hive.openBox(AppConstants.boxSettings);
      await box.put(AppConstants.keyDismissedUpdateBuild, buildNumber);
      _logger?.info(
        'Dismissed optional update notification for build $buildNumber.',
        tag: 'AppUpdateService',
      );
    } catch (e) {
      _logger?.warning(
        'Failed to persist dismissed update build',
        tag: 'AppUpdateService',
        error: e,
      );
    }
  }

  bool isVersionDismissed(int buildNumber) {
    try {
      if (!Hive.isBoxOpen(AppConstants.boxSettings)) return false;
      final saved = Hive.box(AppConstants.boxSettings)
          .get(AppConstants.keyDismissedUpdateBuild);
      final dismissedBuild = saved is int
          ? saved
          : int.tryParse(saved?.toString() ?? '') ?? 0;
      return dismissedBuild >= buildNumber;
    } catch (_) {
      return false;
    }
  }

  /// Checks for an update.
  /// 1. Always awaits `PackageInfo` first so comparisons are accurate.
  /// 2. Tries Firebase Remote Config first (unless [forceHttp]).
  /// 3. Falls back to HTTP JSON manifest at [customManifestUrl] or
  ///    [AppConstants.defaultUpdateManifestUrl].
  ///
  /// When [forceRefresh] is true, bypasses the Remote Config fetch interval
  /// (use for manual Settings checks or FCM push wakeups).
  Future<AppUpdateInfo?> checkForUpdate({
    String? customManifestUrl,
    bool silent = false,
    bool forceHttp = false,
    bool forceRefresh = false,
  }) async {
    final existing = _inFlightCheck;
    if (existing != null && !forceRefresh) {
      _logger?.info(
        'Update check already in progress; awaiting in-flight result.',
        tag: 'AppUpdateService',
      );
      return await existing;
    }

    final future = _runUpdateCheck(
      customManifestUrl: customManifestUrl,
      silent: silent,
      forceHttp: forceHttp,
      forceRefresh: forceRefresh,
    );
    _inFlightCheck = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightCheck, future)) {
        _inFlightCheck = null;
      }
    }
  }

  Future<AppUpdateInfo?> _runUpdateCheck({
    String? customManifestUrl,
    bool silent = false,
    bool forceHttp = false,
    bool forceRefresh = false,
  }) async {
    status.value = AppUpdateStatus.checking;
    errorMessage.value = '';

    await _ensureAppInfoLoaded();

    if (!forceHttp) {
      try {
        final rcInfo = await _checkViaRemoteConfig(
          forceRefresh: forceRefresh,
        );
        if (rcInfo != null) {
          return rcInfo;
        }
        if (status.value == AppUpdateStatus.upToDate) {
          return null;
        }
      } catch (e) {
        _logger?.warning(
          'Firebase Remote Config check error; falling back to HTTP manifest',
          tag: 'AppUpdateService',
          error: e,
        );
      }
    }

    return await _checkViaHttp(customManifestUrl, silent: silent);
  }

  /// Checks Firebase Remote Config for update metadata.
  Future<AppUpdateInfo?> _checkViaRemoteConfig({
    bool forceRefresh = false,
  }) async {
    if (Firebase.apps.isEmpty) {
      _logger?.info(
        'Firebase is not initialized; skipping Remote Config check.',
        tag: 'AppUpdateService',
      );
      return null;
    }

    try {
      final remoteConfig = _remoteConfig ?? FirebaseRemoteConfig.instance;
      final fetchInterval = (kDebugMode || forceRefresh)
          ? Duration.zero
          : _releaseFetchInterval;

      await remoteConfig.setConfigSettings(
        RemoteConfigSettings(
          fetchTimeout: const Duration(seconds: 10),
          minimumFetchInterval: fetchInterval,
        ),
      );

      await remoteConfig.setDefaults(<String, dynamic>{
        AppConstants.keyRemoteConfigLatestVersionCode: 0,
        AppConstants.keyRemoteConfigLatestVersionName: '',
        AppConstants.keyRemoteConfigMinSupportedVersionCode: 0,
        AppConstants.keyRemoteConfigApkDownloadUrl: '',
        AppConstants.keyRemoteConfigReleaseNotes: '',
        AppConstants.keyRemoteConfigForceUpdate: false,
        AppConstants.keyRemoteConfigApkFileSize: 0,
        AppConstants.keyRemoteConfigApkSha256: '',
        AppConstants.keyRemoteConfigMacosDownloadUrl: '',
        AppConstants.keyRemoteConfigMacosFileSize: 0,
      });

      final updated = await remoteConfig.fetchAndActivate();
      _logger?.info(
        'Remote Config fetchAndActivate=$updated (lastFetchStatus=${remoteConfig.lastFetchStatus.name}, forceRefresh=$forceRefresh)',
        tag: 'AppUpdateService',
      );

      return await _evaluateRemoteConfig(
        remoteConfig,
        source: 'remote_config_fetch',
      );
    } catch (e) {
      _logger?.warning(
        'Remote Config update check failed; falling back to HTTP manifest',
        tag: 'AppUpdateService',
        error: e,
      );
      return null;
    }
  }

  Future<AppUpdateInfo?> _evaluateRemoteConfig(
    FirebaseRemoteConfig remoteConfig, {
    required String source,
  }) async {
    await _ensureAppInfoLoaded();

    final latestBuildNumber = _getRemoteConfigInt(
      remoteConfig,
      [
        AppConstants.keyRemoteConfigLatestVersionCode,
        'version_code',
        'build_number',
      ],
    );
    final apkUrl = _getRemoteConfigString(
      remoteConfig,
      [AppConstants.keyRemoteConfigApkDownloadUrl, 'download_url', 'apk_url'],
    );

    if (latestBuildNumber <= 0 || apkUrl.isEmpty) {
      _logger?.warning(
        '[$source] Remote Config missing active update params (build=$latestBuildNumber, urlEmpty=${apkUrl.isEmpty}); falling back to HTTP.',
        tag: 'AppUpdateService',
      );
      return null;
    }

    final latestVersionName = _getRemoteConfigString(
      remoteConfig,
      [
        AppConstants.keyRemoteConfigLatestVersionName,
        'version_name',
        'latest_version',
        'version',
      ],
    );
    final minSupportedBuild = _getRemoteConfigInt(
      remoteConfig,
      [
        AppConstants.keyRemoteConfigMinSupportedVersionCode,
        'min_version_code',
        'min_supported_build',
      ],
    );
    final rawNotes = _getRemoteConfigString(
      remoteConfig,
      [AppConstants.keyRemoteConfigReleaseNotes, 'release_notes'],
    );
    final forceUpdateConfig = _getRemoteConfigBool(
      remoteConfig,
      [AppConstants.keyRemoteConfigForceUpdate, 'force_update'],
    );
    final fileSize = _getRemoteConfigInt(
      remoteConfig,
      [AppConstants.keyRemoteConfigApkFileSize, 'file_size'],
    );
    final sha256Hash = _getRemoteConfigString(
      remoteConfig,
      [AppConstants.keyRemoteConfigApkSha256, 'sha256'],
    );
    final macosUrl = _getRemoteConfigString(
      remoteConfig,
      [AppConstants.keyRemoteConfigMacosDownloadUrl, 'macos_url', 'dmg_url'],
    );
    final macosFileSize = _getRemoteConfigInt(
      remoteConfig,
      [AppConstants.keyRemoteConfigMacosFileSize, 'dmg_file_size'],
    );

    final installedBuild = normalizeBuildNumber(currentBuildNumber.value);
    final isNewer = latestBuildNumber > installedBuild;
    if (!isNewer) {
      updateInfo.value = null;
      status.value = AppUpdateStatus.upToDate;
      _logger?.info(
        '[$source] Up to date (installed=$installedBuild, remote=$latestBuildNumber).',
        tag: 'AppUpdateService',
      );
      return null;
    }

    final isForced =
        forceUpdateConfig || (minSupportedBuild > installedBuild);
    final info = AppUpdateInfo(
      latestVersion: latestVersionName.isNotEmpty
          ? latestVersionName
          : '$latestBuildNumber',
      buildNumber: latestBuildNumber,
      minSupportedBuild: minSupportedBuild,
      apkUrl: apkUrl,
      releaseNotes: _parseReleaseNotes(rawNotes),
      forceUpdate: isForced,
      fileSize: fileSize > 0 ? fileSize : null,
      sha256: sha256Hash.isNotEmpty ? sha256Hash : null,
      macosDownloadUrl: macosUrl.isNotEmpty ? macosUrl : null,
      macosFileSize: macosFileSize > 0 ? macosFileSize : null,
    );

    updateInfo.value = info;
    status.value = AppUpdateStatus.updateAvailable;
    _logger?.info(
      '[$source] Update available: v${info.latestVersion} (build ${info.buildNumber}, installed=${currentBuildNumber.value}, force=$isForced).',
      tag: 'AppUpdateService',
    );
    return info;
  }

  int _getRemoteConfigInt(FirebaseRemoteConfig rc, List<String> keys) {
    for (final key in keys) {
      try {
        final val = rc.getInt(key);
        if (val > 0) return val;
      } catch (e) {
        _logger?.debug('Remote Config getInt failed for $key: $e', tag: 'AppUpdateService');
      }
      try {
        final strVal = rc.getString(key).trim();
        final parsed = int.tryParse(strVal);
        if (parsed != null && parsed > 0) return parsed;
      } catch (e) {
        _logger?.debug('Remote Config getString(int) failed for $key: $e', tag: 'AppUpdateService');
      }
    }
    return 0;
  }

  String _getRemoteConfigString(FirebaseRemoteConfig rc, List<String> keys) {
    for (final key in keys) {
      try {
        final val = rc.getString(key).trim();
        if (val.isNotEmpty) return val;
      } catch (e) {
        _logger?.debug('Remote Config getString failed for $key: $e', tag: 'AppUpdateService');
      }
    }
    return '';
  }

  bool _getRemoteConfigBool(FirebaseRemoteConfig rc, List<String> keys) {
    for (final key in keys) {
      try {
        final val = rc.getBool(key);
        if (val) return true;
      } catch (e) {
        _logger?.debug('Remote Config getBool failed for $key: $e', tag: 'AppUpdateService');
      }
      try {
        final strVal = rc.getString(key).trim().toLowerCase();
        if (strVal == 'true' || strVal == '1') return true;
      } catch (e) {
        _logger?.debug('Remote Config getString(bool) failed for $key: $e', tag: 'AppUpdateService');
      }
    }
    return false;
  }

  List<String> _parseReleaseNotes(String rawNotes) {
    if (rawNotes.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(rawNotes);
      if (decoded is List) {
        return decoded
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return rawNotes
        .split('\n')
        .map((line) => line.replaceAll(RegExp(r'^[\s*\-•]+'), '').trim())
        .where((line) => line.isNotEmpty)
        .toList();
  }

  /// Checks for an update against the remote HTTP JSON manifest fallback.
  /// HTTP 404 is treated as an error (never silently masked as `upToDate`).
  Future<AppUpdateInfo?> _checkViaHttp(
    String? customManifestUrl, {
    bool silent = false,
  }) async {
    final manifestUrl =
        customManifestUrl ?? AppConstants.defaultUpdateManifestUrl;
    _logger?.info(
      'Checking for app update at HTTP manifest: $manifestUrl',
      tag: 'AppUpdateService',
    );

    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
      final uri = Uri.parse(manifestUrl);
      final request = await client.getUrl(uri);
      request.headers.set(
        'User-Agent',
        'StreamHub/${currentVersion.value} (Android)',
      );
      request.headers.set('Accept', 'application/json');
      request.headers.set('Cache-Control', 'no-cache');

      final response =
          await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw HttpException(
          'Update manifest returned HTTP ${response.statusCode} at $manifestUrl',
        );
      }

      final responseBody = await response.transform(utf8.decoder).join();
      final trimmedBody = responseBody.trim();
      if (!trimmedBody.startsWith('{')) {
        throw const FormatException(
          'Update server did not return a valid JSON manifest (received HTML/plain text).',
        );
      }

      final Map<String, dynamic> json =
          jsonDecode(trimmedBody) as Map<String, dynamic>;
      final info = AppUpdateInfo.fromJson(json);

      final installedBuild = normalizeBuildNumber(currentBuildNumber.value);
      final isNewer = info.buildNumber > installedBuild;
      if (isNewer) {
        updateInfo.value = info;
        status.value = AppUpdateStatus.updateAvailable;
        _logger?.info(
          '[http_manifest] Update available: v${info.latestVersion} (build ${info.buildNumber}, installed=$installedBuild).',
          tag: 'AppUpdateService',
        );
        return info;
      } else {
        updateInfo.value = null;
        status.value = AppUpdateStatus.upToDate;
        _logger?.info(
          '[http_manifest] Up to date (installed=$installedBuild, remote=${info.buildNumber}).',
          tag: 'AppUpdateService',
        );
        return null;
      }
    } catch (e) {
      status.value = AppUpdateStatus.error;
      errorMessage.value = 'Failed to check for updates: $e';
      _logger?.warning(
        'App update check failed',
        tag: 'AppUpdateService',
        error: e,
      );
      if (!silent) {
        final String message;
        if (e is SocketException || e is TimeoutException) {
          message =
              'Could not reach update server. Please verify your internet connection.';
        } else if (e is FormatException) {
          message = 'The update server did not return a valid JSON manifest.';
        } else {
          message = 'Could not check for updates ($e). Please try again later.';
        }
        Get.snackbar(
          'Update Check Failed',
          message,
          snackPosition: SnackPosition.BOTTOM,
          duration: const Duration(seconds: 5),
        );
      }
      return null;
    } finally {
      client?.close();
    }
  }

  /// Opens the download URL in the external system browser.
  Future<bool> openInBrowser(String url) async {
    try {
      final uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        final launched =
            await launchUrl(uri, mode: LaunchMode.externalApplication);
        _logger?.info(
          'Opened update URL in external browser: $url',
          tag: 'AppUpdateService',
        );
        return launched;
      } else {
        _logger?.warning(
          'Cannot launch URL in browser: $url',
          tag: 'AppUpdateService',
        );
      }
    } catch (e) {
      _logger?.error(
        'Failed to open download URL in browser',
        tag: 'AppUpdateService',
        error: e,
      );
    }
    return false;
  }

  /// Downloads the APK, verifies magic bytes + optional SHA-256 checksum,
  /// and triggers system installation.
  Future<bool> startDownloadAndInstall(AppUpdateInfo info) async {
    if (PlatformHelper.isMacOS) {
      final macosUrl = info.macosDownloadUrl?.trim() ?? '';
      if (macosUrl.isEmpty) {
        status.value = AppUpdateStatus.error;
        errorMessage.value = 'No macOS DMG download URL is configured for this release.';
        _logger?.warning(
          'Missing macos_download_url for macOS update build ${info.buildNumber}.',
          tag: 'AppUpdateService',
        );
        return false;
      }
      return await openInBrowser(macosUrl);
    }

    if (PlatformHelper.isDesktop) {
      try {
        final uri = Uri.parse(info.apkUrl);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
          return true;
        }
      } catch (e) {
        _logger?.error(
          'Failed to launch desktop download URL',
          tag: 'AppUpdateService',
          error: e,
        );
      }
      return false;
    }

    if (!PlatformHelper.isAndroid) {
      _logger?.warning(
        'In-app self-update is only supported on Android and Desktop',
        tag: 'AppUpdateService',
      );
      return false;
    }

    _isCancelled = false;
    status.value = AppUpdateStatus.downloading;
    downloadProgress.value = 0.0;
    downloadStatusMessage.value = 'Connecting to download server...';
    errorMessage.value = '';

    HttpClient? client;

    try {
      final tempDir = await getTemporaryDirectory();
      final targetFile =
          File('${tempDir.path}/streamhub_update_${info.buildNumber}.apk');

      if (await targetFile.exists()) {
        try {
          await targetFile.delete();
        } catch (_) {}
      }

      client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
      final uri = Uri.parse(info.apkUrl);
      final request = await client.getUrl(uri);
      _activeDownloadRequest = request;

      request.headers.set(
        'User-Agent',
        'StreamHub/${currentVersion.value} (Android)',
      );

      final response = await request.close();
      if (response.statusCode != 200) {
        throw HttpException(
          'Download failed with status ${response.statusCode}',
        );
      }

      final contentType = response.headers.contentType?.mimeType ?? '';
      if (contentType.contains('text/html')) {
        throw const FormatException(
          'The update URL returned a webpage instead of an APK package.',
        );
      }

      final contentLength = response.contentLength > 0
          ? response.contentLength
          : (info.fileSize ?? -1);
      final sink = targetFile.openWrite();
      _activeDownloadSink = sink;

      int receivedBytes = 0;

      await for (final chunk in response) {
        if (_isCancelled) {
          await sink.close();
          if (await targetFile.exists()) {
            await targetFile.delete();
          }
          status.value = AppUpdateStatus.idle;
          return false;
        }

        sink.add(chunk);
        receivedBytes += chunk.length;

        if (contentLength > 0) {
          final progress = (receivedBytes / contentLength).clamp(0.0, 1.0);
          downloadProgress.value = progress;
          final receivedMb =
              (receivedBytes / (1024 * 1024)).toStringAsFixed(1);
          final totalMb = (contentLength / (1024 * 1024)).toStringAsFixed(1);
          final pct = (progress * 100).toInt();
          downloadStatusMessage.value = '$receivedMb MB / $totalMb MB ($pct%)';
        } else {
          final receivedMb =
              (receivedBytes / (1024 * 1024)).toStringAsFixed(1);
          downloadStatusMessage.value = '$receivedMb MB downloaded';
        }
      }

      await sink.flush();
      await sink.close();
      _activeDownloadSink = null;

      // Verify file is a valid Android APK (ZIP archive magic bytes: PK\x03\x04)
      final headerBytes = await targetFile.openRead(0, 4).first;
      final isValidApk = headerBytes.length >= 4 &&
          headerBytes[0] == 0x50 &&
          headerBytes[1] == 0x4B &&
          headerBytes[2] == 0x03 &&
          headerBytes[3] == 0x04;
      if (!isValidApk) {
        if (await targetFile.exists()) {
          await targetFile.delete();
        }
        throw const FormatException(
          'Downloaded package file is corrupt or not a valid Android APK.',
        );
      }

      // Verify SHA-256 checksum when provided by Remote Config or version.json.
      final expectedSha = info.sha256?.trim().toLowerCase() ?? '';
      if (expectedSha.isNotEmpty) {
        final digest = await sha256.bind(targetFile.openRead()).first;
        final actualSha = digest.toString().toLowerCase();
        if (actualSha != expectedSha) {
          if (await targetFile.exists()) {
            await targetFile.delete();
          }
          throw FormatException(
            'Downloaded APK checksum mismatch (expected $expectedSha, got $actualSha).',
          );
        }
        _logger?.info(
          'APK SHA-256 checksum verified.',
          tag: 'AppUpdateService',
        );
      }

      lastDownloadedApkPath.value = targetFile.path;
      status.value = AppUpdateStatus.downloaded;
      _logger?.info(
        'APK update downloaded to ${targetFile.path}',
        tag: 'AppUpdateService',
      );

      return await installApk(targetFile.path);
    } catch (e) {
      if (_isCancelled) {
        status.value = AppUpdateStatus.idle;
        return false;
      }
      status.value = AppUpdateStatus.error;
      errorMessage.value = 'Failed to download update: $e';
      _logger?.error(
        'Failed to download update APK',
        tag: 'AppUpdateService',
        error: e,
      );
      return false;
    } finally {
      client?.close();
      _activeDownloadRequest = null;
      _activeDownloadSink = null;
    }
  }

  /// Cancels an in-progress download.
  void cancelDownload() {
    _isCancelled = true;
    try {
      _activeDownloadRequest?.abort();
    } catch (_) {}
    try {
      _activeDownloadSink?.close();
    } catch (_) {}
    status.value = AppUpdateStatus.idle;
    downloadProgress.value = 0.0;
    downloadStatusMessage.value = '';
  }

  /// Invokes the Android system Package Installer for the specified file.
  Future<bool> installApk(String filePath) async {
    if (!PlatformHelper.isAndroid) return false;

    lastDownloadedApkPath.value = filePath;

    final allowed = await canRequestPackageInstalls();
    if (!allowed) {
      status.value = AppUpdateStatus.error;
      errorMessage.value =
          'Please allow "Install unknown apps" for StreamHub Pro, then tap Retry Install.';
      _logger?.warning(
        'Missing REQUEST_INSTALL_PACKAGES permission; opening settings.',
        tag: 'AppUpdateService',
      );
      await openInstallPermissionSettings();
      return false;
    }

    status.value = AppUpdateStatus.installing;
    errorMessage.value = '';
    try {
      final success = await _platformChannel.invokeMethod<bool>(
        'installApk',
        {'filePath': filePath},
      );
      _logger?.info(
        'Invoked native installApk: $success',
        tag: 'AppUpdateService',
      );
      if (success != true) {
        status.value = AppUpdateStatus.error;
        errorMessage.value = 'Could not launch the Android Package Installer.';
        return false;
      }
      return true;
    } on PlatformException catch (e) {
      status.value = AppUpdateStatus.error;
      errorMessage.value = 'Installation error: ${e.message}';
      _logger?.error(
        'Native installApk error',
        tag: 'AppUpdateService',
        error: e,
      );
      return false;
    }
  }

  /// Retries installing the previously downloaded APK without re-downloading.
  Future<bool> retryInstall() async {
    final path = lastDownloadedApkPath.value;
    if (path == null || path.isEmpty) return false;
    final file = File(path);
    if (!await file.exists()) {
      lastDownloadedApkPath.value = null;
      status.value = AppUpdateStatus.updateAvailable;
      errorMessage.value =
          'Downloaded update file is missing. Please download again.';
      return false;
    }
    return await installApk(path);
  }

  /// Re-checks installed build number when returning from the Android installer
  /// or Settings screen.
  Future<bool> onAppResumed(AppUpdateInfo info) async {
    _appInfoFuture = _loadCurrentAppInfo();
    await _appInfoFuture;
    if (currentBuildNumber.value >= info.buildNumber) {
      status.value = AppUpdateStatus.upToDate;
      updateInfo.value = null;
      return true;
    }
    if (status.value == AppUpdateStatus.installing ||
        status.value == AppUpdateStatus.downloaded) {
      final path = lastDownloadedApkPath.value;
      status.value = (path != null && path.isNotEmpty)
          ? AppUpdateStatus.downloaded
          : AppUpdateStatus.updateAvailable;
    }
    return false;
  }

  /// Checks if the app has permission to install unknown apps (Android 8.0+).
  Future<bool> canRequestPackageInstalls() async {
    if (!PlatformHelper.isAndroid) return true;
    try {
      final allowed =
          await _platformChannel.invokeMethod<bool>('canRequestPackageInstalls');
      return allowed ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Directs user to the system Settings page to allow installing unknown apps.
  Future<bool> openInstallPermissionSettings() async {
    if (!PlatformHelper.isAndroid) return false;
    try {
      final opened = await _platformChannel
          .invokeMethod<bool>('openInstallPermissionSettings');
      return opened ?? false;
    } catch (_) {
      return false;
    }
  }
}
