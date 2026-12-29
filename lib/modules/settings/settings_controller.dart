import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:stream_hub/core/errors/exceptions.dart';
import 'package:stream_hub/core/logging/logging_service.dart';
import 'package:stream_hub/modules/authentication/auth_controller.dart';
import 'package:stream_hub/modules/authentication/repositories/auth_repository.dart';
import 'package:stream_hub/modules/authentication/services/auth_service.dart';
import 'package:stream_hub/core/media/enums/playback_engine_preference.dart';
import 'package:stream_hub/core/media/player/player_settings.dart';
import 'package:stream_hub/core/media/repositories/playback_repository.dart';
import 'package:stream_hub/core/services/cloud_sync_service.dart';
import 'package:stream_hub/core/services/parental_control_service.dart';
import 'package:stream_hub/core/services/app_update_service.dart';
import 'package:stream_hub/data/models/settings_model.dart';
import 'package:stream_hub/data/repositories/subscription_repository.dart';
import 'package:stream_hub/data/services/settings_service.dart';
import 'package:stream_hub/data/services/profile_service.dart';
import 'package:stream_hub/data/services/cache_service.dart';
import 'package:stream_hub/shared/dialogs/owner_pin_dialog.dart';

class SettingsController extends GetxController {
  final SettingsService _settingsService;
  // ignore: unused_field
  final ProfileService _profileService;
  final CacheService _cacheService;
  final PlaybackRepository? _playbackRepository;
  final ParentalControlService? _parentalControlService;
  // ignore: unused_field
  final LoggingService _logger = Get.find<LoggingService>();

  SettingsController({
    required SettingsService settingsService,
    required ProfileService profileService,
    required CacheService cacheService,
    PlaybackRepository? playbackRepository,
    ParentalControlService? parentalControlService,
  }) : _settingsService = settingsService,
       _profileService = profileService,
       _cacheService = cacheService,
       _playbackRepository = playbackRepository,
       _parentalControlService = parentalControlService ??
           (Get.isRegistered<ParentalControlService>()
               ? Get.find<ParentalControlService>()
               : null);

  final Rx<ThemeMode> themeMode = ThemeMode.system.obs;
  final RxString language = 'en'.obs;
  final RxBool notificationsEnabled = true.obs;
  final RxBool parentalLockEnabled = false.obs;
  final Rx<PlaybackEnginePreference> preferredPlayer =
      PlaybackEnginePreference.auto.obs;
  final RxInt bufferSizeSeconds = 30.obs;
  final RxBool autoplayNextEpisode = true.obs;
  final RxBool autoSkipIntro = false.obs;
  final RxDouble subtitleFontSize = PlayerSettings.defaultSubtitleFontSize.obs;
  final RxBool isLoading = false.obs;
  final RxString errorMessage = ''.obs;
  final RxBool isDeveloperModeUnlocked = false.obs;

  bool get isSuperAdmin =>
      Get.isRegistered<AuthService>() && Get.find<AuthService>().isSuperAdmin.value;

  RxBool? get isSuperAdminRx =>
      Get.isRegistered<AuthService>() ? Get.find<AuthService>().isSuperAdmin : null;

  SettingsModel? _settings;
  PlayerSettings? _playerSettings;

  @override
  void onInit() {
    super.onInit();
    if (Get.isRegistered<SubscriptionRepository>()) {
      if (Get.find<SubscriptionRepository>().isOwnerVip) {
        isDeveloperModeUnlocked.value = true;
      }
    }
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    try {
      isLoading.value = true;
      errorMessage.value = '';
      _settings = await _settingsService.loadSettings();

      final savedTheme = _settings?.themeMode ?? 'system';
      themeMode.value = _resolveThemeMode(savedTheme);

      language.value = _settings?.language ?? 'en';
      notificationsEnabled.value = _settings?.notificationsEnabled ?? true;

      final hasPin =
          _settings?.parentalPin != null && _settings!.parentalPin!.isNotEmpty;
      parentalLockEnabled.value =
          (_settings?.parentalLockEnabled ?? false) && hasPin;

      if ((_settings?.parentalLockEnabled ?? false) && !hasPin) {
        // Self-heal legacy state where flag was true but no PIN was set
        await _settingsService.updateParentalLock(enabled: false);
      }

      await _loadPlayerSettings();
    } on ApplicationException catch (e) {
      errorMessage.value = e.message;
    } catch (e) {
      errorMessage.value = 'Failed to load settings.';
    } finally {
      isLoading.value = false;
    }
  }

  ThemeMode _resolveThemeMode(String value) {
    switch (value) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  Future<void> _loadPlayerSettings() async {
    final repository = _playbackRepository;
    if (repository == null) return;
    try {
      _playerSettings = await repository.getSettings();
      preferredPlayer.value =
          _playerSettings?.preferredPlayer ?? PlaybackEnginePreference.auto;
      bufferSizeSeconds.value =
          _playerSettings?.bufferSizeSeconds ?? 30;
      autoplayNextEpisode.value =
          _playerSettings?.autoplayNextEpisode ?? true;
      autoSkipIntro.value =
          _playerSettings?.autoSkipIntro ?? false;
      subtitleFontSize.value =
          _playerSettings?.subtitleFontSize ??
              PlayerSettings.defaultSubtitleFontSize;
    } catch (e) {
      _logger.warning(
        'Failed to load player settings',
        tag: 'SettingsController',
        error: e,
      );
    }
  }

  Future<void> changeBufferSize(int seconds) async {
    final repository = _playbackRepository;
    if (repository == null) return;
    try {
      bufferSizeSeconds.value = seconds;
      final base = _playerSettings ?? const PlayerSettings();
      final updated = base.copyWith(bufferSizeSeconds: seconds);
      await repository.updateSettings(updated);
      _playerSettings = updated;
    } catch (_) {}
  }

  Future<void> toggleAutoplayNextEpisode(bool value) async {
    final repository = _playbackRepository;
    if (repository == null) return;
    try {
      autoplayNextEpisode.value = value;
      final base = _playerSettings ?? const PlayerSettings();
      final updated = base.copyWith(autoplayNextEpisode: value);
      await repository.updateSettings(updated);
      _playerSettings = updated;
    } catch (_) {}
  }

  Future<void> changeSubtitleFontSize(double size) async {
    final repository = _playbackRepository;
    if (repository == null) return;
    final clamped = size.clamp(
      PlayerSettings.minSubtitleFontSize,
      PlayerSettings.maxSubtitleFontSize,
    );
    try {
      subtitleFontSize.value = clamped;
      final base = _playerSettings ?? const PlayerSettings();
      final updated = base.copyWith(subtitleFontSize: clamped);
      await repository.updateSettings(updated);
      _playerSettings = updated;
    } catch (_) {}
  }

  Future<void> toggleAutoSkipIntro(bool value) async {
    final repository = _playbackRepository;
    if (repository == null) return;
    try {
      autoSkipIntro.value = value;
      final base = _playerSettings ?? const PlayerSettings();
      final updated = base.copyWith(autoSkipIntro: value);
      await repository.updateSettings(updated);
      _playerSettings = updated;
    } catch (_) {}
  }

  Future<void> changePreferredPlayer(PlaybackEnginePreference preference) async {
    if (isLoading.value) return;
    final repository = _playbackRepository;
    if (repository == null) return;
    try {
      isLoading.value = true;
      errorMessage.value = '';
      preferredPlayer.value = preference;
      final base = _playerSettings ?? const PlayerSettings();
      final updated = base.copyWith(preferredPlayer: preference);
      await repository.updateSettings(updated);
      _playerSettings = updated;
    } on ApplicationException catch (e) {
      errorMessage.value = e.message;
    } catch (e) {
      errorMessage.value = 'Failed to update playback engine preference.';
    } finally {
      isLoading.value = false;
    }
  }


  String _themeModeToString(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 'light';
      case ThemeMode.dark:
        return 'dark';
      default:
        return 'system';
    }
  }

  Future<void> changeThemeMode(ThemeMode mode) async {
    if (isLoading.value) return;
    try {
      isLoading.value = true;
      errorMessage.value = '';
      themeMode.value = mode;
      Get.changeThemeMode(mode);
      await _settingsService.updateThemeMode(_themeModeToString(mode));
      await _persistSettings();
    } on ApplicationException catch (e) {
      errorMessage.value = e.message;
    } catch (e) {
      errorMessage.value = 'Failed to update theme mode.';
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> changeLanguage(String langCode) async {
    if (isLoading.value) return;
    try {
      isLoading.value = true;
      errorMessage.value = '';
      language.value = langCode;
      await _settingsService.updateLanguage(langCode);
      await _persistSettings();
    } on ApplicationException catch (e) {
      errorMessage.value = e.message;
    } catch (e) {
      errorMessage.value = 'Failed to update language.';
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> toggleNotifications(bool value) async {
    if (isLoading.value) return;
    try {
      isLoading.value = true;
      notificationsEnabled.value = value;
      await _persistSettings();
    } catch (e) {
      errorMessage.value = 'Failed to update notification settings.';
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> toggleParentalLock(bool value) async {
    // Disabling parental lock or enabling without a configured PIN must go
    // through enableParentalLock(pin) / disableParentalLock(currentPin).
    if (!value || !hasParentalPin) {
      return;
    }
    if (isLoading.value) return;
    try {
      isLoading.value = true;
      await _settingsService.updateParentalLock(enabled: true);
      parentalLockEnabled.value = true;
      await _loadSettings();
    } catch (e) {
      errorMessage.value = 'Failed to update parental lock settings.';
    } finally {
      isLoading.value = false;
    }
  }

  Future<bool> enableParentalLock(String pin) async {
    if (isLoading.value) return false;
    try {
      isLoading.value = true;
      errorMessage.value = '';
      final pcService = _parentalControlService;
      bool success = false;
      if (pcService != null) {
        success = await pcService.enableParentalLock(pin);
      } else {
        final hashed = ParentalControlService.hashPin(pin);
        await _settingsService.updateParentalLock(enabled: true, hashedPin: hashed);
        success = true;
      }
      if (success) {
        parentalLockEnabled.value = true;
        await _loadSettings();
      }
      return success;
    } catch (e) {
      errorMessage.value = 'Failed to enable parental lock.';
      return false;
    } finally {
      isLoading.value = false;
    }
  }

  Future<bool> disableParentalLock(String currentPin) async {
    if (isLoading.value) return false;
    try {
      isLoading.value = true;
      errorMessage.value = '';
      final pcService = _parentalControlService;
      bool success = false;
      if (pcService != null) {
        success = await pcService.disableParentalLock(currentPin);
      } else {
        final storedHash = _settings?.parentalPin;
        if (storedHash == null || storedHash.isEmpty) {
          return false;
        }
        if (ParentalControlService.hashPin(currentPin) != storedHash) {
          return false;
        }
        await _settingsService.updateParentalLock(enabled: false);
        success = true;
      }
      if (success) {
        parentalLockEnabled.value = false;
        await _loadSettings();
      }
      return success;
    } catch (e) {
      errorMessage.value = 'Failed to disable parental lock.';
      return false;
    } finally {
      isLoading.value = false;
    }
  }

  Future<bool> changeParentalPin({
    required String currentPin,
    required String newPin,
  }) async {
    if (isLoading.value) return false;
    try {
      isLoading.value = true;
      errorMessage.value = '';
      final pcService = _parentalControlService;
      if (pcService == null) return false;
      final success = await pcService.changePin(
        currentPin: currentPin,
        newPin: newPin,
      );
      if (success) {
        await _loadSettings();
      }
      return success;
    } catch (e) {
      errorMessage.value = 'Failed to change parental PIN.';
      return false;
    } finally {
      isLoading.value = false;
    }
  }

  Future<bool> validateCurrentPin(String pin) async {
    final pcService = _parentalControlService;
    if (pcService == null) return false;
    return await pcService.validatePin(pin);
  }

  bool get hasParentalPin =>
      _settings?.parentalPin != null && _settings!.parentalPin!.isNotEmpty;

  Future<void> clearCache() async {
    if (isLoading.value) return;
    try {
      isLoading.value = true;
      errorMessage.value = '';
      await _cacheService.clearCache();
      Get.snackbar(
        'Cache Cleared',
        'Offline cache has been cleared successfully.',
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Get.theme.colorScheme.surfaceContainerHighest,
        colorText: Get.theme.colorScheme.onSurface,
      );
    } on ApplicationException catch (e) {
      errorMessage.value = e.message;
    } catch (e) {
      errorMessage.value = 'Failed to clear cache.';
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> logout() async {
    if (isLoading.value) return;
    try {
      isLoading.value = true;
      errorMessage.value = '';
      if (Get.isRegistered<AuthController>()) {
        await Get.find<AuthController>().logout();
        return;
      }
      if (Get.isRegistered<AuthRepository>()) {
        await Get.find<AuthRepository>().logout();
      }
      Get.offAllNamed('/login');
    } catch (e) {
      errorMessage.value = 'Failed to log out.';
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> navigateToProfile() async {
    Get.toNamed('/profile');
  }

  void clearError() {
    errorMessage.value = '';
  }

  // --- Cloud Synchronization ---

  CloudSyncService? get _cloudSync =>
      Get.isRegistered<CloudSyncService>() ? Get.find<CloudSyncService>() : null;

  RxBool get isCloudSyncEnabled =>
      _cloudSync?.isCloudSyncEnabledRx ?? false.obs;

  RxBool get isCloudSyncing =>
      _cloudSync?.isSyncingRx ?? false.obs;

  Rxn<DateTime> get lastCloudSyncTime =>
      _cloudSync?.lastSyncTimeRx ?? Rxn<DateTime>();

  RxString get cloudSyncStatusMessage =>
      _cloudSync?.syncStatusMessageRx ?? ''.obs;

  Future<bool> toggleCloudSync(bool enable) async {
    final syncService = _cloudSync;
    if (syncService == null) return false;
    final success = await syncService.setCloudSyncEnabled(enable);
    if (!success && enable) {
      Get.snackbar(
        'Sign-in Required',
        'Please sign in to enable cross-device Cloud Sync.',
        snackPosition: SnackPosition.BOTTOM,
      );
    }
    return success;
  }

  Future<void> triggerManualSync() async {
    final syncService = _cloudSync;
    if (syncService == null) return;
    await syncService.syncAll(force: true);
  }

  // --- In-App Self-Updates ---

  AppUpdateService? get _appUpdateService =>
      Get.isRegistered<AppUpdateService>() ? Get.find<AppUpdateService>() : null;

  Rx<AppUpdateStatus> get updateStatus =>
      _appUpdateService?.status ?? AppUpdateStatus.idle.obs;

  RxString get currentAppVersion =>
      _appUpdateService?.currentVersion ?? '1.0.0'.obs;

  RxInt get currentBuildNumber =>
      _appUpdateService?.currentBuildNumber ?? 1.obs;

  Future<void> checkForUpdates({bool showFeedback = true}) async {
    final service = _appUpdateService;
    if (service == null) return;
    final info = await service.checkForUpdate(
      silent: !showFeedback,
      forceRefresh: true,
    );
    if (info != null) {
      await service.presentUpdateIfNeeded(info, ignoreDismissed: true);
    } else if (showFeedback && service.status.value == AppUpdateStatus.upToDate) {
      Get.snackbar(
        'Up to Date',
        'StreamHub Pro is up to date (v${currentAppVersion.value}+${currentBuildNumber.value}).',
        snackPosition: SnackPosition.BOTTOM,
        duration: const Duration(seconds: 3),
      );
    }
  }

  // --- Secret Developer / Owner Tap ---
  int _secretTapCount = 0;
  DateTime? _lastTapTime;

  Future<void> handleSecretVersionTap() async {
    final now = DateTime.now();
    if (_lastTapTime == null || now.difference(_lastTapTime!) > const Duration(seconds: 3)) {
      _secretTapCount = 1;
    } else {
      _secretTapCount++;
    }
    _lastTapTime = now;

    if (!Get.isRegistered<SubscriptionRepository>()) return;
    final repo = Get.find<SubscriptionRepository>();

    if (repo.isOwnerVip) {
      if (_secretTapCount >= 3) {
        _secretTapCount = 0;
        Get.snackbar(
          '👑 Owner Mode Active',
          'Owner Lifetime VIP is already permanently active on this device.',
          snackPosition: SnackPosition.BOTTOM,
          backgroundColor: Colors.amber.shade900,
          colorText: Colors.white,
          duration: const Duration(seconds: 3),
        );
      }
      return;
    }

    if (_secretTapCount >= 7) {
      _secretTapCount = 0;
      final verified = await OwnerPinDialog.show(
        title: '👑 Owner Master Verification',
        message: 'Enter the secret 4-digit Master PIN to unlock Owner VIP Mode and Developer Tools.',
      );
      if (verified) {
        isDeveloperModeUnlocked.value = true;
        await repo.activateOwnerVip();
        Get.snackbar(
          '👑 Owner Mode Activated!',
          'Permanent Lifetime VIP pass granted with all features unlocked.',
          snackPosition: SnackPosition.BOTTOM,
          backgroundColor: Colors.amber.shade900,
          colorText: Colors.white,
          duration: const Duration(seconds: 5),
        );
      } else {
        Get.snackbar(
          'Access Denied',
          'Incorrect Master PIN. Owner VIP access was not granted.',
          snackPosition: SnackPosition.BOTTOM,
          backgroundColor: Colors.red.shade900,
          colorText: Colors.white,
          duration: const Duration(seconds: 3),
        );
      }
    } else if (_secretTapCount >= 4) {
      final remaining = 7 - _secretTapCount;
      Get.snackbar(
        'Developer Mode',
        'You are $remaining tap${remaining == 1 ? '' : 's'} away from Owner VIP verification.',
        snackPosition: SnackPosition.BOTTOM,
        duration: const Duration(milliseconds: 1200),
      );
    }
  }

  Future<void> _persistSettings() async {
    if (_settings == null) return;
    final updated = _settings!.copyWith(
      themeMode: _themeModeToString(themeMode.value),
      language: language.value,
      notificationsEnabled: notificationsEnabled.value,
      parentalLockEnabled: parentalLockEnabled.value,
      updatedAt: DateTime.now(),
    );
    await _settingsService.saveSettings(updated);
    _settings = updated;
  }
}
