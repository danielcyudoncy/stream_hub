import 'dart:async';
import 'dart:math' as math;

import 'package:get/get.dart';
import 'package:stream_hub/core/errors/exceptions.dart';
import 'package:stream_hub/core/logging/logging_service.dart';
import 'package:stream_hub/core/media/account_metadata_provider.dart';
import 'package:stream_hub/core/media/enums/media_source_type.dart';
import 'package:stream_hub/core/media/enums/media_type.dart';
import 'package:stream_hub/core/media/media_source_factory.dart';
import 'package:stream_hub/data/repositories/catalog_repository.dart';
import 'package:stream_hub/data/repositories/media_source_repository.dart';
import 'package:stream_hub/data/repositories/provider_repository.dart';
import 'package:stream_hub/modules/provider_manager/models/provider_enums.dart';
import 'package:stream_hub/modules/provider_manager/models/provider_model.dart';

class ProviderSyncResult {
  final ProviderModel provider;
  final bool success;
  final String? message;

  const ProviderSyncResult({
    required this.provider,
    required this.success,
    this.message,
  });
}

/// Owns the full sync flow for a provider: creates and registers the media
/// source, pulls the catalog, and persists the resulting status on the
/// [ProviderModel]. Controllers and startup flows both delegate here so sync
/// behavior stays in one place.
class ProviderSyncService extends GetxService {
  final ProviderRepository _repository;
  final MediaSourceFactory _sourceFactory;
  final MediaSourceRepository _sourceRepo;
  final CatalogRepository _catalogRepo;
  final LoggingService _logger;

  final RxBool isSyncing = false.obs;
  final RxBool isHydratingCache = false.obs;
  final RxString currentSyncMessage = ''.obs;
  final RxDouble syncProgress = 0.0.obs;
  final RxString activeProviderName = ''.obs;

  /// True while either hydrating local playlist cache or syncing from network.
  bool get isPreparingCatalog => isHydratingCache.value || isSyncing.value;

  Future<void>? _startupSyncInFlight;

  ProviderSyncService({
    required ProviderRepository repository,
    required MediaSourceFactory sourceFactory,
    required MediaSourceRepository sourceRepo,
    required CatalogRepository catalogRepo,
    required LoggingService logger,
  }) : _repository = repository,
       _sourceFactory = sourceFactory,
       _sourceRepo = sourceRepo,
       _catalogRepo = catalogRepo,
       _logger = logger;

  /// Default minimum interval before automatic startup re-sync downloads a
  /// provider catalog again. Manual/explicit syncs bypass this TTL.
  static const Duration defaultMinSyncInterval = Duration(hours: 6);

  Future<bool> _isFresh(ProviderModel provider, Duration minInterval) async {
    final lastSync = provider.lastSync;
    if (lastSync == null || provider.status != ProviderStatus.active) {
      return false;
    }
    if (DateTime.now().difference(lastSync) >= minInterval) {
      return false;
    }
    // Never skip sync if the in-memory catalog does not actually hold items
    // for this provider (e.g. cold start or hot restart).
    try {
      final all = await _catalogRepo.getAllItems();
      return all.any((item) => item.providerId == provider.id);
    } catch (_) {
      return false;
    }
  }

  /// Syncs every enabled provider. Providers are synced sequentially so
  /// concurrent servers are never hammered at once.
  Future<List<ProviderSyncResult>> syncAll({
    bool force = false,
    Duration minSyncInterval = defaultMinSyncInterval,
  }) async {
    final List<ProviderModel> providers;
    try {
      providers = await _repository.getAllProviders();
    } catch (e) {
      _logger.warning(
        'Failed to load providers for startup sync',
        tag: 'ProviderSyncService',
        error: e,
      );
      return const [];
    }

    final enabledProviders = providers.where((p) => p.enabled).toList();
    if (enabledProviders.isEmpty) return const [];

    isSyncing.value = true;
    syncProgress.value = 0.0;
    try {
      final results = <ProviderSyncResult>[];
      for (var i = 0; i < enabledProviders.length; i++) {
        final provider = enabledProviders[i];
        if (!force && await _isFresh(provider, minSyncInterval)) {
          _logger.info(
            'Skipping sync for fresh provider "${provider.name}" '
            '(last synced ${provider.lastSync})',
            tag: 'ProviderSyncService',
          );
          results.add(ProviderSyncResult(provider: provider, success: true));
          syncProgress.value = (i + 1) / enabledProviders.length;
          continue;
        }
        activeProviderName.value = provider.name;
        currentSyncMessage.value =
            'Syncing playlist ${i + 1} of ${enabledProviders.length}: "${provider.name}"...';
        syncProgress.value = i / enabledProviders.length;

        results.add(await syncProvider(provider));
      }
      syncProgress.value = 1.0;
      currentSyncMessage.value = 'All playlists up to date';
      return results;
    } finally {
      _scheduleSyncReset();
    }
  }

  /// Ensures the in-memory catalog is populated on startup without blocking
  /// app launch: hydrates any valid local cache first (offline-first), then
  /// runs [syncPrimaryProviderAndQueueRemainder] in the background.
  ///
  /// Concurrent calls (from splash, home, or Live TV) share the same in-flight
  /// future so duplicate startup syncs are never launched.
  Future<void> ensureStartupSync({
    bool force = false,
    Duration minSyncInterval = defaultMinSyncInterval,
  }) {
    final existing = _startupSyncInFlight;
    if (existing != null) return existing;

    final future = _runStartupSync(
      force: force,
      minSyncInterval: minSyncInterval,
    );
    _startupSyncInFlight = future;
    future.whenComplete(() {
      if (identical(_startupSyncInFlight, future)) {
        _startupSyncInFlight = null;
      }
    });
    return future;
  }

  Future<void> _runStartupSync({
    required bool force,
    required Duration minSyncInterval,
  }) async {
    await _hydrateCatalogFromLocalCache();
    await syncPrimaryProviderAndQueueRemainder(
      force: force,
      minSyncInterval: minSyncInterval,
    );
  }

  /// Warms the in-memory catalog from any locally cached playlists so Live TV
  /// can render channels immediately on cold start without waiting for network.
  Future<void> _hydrateCatalogFromLocalCache() async {
    final List<ProviderModel> providers;
    try {
      providers = await _repository.getAllProviders();
    } catch (e) {
      _logger.warning(
        'Failed to load providers for cache hydration',
        tag: 'ProviderSyncService',
        error: e,
      );
      return;
    }

    final enabledProviders = providers.where((p) => p.enabled).toList();
    if (enabledProviders.isEmpty) return;

    isHydratingCache.value = true;
    try {
      for (final provider in enabledProviders) {
        final existing = await _catalogRepo.getByProviderAndType(
          provider.id,
          MediaType.channel,
        );
        if (existing.isNotEmpty) continue;

        final sourceType = _toMediaSourceType(provider.providerType);
        if (sourceType == null) continue;

        try {
          final source = _sourceFactory.create(
            provider.id,
            sourceType,
            _buildConfig(provider, sourceType),
          );
          await _sourceRepo.register(source);
          await source.initialize();
          final cachedChannels = await source.getChannels();
          if (cachedChannels.isNotEmpty) {
            await _catalogRepo.upsertItems(cachedChannels);
            _logger.info(
              'Hydrated ${cachedChannels.length} cached channels for "${provider.name}"',
              tag: 'ProviderSyncService',
            );
          }
        } catch (e) {
          _logger.warning(
            'Failed to hydrate cached playlist for "${provider.name}"',
            tag: 'ProviderSyncService',
            error: e,
          );
        }
      }
    } finally {
      isHydratingCache.value = false;
    }
  }

  /// Syncs the primary (first) enabled provider so the user can immediately
  /// enter a populated Home screen, and queues all remaining providers to
  /// sync in the background with the progress indicator.
  Future<ProviderSyncResult?> syncPrimaryProviderAndQueueRemainder({
    bool force = false,
    Duration minSyncInterval = defaultMinSyncInterval,
  }) async {
    final List<ProviderModel> providers;
    try {
      providers = await _repository.getAllProviders();
    } catch (e) {
      _logger.warning(
        'Failed to load providers for primary sync',
        tag: 'ProviderSyncService',
        error: e,
      );
      return null;
    }

    final enabledProviders = providers.where((p) => p.enabled).toList();
    if (enabledProviders.isEmpty) return null;

    final primary = enabledProviders.first;
    final ProviderSyncResult result;
    if (!force && await _isFresh(primary, minSyncInterval)) {
      _logger.info(
        'Skipping primary sync for fresh provider "${primary.name}" '
        '(last synced ${primary.lastSync})',
        tag: 'ProviderSyncService',
      );
      result = ProviderSyncResult(provider: primary, success: true);
    } else {
      isSyncing.value = true;
      activeProviderName.value = primary.name;
      currentSyncMessage.value = 'Syncing "${primary.name}" for initial view...';
      syncProgress.value = 1 / enabledProviders.length;
      result = await syncProvider(primary);
    }

    if (enabledProviders.length > 1) {
      // Run remaining providers in background without blocking
      _syncRemainingProviders(
        enabledProviders.sublist(1),
        totalCount: enabledProviders.length,
        force: force,
        minSyncInterval: minSyncInterval,
      );
    } else if (isSyncing.value) {
      _scheduleSyncReset();
    }

    return result;
  }

  Future<void> _syncRemainingProviders(
    List<ProviderModel> remaining, {
    required int totalCount,
    bool force = false,
    Duration minSyncInterval = defaultMinSyncInterval,
  }) async {
    try {
      for (var i = 0; i < remaining.length; i++) {
        final provider = remaining[i];
        if (!force && await _isFresh(provider, minSyncInterval)) {
          _logger.info(
            'Skipping background sync for fresh provider "${provider.name}" '
            '(last synced ${provider.lastSync})',
            tag: 'ProviderSyncService',
          );
          continue;
        }
        final currentNumber = i + 2; // e.g. 2 of 3
        activeProviderName.value = provider.name;
        currentSyncMessage.value =
            'Syncing playlist $currentNumber of $totalCount: "${provider.name}"...';
        syncProgress.value = currentNumber / totalCount;

        await syncProvider(provider);
      }
      syncProgress.value = 1.0;
      currentSyncMessage.value = 'All playlists up to date';
    } catch (e) {
      _logger.warning(
        'Background remaining provider sync failed',
        tag: 'ProviderSyncService',
        error: e,
      );
    } finally {
      _scheduleSyncReset();
    }
  }

  Timer? _resetTimer;

  void _scheduleSyncReset() {
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 3), () {
      isSyncing.value = false;
      currentSyncMessage.value = '';
      activeProviderName.value = '';
    });
  }

  Future<ProviderModel?> _mergeProviderUpdate(
    ProviderModel fallback,
    ProviderModel Function(ProviderModel current) transform,
  ) async {
    final latest = await _repository.getProviderById(fallback.id);
    if (latest == null) return null; // Provider was deleted during sync.
    return _repository.updateProvider(transform(latest));
  }

  Future<ProviderSyncResult> syncProvider(ProviderModel provider) async {
    final sourceType = _toMediaSourceType(provider.providerType);
    if (sourceType == null) {
      return ProviderSyncResult(
        provider: provider,
        success: false,
        message: 'Unsupported provider type "${provider.providerType.displayName}".',
      );
    }

    activeProviderName.value = provider.name;
    _bumpSyncProgress(0.15);
    currentSyncMessage.value = 'Connecting to "${provider.name}"...';

    try {
      final source = _sourceFactory.create(
        provider.id,
        sourceType,
        _buildConfig(provider, sourceType),
      );
      await _sourceRepo.register(source);

      _bumpSyncProgress(0.35);
      currentSyncMessage.value = 'Importing playlist "${provider.name}"...';
      final result = await _catalogRepo.syncSource(provider.id);

      if (result.success) {
        final account = source is AccountMetadataProvider
            ? (source as AccountMetadataProvider).accountMetadata
            : null;

        _bumpSyncProgress(0.85);
        currentSyncMessage.value = 'Saving playlist "${provider.name}"...';
        await _mergeProviderUpdate(
          provider,
          (latest) => latest.copyWith(
            status: ProviderStatus.active,
            lastSync: DateTime.now(),
            accountCreatedAt: account?.createdAt,
            accountExpiresAt: account?.expiresAt,
            accountStatus: account?.status,
            accountIsTrial: account?.isTrial,
            accountMaxConnections: account?.maxConnections,
          ),
        );

        // Orchestrate XMLTV Sync asynchronously in the background so
        // channel playback and UI navigation are not delayed.
        if (result.epgUrl != null && result.epgUrl!.isNotEmpty) {
          unawaited(_syncEpgInBackground(provider, result.epgUrl!));
        }

        _bumpSyncProgress(1.0);
        currentSyncMessage.value = 'Playlist "${provider.name}" ready';
        return ProviderSyncResult(provider: provider, success: true);
      } else {
        currentSyncMessage.value = '';
        await _mergeProviderUpdate(
          provider,
          (latest) => latest.copyWith(status: ProviderStatus.error),
        );
        return ProviderSyncResult(
          provider: provider,
          success: false,
          message: _friendlySyncMessage(result.error, provider),
        );
      }
    } catch (e) {
      _logger.warning('Provider sync failed', tag: 'ProviderSyncService', error: e);
      final message = _friendlySyncMessage(
        e is ApplicationException ? e.message : null,
        provider,
      );
      currentSyncMessage.value = '';
      try {
        await _mergeProviderUpdate(
          provider,
          (latest) => latest.copyWith(status: ProviderStatus.error),
        );
      } catch (_) {}
      return ProviderSyncResult(provider: provider, success: false, message: message);
    }
  }

  Future<void> _syncEpgInBackground(ProviderModel provider, String epgUrl) async {
    try {
      _logger.info('Starting background EPG sync for "${provider.name}"', tag: 'ProviderSyncService');
      final epgSourceId = '${provider.id}_epg';
      final xmltvSource = _sourceFactory.create(
        epgSourceId,
        MediaSourceType.xmltv,
        {'sourceUrl': epgUrl},
      );
      await _sourceRepo.register(xmltvSource);
      await _catalogRepo.syncSource(epgSourceId);
      _logger.info('Background EPG sync completed for "${provider.name}"', tag: 'ProviderSyncService');
    } catch (e) {
      _logger.warning('Background EPG sync failed for provider ${provider.id}', tag: 'ProviderSyncService', error: e);
    }
  }

  /// Advances [syncProgress] monotonically so coarse per-provider stages never
  /// regress the overall "provider i of N" ratio shown by batch syncs.
  void _bumpSyncProgress(double target) {
    syncProgress.value = math.max(syncProgress.value, target);
  }

  Map<String, dynamic> _buildConfig(ProviderModel provider, MediaSourceType sourceType) {
    final config = <String, dynamic>{
      'sourceUrl': provider.serverUrl ?? '',
    };
    if (provider.username != null) config['username'] = provider.username;
    if (provider.password != null) config['password'] = provider.password;
    if (sourceType == MediaSourceType.stalker) {
      config['portalUrl'] = provider.serverUrl ?? '';
      if (provider.macAddress != null) {
        config['macAddress'] = provider.macAddress;
      }
    }
    return config;
  }

  MediaSourceType? _toMediaSourceType(ProviderType type) {
    switch (type) {
      case ProviderType.m3u:
        return MediaSourceType.m3u;
      case ProviderType.xtream:
        return MediaSourceType.xtream;
      case ProviderType.stalker:
        return MediaSourceType.stalker;
      case ProviderType.xmltv:
        return MediaSourceType.xmltv;
      case ProviderType.custom:
        return MediaSourceType.custom;
    }
  }

  String _friendlySyncMessage(String? raw, ProviderModel provider) {
    if (raw == null || raw.isEmpty) {
      return 'Could not connect to "${provider.name}". Check that the server is online and your credentials are correct.';
    }
    if (raw.contains('SocketException') || raw.contains('Failed host lookup')) {
      return 'Could not reach "${provider.name}" server. Check that the server URL is correct and you are online.';
    }
    if (raw.contains('TimeoutException') || raw.toLowerCase().contains('timed out')) {
      return 'Connection to "${provider.name}" timed out. Please try again.';
    }
    return raw;
  }
}
