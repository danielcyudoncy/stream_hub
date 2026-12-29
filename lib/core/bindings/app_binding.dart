import 'dart:async';
import 'package:get/get.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:stream_hub/core/services/tv_navigation_service.dart';
import 'media_binding.dart';
import 'stream_engine_binding.dart';
import 'iptv_core_binding.dart';
import 'package:stream_hub/data/repositories/settings_repository.dart';
import 'package:stream_hub/data/repositories/profile_repository.dart';
import 'package:stream_hub/data/repositories/provider_repository.dart';
import 'package:stream_hub/data/repositories/catalog_repository.dart';
import 'package:stream_hub/data/repositories/catalog_repository_impl.dart';
import 'package:stream_hub/data/repositories/media_repository.dart';
import 'package:stream_hub/data/repositories/media_repository_impl.dart';
import 'package:stream_hub/data/repositories/history_repository.dart';
import 'package:stream_hub/data/repositories/history_repository_impl.dart';
import 'package:stream_hub/data/repositories/favorite_repository.dart';
import 'package:stream_hub/data/repositories/favorite_repository_impl.dart';
import 'package:stream_hub/data/services/history_service.dart';
import 'package:stream_hub/data/services/favorite_service.dart';
import 'package:stream_hub/data/services/settings_service.dart';
import 'package:stream_hub/data/services/profile_service.dart';
import 'package:stream_hub/data/services/provider_storage_service.dart';
import 'package:stream_hub/data/services/cache_service.dart';
import 'package:stream_hub/data/services/database_service.dart';
import 'package:stream_hub/data/services/firebase_service.dart';
import 'package:stream_hub/data/services/catalog_refresh_coordinator.dart';
import 'package:stream_hub/data/services/provider_sync_service.dart';
import 'package:stream_hub/core/media/media_engine.dart';
import 'package:stream_hub/core/media/media_library.dart';
import 'package:stream_hub/core/media/media_catalog.dart';
import 'package:stream_hub/core/media/media_source_manager.dart';
import 'package:stream_hub/core/media/media_source_factory.dart';
import 'package:stream_hub/core/logging/logging_service.dart';
import 'package:stream_hub/data/repositories/media_source_repository.dart';
import 'package:stream_hub/modules/live_tv/controllers/live_tv_home_controller.dart';
import 'package:stream_hub/modules/live_tv/controllers/live_tv_controller.dart';
import 'package:stream_hub/modules/live_tv/controllers/category_controller.dart';
import 'package:stream_hub/modules/live_tv/controllers/favorites_controller.dart';
import 'package:stream_hub/modules/live_tv/controllers/provider_controller.dart';
import 'package:stream_hub/modules/live_tv/controllers/live_tv_library_controller.dart';
import 'package:stream_hub/modules/authentication/services/auth_service.dart';
import 'package:stream_hub/modules/authentication/services/auth_local_storage_service.dart';
import 'package:stream_hub/modules/authentication/repositories/auth_repository.dart';
import 'package:stream_hub/modules/authentication/auth_controller.dart';

import 'package:stream_hub/data/engines/epg_engine.dart';
import 'package:stream_hub/data/engines/timeline_engine.dart';
import 'package:stream_hub/data/services/xmltv_download_service.dart';
import 'package:stream_hub/data/services/xmltv_cache_service.dart';
import 'package:stream_hub/core/repositories/download_repository.dart';
import 'package:stream_hub/core/services/download_service.dart';
import 'package:stream_hub/data/repositories/download_repository_impl.dart';
import 'package:stream_hub/modules/epg/bindings/epg_binding.dart';
import 'package:stream_hub/core/services/tmdb_catalog_service.dart';
import 'package:stream_hub/core/media/stream_matching_service.dart';
import 'package:stream_hub/core/services/media_watchlist_service.dart';
import 'package:stream_hub/core/services/cloud_sync_service.dart';
import 'package:stream_hub/core/services/parental_control_service.dart';
import 'package:stream_hub/core/services/app_update_service.dart';
import 'package:stream_hub/data/services/active_profile_service.dart';
import 'package:stream_hub/data/services/paystack_service.dart';
import 'package:stream_hub/data/services/subscription_local_service.dart';
import 'package:stream_hub/data/services/subscription_remote_service.dart';
import 'package:stream_hub/data/repositories/subscription_repository.dart';
import 'package:stream_hub/data/services/free_tv_slot_service.dart';

class AppBinding extends Bindings {
  @override
  void dependencies() {
    StreamEngineBinding().dependencies();
    IptvCoreBinding().dependencies();
    MediaBinding().dependencies();
    Get.put<TvNavigationService>(TvNavigationService(), permanent: true);

    final downloadRepo = DownloadRepositoryImpl();
    Get.put<DownloadRepository>(downloadRepo, permanent: true);
    Get.put<DownloadService>(
      DownloadService(repository: downloadRepo),
      permanent: true,
    );
    EPGBinding().dependencies();
    Get.find<DatabaseService>();
    final settingsRepo = SettingsRepository();
    final profileRepo = ProfileRepository();
    final providerRepo = ProviderRepository();

    Get.put<SettingsRepository>(settingsRepo, permanent: true);
    Get.put<ProfileRepository>(profileRepo, permanent: true);
    Get.put<ProviderRepository>(providerRepo, permanent: true);

    final settingsService = SettingsService(settingsRepo);
    Get.put<SettingsService>(settingsService, permanent: true);
    Get.put<ProfileService>(ProfileService(profileRepo), permanent: true);
    Get.put<ProviderStorageService>(ProviderStorageService(providerRepo), permanent: true);
    Get.put<CacheService>(CacheService(settingsRepo), permanent: true);
    Get.put<ParentalControlService>(
      ParentalControlService(settingsService: settingsService),
      permanent: true,
    );
    
    Get.put<EPGEngine>(EPGEngine(), permanent: true);
    Get.put<TimelineEngine>(TimelineEngine(), permanent: true);

    // Subscription & Paystack Billing Subsystem
    final paystackService = PaystackService();
    Get.put<PaystackService>(paystackService, permanent: true);
    final subscriptionLocalService = SubscriptionLocalService();
    Get.put<SubscriptionLocalService>(subscriptionLocalService, permanent: true);
    final subscriptionRemoteService = SubscriptionRemoteService(paystackService: paystackService);
    Get.put<SubscriptionRemoteService>(subscriptionRemoteService, permanent: true);
    final subscriptionRepo = SubscriptionRepositoryImpl(
      localService: subscriptionLocalService,
      remoteService: subscriptionRemoteService,
    );
    Get.put<SubscriptionRepository>(subscriptionRepo, permanent: true);
    Get.put<FreeTvSlotService>(FreeTvSlotService(), permanent: true);
    
    final loggingService = Get.find<LoggingService>();
    Get.put<XMLTVDownloadService>(XMLTVDownloadService(loggingService), permanent: true);
    Get.put<XMLTVCacheService>(XMLTVCacheService(loggingService), permanent: true);

    final mediaCatalog = Get.find<MediaCatalog>();
    final mediaSourceManager = Get.find<MediaSourceManager>();
    Get.find<MediaSourceRepository>();

    final catalogRepo = CatalogRepositoryImpl(
      mediaCatalog,
      mediaSourceManager,
      loggingService,
    );
    final mediaRepo = MediaRepositoryImpl(mediaCatalog);

    Get.put<CatalogRepository>(catalogRepo, permanent: true);
    Get.put<MediaRepository>(mediaRepo, permanent: true);

    Get.put<CatalogRefreshCoordinator>(
      CatalogRefreshCoordinator(
        catalogRepository: catalogRepo,
        logger: loggingService,
      ),
      permanent: true,
    );

    Get.put<ProviderSyncService>(
      ProviderSyncService(
        repository: providerRepo,
        sourceFactory: Get.find<MediaSourceFactory>(),
        sourceRepo: Get.find<MediaSourceRepository>(),
        catalogRepo: catalogRepo,
        logger: loggingService,
      ),
      permanent: true,
    );

    final databaseService = Get.find<DatabaseService>();

    // Register ActiveProfileService before data-layer services that depend on it.
    if (!Get.isRegistered<ActiveProfileService>()) {
      Get.put<ActiveProfileService>(ActiveProfileService(), permanent: true);
      // Restore the persisted active profile ID from settings.
      unawaited(Get.find<ActiveProfileService>().init());
    }

    Box? favBox;
    try {
      favBox = databaseService.favoritesBox;
    } catch (e) {
      loggingService.warning(
        'Favorites Hive box unavailable during AppBinding init',
        tag: 'AppBinding',
        error: e,
      );
    }
    Box? historyBox;
    try {
      historyBox = databaseService.historyBox;
    } catch (e) {
      loggingService.warning(
        'History Hive box unavailable during AppBinding init',
        tag: 'AppBinding',
        error: e,
      );
    }

    Get.put<HistoryService>(
      HistoryService(logger: loggingService, box: historyBox),
      permanent: true,
    );
    Get.put<FavoriteService>(
      FavoriteService(logger: loggingService, box: favBox),
      permanent: true,
    );
    Get.put<HistoryRepository>(HistoryRepositoryImpl(Get.find<HistoryService>()), permanent: true);
    final favoriteRepo = FavoriteRepositoryImpl(Get.find<FavoriteService>(), catalogRepo);
    Get.put<FavoriteRepository>(favoriteRepo, permanent: true);

    final tmdbCatalogService = TMDBCatalogService(logger: loggingService);
    Get.put<TMDBCatalogService>(tmdbCatalogService, permanent: true);

    final streamMatchingService = StreamMatchingService(
      catalogRepository: catalogRepo,
      providerRepository: providerRepo,
      mediaLibrary: Get.isRegistered<MediaLibrary>() ? Get.find<MediaLibrary>() : null,
      logger: loggingService,
    );
    Get.put<StreamMatchingService>(streamMatchingService, permanent: true);

    final mediaWatchlistService = MediaWatchlistService(logger: loggingService);
    Get.put<MediaWatchlistService>(mediaWatchlistService, permanent: true);
    unawaited(mediaWatchlistService.init().then((_) {
      mediaWatchlistService.startMatchingWatcher(
        catalogRepository: catalogRepo,
        streamMatchingService: streamMatchingService,
      );
    }));

    Get.put<LiveTVHomeController>(
      LiveTVHomeController(
        mediaEngine: Get.find<MediaEngine>(),
        mediaLibrary: Get.find<MediaLibrary>(),
        catalogRepository: catalogRepo,
        favoriteRepository: favoriteRepo,
      ),
      permanent: true,
    );

    Get.put<LiveTVController>(
      LiveTVController(
        mediaEngine: Get.find<MediaEngine>(),
        mediaLibrary: Get.find<MediaLibrary>(),
        catalogRepository: catalogRepo,
        favoriteRepository: favoriteRepo,
      ),
      permanent: true,
    );
    Get.put<CategoryController>(
      CategoryController(
        mediaEngine: Get.find<MediaEngine>(),
        mediaLibrary: Get.find<MediaLibrary>(),
        catalogRepository: catalogRepo,
        favoriteRepository: favoriteRepo,
      ),
      permanent: true,
    );
    Get.put<FavoritesController>(
      FavoritesController(
        mediaEngine: Get.find<MediaEngine>(),
        mediaLibrary: Get.find<MediaLibrary>(),
        catalogRepository: catalogRepo,
        favoriteRepository: favoriteRepo,
      ),
      permanent: true,
    );
    Get.put<ProviderController>(
      ProviderController(
        mediaEngine: Get.find<MediaEngine>(),
        mediaLibrary: Get.find<MediaLibrary>(),
        catalogRepository: catalogRepo,
        favoriteRepository: favoriteRepo,
      ),
      permanent: true,
    );
    Get.put<LiveTVLibraryController>(
      LiveTVLibraryController(
        mediaEngine: Get.find<MediaEngine>(),
        mediaLibrary: Get.find<MediaLibrary>(),
        catalogRepository: catalogRepo,
        favoriteRepository: favoriteRepo,
      ),
      permanent: true,
    );

    if (!Get.isRegistered<FirebaseService>()) {
      Get.put<FirebaseService>(FirebaseService(), permanent: true);
    }

    if (!Get.isRegistered<AuthService>()) {
      Get.put<AuthService>(AuthService(), permanent: true);
    }
    if (!Get.isRegistered<AuthLocalStorageService>()) {
      Get.put<AuthLocalStorageService>(
        AuthLocalStorageService(),
        permanent: true,
      );
    }
    if (!Get.isRegistered<AuthRepository>()) {
      final firebaseService = Get.isRegistered<FirebaseService>()
          ? Get.find<FirebaseService>()
          : null;
      Get.put<AuthRepository>(
        AuthRepository(
          authService: Get.find<AuthService>(),
          localStorage: Get.find<AuthLocalStorageService>(),
          firebaseService: firebaseService,
        ),
        permanent: true,
      );
    }
    if (!Get.isRegistered<AuthController>()) {
      final repository = Get.isRegistered<AuthRepository>()
          ? Get.find<AuthRepository>()
          : null;
      Get.lazyPut<AuthController>(
        () => AuthController(repository: repository),
        fenix: true,
      );
    }

    if (!Get.isRegistered<CloudSyncService>()) {
      Get.put<CloudSyncService>(CloudSyncService(), permanent: true);
    }

    if (!Get.isRegistered<AppUpdateService>()) {
      Get.put<AppUpdateService>(AppUpdateService(), permanent: true);
    }
  }
}