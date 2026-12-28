class AppConstants {
  // App Info
  static const String appName = 'StreamHub Pro';
  static const String appVersion = '1.0.1';
  static const String appBuildNumber = '1';
  static const String developerName = 'StreamHub Pro Team';
  static const String appWebsite = 'https://streamhub-pro-website.web.app';
  static const String defaultUpdateManifestUrl =
      'https://stream-hub-fecfa.web.app/releases/version.json';

  // Remote Config Keys for App Updates
  static const String keyRemoteConfigLatestVersionCode = 'latest_version_code';
  static const String keyRemoteConfigLatestVersionName = 'latest_version_name';
  static const String keyRemoteConfigMinSupportedVersionCode =
      'min_supported_version_code';
  static const String keyRemoteConfigApkDownloadUrl = 'apk_download_url';
  static const String keyRemoteConfigReleaseNotes = 'release_notes';
  static const String keyRemoteConfigForceUpdate = 'force_update';
  static const String keyRemoteConfigApkFileSize = 'apk_file_size';
  static const String keyRemoteConfigApkSha256 = 'apk_sha256';
  static const String keyRemoteConfigMacosDownloadUrl = 'macos_download_url';
  static const String keyRemoteConfigMacosFileSize = 'macos_file_size';
  static const String fcmTopicAppUpdates = 'app_updates';
  static const String keyDismissedUpdateBuild = 'dismissed_update_build';

  // Hive Box Names
  static const String boxSettings = 'settings';
  static const String boxProviders = 'providers';
  static const String boxFavorites = 'favorites';
  static const String boxHistory = 'history';
  static const String boxProfiles = 'profiles';
  static const String boxDownloads = 'downloads';
  static const String boxWatchProgress = 'watch_progress';
  static const String boxRecentSearches = 'recent_searches';
  static const String boxCache = 'cache';
  static const String boxAuthSession = 'auth_session';
  static const String boxWatchlist = 'watchlist';
  static const String boxSubscription = 'subscription';
  static const String boxFreeTvSlots = 'free_tv_slots';

  // Paystack Configuration
  static const String paystackBaseUrl = 'https://api.paystack.co';
  static const String paystackPublicKey =
      'pk_live_bc64bec12b9eceec5742bbbfffae32affb2cac93';
  static const String paystackDefaultPlanCode = 'PLN_e4jdnvxfa9khg47';
  static const String paystackDefaultPlanName = 'Premium Account';
  static const int paystackDefaultPlanAmount =
      100000; // 100,000 kobo = ₦1,000.00
  static const String paystackDefaultPlanCurrency = 'NGN';
  static const String paystackDefaultPlanInterval = 'monthly';
  static const String paystackCallbackUrl =
      'https://standard.paystack.co/close';

  // Settings Keys
  static const String keyThemeMode = 'theme_mode';
  static const String keyLanguage = 'language';
  static const String keyActiveProfileId = 'active_profile_id';
  static const String keyParentalLockEnabled = 'parental_lock_enabled';
  static const String keyParentalPin = 'parental_pin';
  static const String keyNotificationsEnabled = 'notifications_enabled';
  static const String keyLastCacheClear = 'last_cache_clear';
  static const String keyProviderOrder = 'provider_order';
  static const String keyLastOpenedScreen = 'last_opened_screen';
  static const String keyRecentSearches = 'recent_searches';

  // Routes
  static const String splashRoute = '/splash';
  static const String authRoute = '/auth';
  static const String homeRoute = '/home';
  static const String liveTVRoute = '/live-tv';
  static const String libraryRoute = '/library';
  static const String searchRoute = '/search';
  static const String settingsRoute = '/settings';
  static const String providerManagerRoute = '/provider-manager';

  // Timeouts & Network
  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration receiveTimeout = Duration(seconds: 15);

  // Owner Master Security (Debug-only builds supply OWNER_MASTER_PIN_HASH via --dart-define)
  static const String keyDeveloperModeUnlocked = 'developer_mode_unlocked';

  // Validation
  static const int minProviderNameLength = 2;
  static const int maxProviderNameLength = 64;
  static const int maxNotesLength = 500;
}
