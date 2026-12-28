import 'dart:async';

import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:stream_hub/core/media/enums/media_type.dart';
import 'package:stream_hub/core/media/enums/playback_engine_preference.dart';
import 'package:stream_hub/core/media/player/exo_player_surface_view_adapter.dart';
import 'package:stream_hub/core/media/player/ijk_player_adapter.dart';
import 'package:stream_hub/core/media/player/vlc_player_adapter.dart';
import 'package:stream_hub/core/media/stream_resolver.dart';
import 'package:stream_hub/core/media/stream_resolvers/m3u_stream_resolver.dart';
import 'package:stream_hub/core/iptv/models/player_negotiation.dart';
import 'package:stream_hub/core/streaming/repositories/stream_repository.dart';
import 'package:stream_hub/data/repositories/history_repository.dart';
import 'package:stream_hub/modules/player/controllers/player_controller.dart';
import 'package:stream_hub/modules/settings/settings_controller.dart';
import '../../../data/models/media_item.dart';
import '../../../data/models/channel.dart';
import '../../epg/controllers/guide_controller.dart';
import '../../../data/repositories/catalog_repository.dart';
import '../../../data/repositories/favorite_repository.dart';
import '../../../data/repositories/provider_repository.dart';
import '../../../data/services/database_service.dart';
import '../../../data/services/catalog_refresh_coordinator.dart';
import '../../../data/services/provider_sync_service.dart';
import '../../../core/media/media_engine.dart';
import '../../../core/media/media_library.dart';
import '../../../core/services/screen_awake_service.dart';
import '../../free_live_tv/controllers/free_live_tv_controller.dart';

class LiveTVController extends GetxController {
  final MediaEngine mediaEngine;
  final MediaLibrary mediaLibrary;
  final CatalogRepository catalogRepository;
  final FavoriteRepository? favoriteRepository;
  final HistoryRepository? historyRepository;
  final StreamResolver streamResolver;
  StreamSubscription? _catalogSubscription;

  LiveTVController({
    required this.mediaEngine,
    required this.mediaLibrary,
    required this.catalogRepository,
    this.favoriteRepository,
    this.historyRepository,
    StreamResolver? streamResolver,
  }) : streamResolver = streamResolver ?? M3UStreamResolver();

  final List<MediaItem> _allChannels = <MediaItem>[];
  final List<MediaItem> _allCategories = <MediaItem>[];

  /// Normalized category token -> channel ids that carry that token in their
  /// genre / group / category metadata. Built once per catalog load so category
  /// filtering becomes set lookups instead of per-channel string scans.
  final Map<String, Set<String>> _categoryChannelIndex =
      <String, Set<String>>{};

  final RxList<MediaItem> channels = <MediaItem>[].obs;
  final RxList<MediaItem> filteredChannels = <MediaItem>[].obs;
  final RxList<MediaItem> favorites = <MediaItem>[].obs;
  final RxList<MediaItem> recentChannels = <MediaItem>[].obs;
  final RxList<String> categories = <String>[].obs;
  final RxList<String> providers = <String>[].obs;
  final RxList<String> languages = <String>[].obs;
  final RxList<String> countries = <String>[].obs;
  final RxList<String> resolutions = <String>[].obs;

  final RxString selectedView = 'grid'.obs;
  final RxString selectedCategory = 'All Channels'.obs;
  final RxString selectedProvider = ''.obs;
  final RxString selectedLanguage = ''.obs;
  final RxString selectedCountry = ''.obs;
  final RxString selectedResolution = ''.obs;
  final RxString selectedSort = 'alphabetical'.obs;
  final RxString searchQuery = ''.obs;
  final RxBool showFavoritesOnly = false.obs;
  final RxBool showRecentlyAdded = false.obs;
  final RxBool isLoading = true.obs;
  final Rxn<MediaItem> featuredChannel = Rxn<MediaItem>();
  final Rxn<MediaItem> activePlayingChannel = Rxn<MediaItem>();
  final Rxn<PlayerController> _inlinePlayerController = Rxn<PlayerController>();
  PlayerController? get inlinePlayerController => _inlinePlayerController.value;
  set inlinePlayerController(PlayerController? ctrl) =>
      _inlinePlayerController.value = ctrl;
  bool hasBeenLandscapeInFullscreen = false;
  final Rxn<String> scrollToChannelId = Rxn<String>();

  StreamSubscription? _favoriteSubscription;
  Worker? _activeProviderWorker;
  late final String _wakeLockOwner =
      'LiveTVController#${identityHashCode(this)}';
  bool _isLoadingLiveTv = false;
  bool _needsLiveTvReload = false;

  /// Serialized refresh that ensures catalog update bursts never result in
  /// dropped reloads or incomplete channel lists.
  Future<void> reloadLiveTVData() async {
    if (_isLoadingLiveTv) {
      _needsLiveTvReload = true;
      return;
    }
    _isLoadingLiveTv = true;
    try {
      do {
        _needsLiveTvReload = false;
        await _loadLiveTVData();
      } while (_needsLiveTvReload);
      if (_allChannels.isEmpty && Get.isRegistered<ProviderSyncService>()) {
        unawaited(Get.find<ProviderSyncService>().ensureStartupSync());
      }
    } finally {
      _isLoadingLiveTv = false;
    }
  }

  @override
  void onInit() {
    super.onInit();
    if (Get.isRegistered<ProviderRepository>()) {
      final providerRepo = Get.find<ProviderRepository>();
      selectedProvider.value = providerRepo.activeProviderId.value;
      _activeProviderWorker = ever(providerRepo.activeProviderId, (id) {
        if (selectedProvider.value != id) {
          setProvider(id);
        }
      });
    }
    _loadLiveTVData();
    _subscribeToCatalogUpdates();
    if (favoriteRepository != null) {
      _favoriteSubscription = favoriteRepository!.watchUpdates().listen(
        (_) => _syncFavoritesFromRepo(),
      );
    }
  }

  void _subscribeToCatalogUpdates() {
    // Subscribe exactly once. When the CatalogRefreshCoordinator is registered
    // it already consumes catalogRepository.watchUpdates() (debounced), so a
    // second raw subscription used to fire a duplicate full reload after every
    // catalog refresh burst.
    if (Get.isRegistered<CatalogRefreshCoordinator>()) {
      final coordinator = Get.find<CatalogRefreshCoordinator>();
      _catalogSubscription = coordinator.refreshSignal.listen((_) {
        reloadLiveTVData();
      });
    } else {
      _catalogSubscription = catalogRepository.watchUpdates().listen((_) {
        reloadLiveTVData();
      });
    }
  }

  void _initInlinePlayer() {
    if (inlinePlayerController != null) return;
    if (!Get.isRegistered<StreamRepository>()) return;

    // Resolve optimal in-tree embedded player engine based on user preference and device capability.
    // NativeActivity is an external Activity and cannot be embedded in a widget tree.
    PlaybackEngineKind chosenEngine = PlaybackEngineKind.mediaKit;
    final settingsCtrl = Get.isRegistered<SettingsController>()
        ? Get.find<SettingsController>()
        : null;
    if (settingsCtrl != null) {
      final pref = settingsCtrl.preferredPlayer.value;
      if (pref == PlaybackEnginePreference.exoPlayer &&
          ExoPlayerSurfaceViewAdapter.isSupported) {
        chosenEngine = PlaybackEngineKind.exoPlayer;
      } else if (pref == PlaybackEnginePreference.vlc &&
          VlcPlayerAdapter.isSupported) {
        chosenEngine = PlaybackEngineKind.vlc;
      } else if (pref == PlaybackEnginePreference.ijk &&
          IjkPlayerAdapter.isSupported) {
        chosenEngine = PlaybackEngineKind.ijk;
      } else if (pref == PlaybackEnginePreference.mediaKit) {
        chosenEngine = PlaybackEngineKind.mediaKit;
      } else {
        // Auto: Prefer ExoPlayer surface view on Android if supported, otherwise MediaKit
        if (ExoPlayerSurfaceViewAdapter.isSupported) {
          chosenEngine = PlaybackEngineKind.exoPlayer;
        } else {
          chosenEngine = PlaybackEngineKind.mediaKit;
        }
      }
    } else if (ExoPlayerSurfaceViewAdapter.isSupported) {
      chosenEngine = PlaybackEngineKind.exoPlayer;
    }

    inlinePlayerController = PlayerController(
      engineKind: chosenEngine,
      streamRepository: Get.isRegistered<StreamRepository>()
          ? Get.find<StreamRepository>()
          : null,
      historyRepository:
          historyRepository ??
          (Get.isRegistered<HistoryRepository>()
              ? Get.find<HistoryRepository>()
              : null),
      favoriteRepository: favoriteRepository,
      catalogRepository: catalogRepository,
    );
    inlinePlayerController!.onInit();
  }

  Future<void> _syncFavoritesFromRepo() async {
    final favList = await favoriteRepository?.getAll() ?? [];
    final favIds = favList.map((f) => f.id).toSet();

    for (var i = 0; i < _allChannels.length; i++) {
      final item = _allChannels[i];
      final isFav = favIds.contains(item.id);
      if (item.favorite != isFav) {
        _allChannels[i] = item.copyWith(favorite: isFav);
      }
    }

    _updateCategoriesAndFilters(favIds);
  }

  @override
  void onClose() {
    _activeProviderWorker?.dispose();
    _activeProviderWorker = null;
    _catalogSubscription?.cancel();
    _favoriteSubscription?.cancel();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    inlinePlayerController?.stop();
    inlinePlayerController?.onClose();
    if (Get.isRegistered<ScreenAwakeService>()) {
      Get.find<ScreenAwakeService>().setEnabled(false, owner: _wakeLockOwner);
    }
    super.onClose();
  }

  /// Extracts a [MediaItem] from GetX navigation arguments, or returns null
  /// when no channel argument was provided.
  MediaItem? _extractChannelArg(dynamic args) {
    if (args is Map) {
      if (args['channel'] is MediaItem) return args['channel'] as MediaItem;
      if (args['item'] is MediaItem) return args['item'] as MediaItem;
    } else if (args is MediaItem) {
      return args;
    }
    return null;
  }

  String? _lastHandledChannelId;

  void handleNavigationArguments() {
    final targetChannel = _extractChannelArg(Get.arguments);
    if (targetChannel == null) return;
    if (_lastHandledChannelId == targetChannel.id &&
        activePlayingChannel.value?.id == targetChannel.id) {
      return;
    }
    _lastHandledChannelId = targetChannel.id;

    if (targetChannel.providerId.isNotEmpty &&
        selectedProvider.value != targetChannel.providerId &&
        providers.contains(targetChannel.providerId)) {
      setProvider(targetChannel.providerId);
    }

    // Prefer the fully-loaded Channel instance from _allChannels (which has
    // streamUrl, correct metadata, etc.) over the raw MediaItem passed from
    // search results, which may be missing URL metadata.
    final matched =
        _allChannels.firstWhereOrNull((c) => c.id == targetChannel.id) ??
        _allChannels.firstWhereOrNull(
          (c) =>
              c.title.trim().toLowerCase() ==
              targetChannel.title.trim().toLowerCase(),
        ) ??
        targetChannel;

    String? foundCat;
    final candidates = <String>[];

    // Check category ID mappings from _allCategories (e.g. Xtream numeric categoryId)
    final catId = matched.metadata['categoryId']?.toString() ??
        matched.metadata['category_id']?.toString() ??
        targetChannel.metadata['categoryId']?.toString() ??
        targetChannel.metadata['category_id']?.toString();
    if (catId != null && catId.isNotEmpty) {
      final categoryItem = _allCategories.firstWhereOrNull(
        (c) =>
            c.id == catId ||
            c.id == 'xtream-live-cat-$catId' ||
            c.metadata['category_id']?.toString() == catId ||
            c.metadata['categoryId']?.toString() == catId,
      );
      if (categoryItem != null && categoryItem.title.trim().isNotEmpty) {
        candidates.add(categoryItem.title.trim());
      }
    }

    final catName = matched.metadata['category_name']?.toString() ??
        targetChannel.metadata['category_name']?.toString() ??
        '';
    if (catName.trim().isNotEmpty) candidates.add(catName.trim());

    final groupTitle = matched.metadata['groupTitle']?.toString() ??
        matched.metadata['group_title']?.toString() ??
        targetChannel.metadata['groupTitle']?.toString() ??
        '';
    if (groupTitle.trim().isNotEmpty) candidates.add(groupTitle.trim());

    final catMeta = matched.metadata['category']?.toString() ??
        targetChannel.metadata['category']?.toString() ??
        '';
    if (catMeta.trim().isNotEmpty) candidates.add(catMeta.trim());

    final group = matched.metadata['group']?.toString() ?? '';
    if (group.trim().isNotEmpty) candidates.add(group.trim());

    final genreMeta = matched.metadata['genre']?.toString() ?? '';
    if (genreMeta.trim().isNotEmpty) candidates.add(genreMeta.trim());

    candidates.addAll(matched.genres);
    candidates.addAll(targetChannel.genres);

    // 1. Exact match
    for (final raw in candidates) {
      if (raw.trim().isEmpty) continue;
      final target = raw.trim().toLowerCase();
      foundCat = categories.firstWhereOrNull((c) => c.toLowerCase() == target);
      if (foundCat != null) break;
    }

    // 2. Contains match (ignoring 'All Channels', '★ Favorites', '🕒 Recent')
    if (foundCat == null) {
      for (final raw in candidates) {
        if (raw.trim().isEmpty) continue;
        final target = raw.trim().toLowerCase();
        foundCat = categories.firstWhereOrNull((c) {
          final cl = c.toLowerCase();
          return cl != 'all channels' &&
              cl != '★ favorites' &&
              cl != '🕒 recent' &&
              (cl.contains(target) || target.contains(cl));
        });
        if (foundCat != null) break;
      }
    }

    if (foundCat == null && (matched.favorite || targetChannel.favorite)) {
      if (categories.contains('★ Favorites')) {
        foundCat = '★ Favorites';
      }
    }

    if (foundCat != null) {
      setCategory(foundCat);
      if (Get.isRegistered<GuideController>()) {
        Get.find<GuideController>().setCategory(foundCat);
      }
    }

    openChannel(matched);
    scrollToChannelId.value = matched.id;
  }

  Future<void> _loadLiveTVData() async {
    isLoading.value = true;
    try {
      final liveChannels = await catalogRepository.getByType(MediaType.channel);

      final favList = await favoriteRepository?.getAll() ?? [];
      final favIds = favList.map((f) => f.id).toSet();

      final mappedChannels = liveChannels.map((item) {
        if (favIds.contains(item.id) || item.favorite) {
          return item.copyWith(favorite: true);
        }
        return item;
      }).toList();

      for (final item in mappedChannels) {
        if (item.favorite && !favIds.contains(item.id) && favoriteRepository != null) {
          favoriteRepository!.add(item);
        }
      }

      _allChannels
        ..clear()
        ..addAll(mappedChannels);

      final allCategories = await catalogRepository.getByType(
        MediaType.collection,
      );
      _allCategories
        ..clear()
        ..addAll(allCategories);

      final providerSet = <String>{};
      for (final item in _allChannels) {
        if (item.providerId.isNotEmpty) {
          providerSet.add(item.providerId);
        }
        if (item.providerType.displayName.isNotEmpty) {
          providerSet.add(item.providerType.displayName);
        }
      }
      providers.assignAll(providerSet.toList()..sort());

      if (selectedProvider.value.isNotEmpty &&
          !providers.contains(selectedProvider.value)) {
        selectedProvider.value = '';
      }

      await _loadRecentChannels();
      _rebuildCategoryChannelIndex();
      _updateCategoriesAndFilters(favIds);

      // Process any channel passed via navigation arguments now that
      // _allChannels is fully loaded, so firstWhereOrNull finds the correct
      // Channel instance (with streamUrl) instead of falling back to the raw
      // MediaItem from the search results.
      final hasChannelArg = _extractChannelArg(Get.arguments) != null;
      if (hasChannelArg) {
        handleNavigationArguments();
      } else {
        // Restore last-watched channel from history if available
        final historyRepo =
            historyRepository ??
            (Get.isRegistered<HistoryRepository>()
                ? Get.find<HistoryRepository>()
                : null);
        if (historyRepo != null) {
          final recentItems = await historyRepo.getRecent(limit: 20);
          final lastWatched = recentItems.firstWhereOrNull(
            (item) => item.mediaType == MediaType.channel,
          );
          if (lastWatched != null) {
            final matched = _allChannels.firstWhereOrNull(
              (c) => c.id == lastWatched.id,
            );
            featuredChannel.value = matched ?? lastWatched;
          } else if (_allChannels.isNotEmpty) {
            featuredChannel.value = _allChannels.first;
          }
        } else if (_allChannels.isNotEmpty) {
          featuredChannel.value = _allChannels.first;
        }
      }
    } catch (e) {
      // Log error
    } finally {
      isLoading.value = false;
    }
  }

  Set<String> _loadHiddenCategories() {
    try {
      if (Get.isRegistered<DatabaseService>()) {
        final db = Get.find<DatabaseService>();
        final saved = db.settingsBox.get('hidden_categories');
        if (saved is List) {
          final set = saved.cast<String>().toSet();
          final expanded = <String>{...set};
          for (final raw in set) {
            final trimmed = raw.trim();
            expanded.add(trimmed);
            expanded.add(trimmed.toLowerCase());
            expanded.add(trimmed.toLowerCase().replaceAll(' ', '_'));
            expanded.add(
              trimmed.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), ''),
            );

            for (final cat in _allCategories) {
              if (cat.id == raw ||
                  cat.title == raw ||
                  cat.title.toLowerCase() == raw.toLowerCase() ||
                  cat.title.toLowerCase().replaceAll(' ', '_') ==
                      raw.toLowerCase()) {
                expanded.add(cat.id);
                expanded.add(cat.title);
                expanded.add(cat.title.trim());
                expanded.add(cat.title.toLowerCase());
                expanded.add(cat.title.toLowerCase().replaceAll(' ', '_'));
                expanded.add(
                  cat.title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), ''),
                );
              }
            }
          }
          return expanded;
        }
      }
    } catch (_) {}
    return <String>{};
  }

  Set<String> _loadHiddenChannels() {
    try {
      if (Get.isRegistered<DatabaseService>()) {
        final db = Get.find<DatabaseService>();
        final saved = db.settingsBox.get('hidden_channels');
        if (saved is List) {
          return saved.cast<String>().toSet();
        }
      }
    } catch (_) {}
    return <String>{};
  }

  /// Rebuilds [_categoryChannelIndex] from the current [_allChannels]. Every
  /// genre/group/category metadata value a channel carries is normalized
  /// (trimmed, lower-cased) and used as a lookup key. Per-channel strings are
  /// scanned only here, not on every filter change.
  void _rebuildCategoryChannelIndex() {
    _categoryChannelIndex.clear();
    for (final item in _allChannels) {
      final channelId = item.id;
      final rawTokens = <String>{
        for (final genre in item.genres) genre,
        item.metadata['genre']?.toString() ?? '',
        item.metadata['category_name']?.toString() ?? '',
        item.metadata['category_id']?.toString() ?? '',
        item.metadata['categoryId']?.toString() ?? '',
        item.metadata['genreId']?.toString() ?? '',
        item.metadata['group_title']?.toString() ?? '',
        item.metadata['group-title']?.toString() ?? '',
        item.metadata['group']?.toString() ?? '',
      };
      for (final raw in rawTokens) {
        final token = raw.trim().toLowerCase();
        if (token.isEmpty) continue;
        _categoryChannelIndex
            .putIfAbsent(token, () => <String>{})
            .add(channelId);
      }
    }
  }

  /// True when [a] and [b] hold the same channels, in the same order, with the
  /// same favorite state — i.e. calling `assignAll` again would be a no-op.
  bool _sameChannelList(List<MediaItem> a, List<MediaItem> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final left = a[i];
      final right = b[i];
      if (left.id != right.id || left.favorite != right.favorite) return false;
    }
    return true;
  }

  bool _sameStringList(List<String> a, List<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  bool _isCategoryHidden(String categoryName, Set<String> hiddenCategories) {
    if (hiddenCategories.isEmpty) return false;
    final trimmed = categoryName.trim();
    if (hiddenCategories.contains(trimmed)) return true;
    final lower = trimmed.toLowerCase();
    if (hiddenCategories.contains(lower)) return true;
    final underscore = lower.replaceAll(' ', '_');
    if (hiddenCategories.contains(underscore)) return true;
    final alphaNumeric = lower.replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (alphaNumeric.isNotEmpty && hiddenCategories.contains(alphaNumeric)) {
      return true;
    }
    return false;
  }

  bool _isChannelHidden(
    MediaItem item,
    Set<String> hiddenChannels,
    Set<String> hiddenCategories,
  ) {
    if (hiddenChannels.contains(item.id)) return true;
    if (hiddenCategories.isEmpty) return false;

    final genreId = item.metadata['genreId']?.toString();
    if (genreId != null && _isCategoryHidden(genreId, hiddenCategories)) {
      return true;
    }

    final catId = item.metadata['category_id']?.toString();
    if (catId != null && _isCategoryHidden(catId, hiddenCategories)) {
      return true;
    }

    for (final genre in item.genres) {
      if (_isCategoryHidden(genre, hiddenCategories)) return true;
    }
    final genreMeta = item.metadata['genre']?.toString();
    if (genreMeta != null && _isCategoryHidden(genreMeta, hiddenCategories)) {
      return true;
    }

    final catMeta = item.metadata['category_name']?.toString();
    if (catMeta != null && _isCategoryHidden(catMeta, hiddenCategories)) {
      return true;
    }

    return false;
  }

  void syncHiddenCategories() {
    _updateCategoriesAndFilters();
  }

  void _updateCategoriesAndFilters([Set<String>? favIds]) {
    final hiddenCategories = _loadHiddenCategories();
    final hiddenChannels = _loadHiddenChannels();

    final unhiddenChannels = _allChannels
        .where(
          (item) => !_isChannelHidden(item, hiddenChannels, hiddenCategories),
        )
        .toList();

    List<MediaItem> activeChannels = selectedProvider.value.isEmpty
        ? List<MediaItem>.from(unhiddenChannels)
        : unhiddenChannels.where((item) {
            return item.providerId == selectedProvider.value ||
                item.providerType.displayName == selectedProvider.value ||
                item.providerType.name == selectedProvider.value;
          }).toList();

    if (activeChannels.isEmpty && unhiddenChannels.isNotEmpty) {
      activeChannels = List<MediaItem>.from(unhiddenChannels);
      selectedProvider.value = '';
    }

    if (!_sameChannelList(channels, activeChannels)) {
      channels.assignAll(activeChannels);
    }

    if (activeChannels.isNotEmpty) {
      final currentFeatured = featuredChannel.value;
      if (currentFeatured == null ||
          !activeChannels.any((c) => c.id == currentFeatured.id)) {
        final liveCandidate = activeChannels.firstWhereOrNull(
          (c) => c is Channel && c.isLive,
        );
        featuredChannel.value = liveCandidate ?? activeChannels.first;
      }
    } else {
      featuredChannel.value = null;
    }

    final effectiveFavIds =
        favIds ??
        (favoriteRepository != null
            ? (favorites.map((f) => f.id).toSet())
            : <String>{});

    favorites.assignAll(
      unhiddenChannels
          .where((item) => effectiveFavIds.contains(item.id) || item.favorite)
          .toList(),
    );

    final languageSet = <String>{};
    final countrySet = <String>{};
    final resolutionSet = <String>{};
    final categorySet = <String>{};

    for (final item in activeChannels) {
      if (item.language != null && item.language!.isNotEmpty) {
        languageSet.add(item.language!);
      }
      if (item.country != null && item.country!.isNotEmpty) {
        countrySet.add(item.country!);
      }
      final res = item.metadata['resolution'] as String?;
      if (res != null && res.isNotEmpty) {
        resolutionSet.add(res);
      }
      for (final genre in item.genres) {
        if (genre.trim().isNotEmpty &&
            !_isCategoryHidden(genre, hiddenCategories)) {
          categorySet.add(genre.trim());
        }
      }
      final genreMeta = item.metadata['genre']?.toString();
      if (genreMeta != null &&
          genreMeta.trim().isNotEmpty &&
          !_isCategoryHidden(genreMeta, hiddenCategories)) {
        categorySet.add(genreMeta.trim());
      }
      final catMeta = item.metadata['category_name']?.toString();
      if (catMeta != null &&
          catMeta.trim().isNotEmpty &&
          !_isCategoryHidden(catMeta, hiddenCategories)) {
        categorySet.add(catMeta.trim());
      }
    }

    for (final cat in _allCategories) {
      final isLive =
          cat.id.startsWith('xtream-live-cat-') ||
          cat.metadata['type'] == 'live' ||
          (!cat.id.startsWith('xtream-vod-cat-') &&
              !cat.id.startsWith('xtream-series-cat-') &&
              cat.metadata['type'] != 'movie' &&
              cat.metadata['type'] != 'series' &&
              cat.metadata['isVod'] != true);
      final matchesProvider =
          selectedProvider.value.isEmpty ||
          cat.providerId == selectedProvider.value ||
          cat.providerType.displayName == selectedProvider.value ||
          cat.providerType.name == selectedProvider.value;
      if (isLive &&
          matchesProvider &&
          cat.title.trim().isNotEmpty &&
          !_isCategoryHidden(cat.title, hiddenCategories) &&
          !hiddenCategories.contains(cat.id)) {
        categorySet.add(cat.title.trim());
      }
    }

    final sortedCategories = categorySet.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final newCategories = [
      'All Channels',
      '★ Favorites',
      '🕒 Recent',
      ...sortedCategories,
    ];
    if (!_sameStringList(categories, newCategories)) {
      categories.assignAll(newCategories);
    }

    if (!categories.contains(selectedCategory.value)) {
      selectedCategory.value = 'All Channels';
    }

    languages.assignAll(languageSet.toList()..sort());
    countries.assignAll(countrySet.toList()..sort());
    resolutions.assignAll(resolutionSet.toList()..sort());

    _applyFilters();
  }

  Future<void> _loadRecentChannels() async {
    try {
      final historyRepo =
          historyRepository ??
          (Get.isRegistered<HistoryRepository>()
              ? Get.find<HistoryRepository>()
              : null);
      if (historyRepo != null) {
        final recentItems = await historyRepo.getRecent(limit: 50);
        final channelItems = recentItems
            .where((item) => item.mediaType == MediaType.channel)
            .toList();
        recentChannels.assignAll(channelItems);
      }
    } catch (_) {}
  }

  void setView(String view) {
    selectedView.value = view;
  }

  void setCategory(String category) {
    selectedCategory.value = category;
    if (category == '★ Favorites') {
      showFavoritesOnly.value = true;
    } else {
      showFavoritesOnly.value = false;
    }
    _applyFilters();
  }

  void setSearchQuery(String query) {
    searchQuery.value = query;
    _applyFilters();
  }

  void setFeaturedChannel(MediaItem channel) {
    featuredChannel.value = channel;
  }

  void setProvider(String provider) {
    if (selectedProvider.value != provider) {
      selectedProvider.value = provider;
    }
    selectedCategory.value = 'All Channels';
    if (Get.isRegistered<ProviderRepository>()) {
      final providerRepo = Get.find<ProviderRepository>();
      if (providerRepo.activeProviderId.value != provider) {
        providerRepo.setActiveProviderId(provider);
      }
    }
    _updateCategoriesAndFilters();
  }

  void setLanguage(String language) {
    selectedLanguage.value = language;
    _applyFilters();
  }

  void setCountry(String country) {
    selectedCountry.value = country;
    _applyFilters();
  }

  void setResolution(String resolution) {
    selectedResolution.value = resolution;
    _applyFilters();
  }

  void setSort(String sort) {
    selectedSort.value = sort;
    _applyFilters();
  }

  void setFavoritesOnly(bool value) {
    showFavoritesOnly.value = value;
    if (value) {
      selectedCategory.value = 'All Channels';
    }
    _applyFilters();
  }

  void setRecentlyAdded(bool value) {
    showRecentlyAdded.value = value;
    _applyFilters();
  }

  void _applyFilters() {
    final isFavMode =
        showFavoritesOnly.value || selectedCategory.value == '★ Favorites';

    var result = isFavMode
        ? List<MediaItem>.from(favorites)
        : List<MediaItem>.from(channels);

    if (searchQuery.value.trim().isNotEmpty) {
      final q = searchQuery.value.trim().toLowerCase();
      result = result.where((item) {
        final titleMatch = item.title.toLowerCase().contains(q);
        final subtitleMatch =
            item.subtitle != null && item.subtitle!.toLowerCase().contains(q);
        final genreMatch = item.genres.any((g) => g.toLowerCase().contains(q));
        final numberMatch =
            item is Channel &&
            item.number != null &&
            item.number!.toLowerCase().contains(q);
        return titleMatch || subtitleMatch || genreMatch || numberMatch;
      }).toList();
    }

    if (!isFavMode) {
      if (selectedCategory.value == '🕒 Recent') {
        final recentIds = recentChannels.map((r) => r.id).toSet();
        result = result.where((item) => recentIds.contains(item.id)).toList();
        final idOrder = {
          for (int i = 0; i < recentChannels.length; i++) recentChannels[i].id: i,
        };
        result.sort(
          (a, b) => (idOrder[a.id] ?? 999).compareTo(idOrder[b.id] ?? 999),
        );
      } else if (selectedCategory.value != 'All Channels' &&
          selectedCategory.value.trim().isNotEmpty) {
        final selectedCat = selectedCategory.value.trim().toLowerCase();

        // Expand the selected category into every normalized token that can map
        // a channel to it (category title/id + raw categoryId) and resolve the
        // matching channel ids from the precomputed index.
        final matchingTokens = <String>{selectedCat};
        for (final cat in _allCategories) {
          if (cat.title.trim().toLowerCase() == selectedCat ||
              cat.id.trim().toLowerCase() == selectedCat) {
            matchingTokens.add(cat.title.trim().toLowerCase());
            matchingTokens.add(cat.id.trim().toLowerCase());
            final rawId = cat.metadata['categoryId']?.toString().trim();
            if (rawId != null && rawId.isNotEmpty) {
              matchingTokens.add(rawId.toLowerCase());
            }
          }
        }

        final matchingIds = <String>{};
        for (final token in matchingTokens) {
          final ids = _categoryChannelIndex[token];
          if (ids != null) {
            matchingIds.addAll(ids);
          }
        }

        if (matchingIds.isEmpty) {
          // The category index has no mapping for this category (e.g. a category
          // surfaced by the provider but not yet indexed, or channels injected
          // directly). Fall back to a direct genre/metadata scan instead of
          // wiping the channel list to an empty state.
          result = result.where((item) {
            final normalized = selectedCat.toLowerCase();
            final hasGenre = item.genres.any(
              (g) => g.toLowerCase() == normalized,
            );
            final hasCategoryId =
                (item.metadata['category_id']?.toString() ??
                        item.metadata['categoryId']?.toString() ??
                        '')
                    .toLowerCase() ==
                normalized;
            return hasGenre || hasCategoryId;
          }).toList();
        } else {
          result = result.where((item) => matchingIds.contains(item.id)).toList();
        }
      }
    }

    if (selectedProvider.value.isNotEmpty) {
      final provMatches = result
          .where(
            (item) =>
                item.providerId == selectedProvider.value ||
                item.providerType.displayName == selectedProvider.value ||
                item.providerType.name == selectedProvider.value,
          )
          .toList();
      if (provMatches.isNotEmpty) {
        result = provMatches;
      }
    }

    if (selectedLanguage.value.isNotEmpty) {
      result = result
          .where((item) => item.language == selectedLanguage.value)
          .toList();
    }

    if (selectedCountry.value.isNotEmpty) {
      result = result
          .where((item) => item.country == selectedCountry.value)
          .toList();
    }

    if (selectedResolution.value.isNotEmpty) {
      result = result
          .where(
            (item) => item.metadata['resolution'] == selectedResolution.value,
          )
          .toList();
    }

    if (isFavMode) {
      final favIds = favorites.map((f) => f.id).toSet();
      result = result
          .where((item) => favIds.contains(item.id) || item.favorite)
          .toList();
    }

    if (showRecentlyAdded.value) {
      result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    }

    switch (selectedSort.value) {
      case 'alphabetical':
        result.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
        break;
      case 'recentlyAdded':
        result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        break;
      case 'provider':
        result.sort(
          (a, b) =>
              a.providerType.displayName.compareTo(b.providerType.displayName),
        );
        break;
      case 'country':
        result.sort((a, b) => (a.country ?? '').compareTo(b.country ?? ''));
        break;
    }

    if (!_sameChannelList(filteredChannels, result)) {
      filteredChannels.assignAll(result);
    }
  }

  int _openChannelGeneration = 0;

  void openChannel(MediaItem channel) {
    MediaItem resolvedChannel = channel;
    if (resolvedChannel.metadata.isEmpty) {
      final matched = _allChannels.firstWhereOrNull((c) => c.id == channel.id);
      if (matched != null && matched.metadata.isNotEmpty) {
        resolvedChannel = matched;
      }
    }
    if (Get.isRegistered<FreeLiveTvController>()) {
      Get.find<FreeLiveTvController>().stopInlinePlayer();
    }
    final currentGen = ++_openChannelGeneration;
    activePlayingChannel.value = resolvedChannel;
    featuredChannel.value = resolvedChannel;

    // Defer heavy player initialization and state setup to the next frame
    // to allow the UI to immediately paint the active (glowing) channel state
    Future.delayed(Duration.zero, () {
      if (currentGen != _openChannelGeneration) return;
      if (activePlayingChannel.value?.id != resolvedChannel.id) return;

      _initInlinePlayer();
      // Claim the wake lock for the lifetime of the inline player so the
      // device does not turn the screen off while a channel is being watched.
      if (Get.isRegistered<ScreenAwakeService>()) {
        Get.find<ScreenAwakeService>().setEnabled(true, owner: _wakeLockOwner);
      }

      // Record last played channel in history
      final historyRepo =
          historyRepository ??
          (Get.isRegistered<HistoryRepository>()
              ? Get.find<HistoryRepository>()
              : null);
      if (historyRepo != null) {
        historyRepo.add(resolvedChannel).then((_) => _loadRecentChannels());
      }

      final itemsToPass = filteredChannels.isNotEmpty
          ? filteredChannels.toList()
          : (channels.isNotEmpty ? channels.toList() : [resolvedChannel]);
      inlinePlayerController?.setChannelList(
        itemsToPass,
        currentId: resolvedChannel.id,
      );
    });
  }

  final RxBool isFullscreenMode = false.obs;
  DateTime lastFullscreenEntered = DateTime.fromMillisecondsSinceEpoch(0);

  /// Plays the next channel in the filtered/active channel list for TV remote zapping.
  void playNextChannel() {
    final list = filteredChannels.isNotEmpty ? filteredChannels : channels;
    if (list.isEmpty) return;
    final current = activePlayingChannel.value;
    if (current == null) {
      openChannel(list.first);
      return;
    }
    final currentIndex = list.indexWhere((c) => c.id == current.id);
    final nextIndex = currentIndex < 0 ? 0 : (currentIndex + 1) % list.length;
    openChannel(list[nextIndex]);
  }

  /// Plays the previous channel in the filtered/active channel list for TV remote zapping.
  void playPreviousChannel() {
    final list = filteredChannels.isNotEmpty ? filteredChannels : channels;
    if (list.isEmpty) return;
    final current = activePlayingChannel.value;
    if (current == null) {
      openChannel(list.last);
      return;
    }
    final currentIndex = list.indexWhere((c) => c.id == current.id);
    final prevIndex = currentIndex <= 0 ? list.length - 1 : currentIndex - 1;
    openChannel(list[prevIndex]);
  }

  void stopInlinePlayer() {
    _openChannelGeneration++;
    _lastHandledChannelId = null;
    activePlayingChannel.value = null;
    isFullscreenMode.value = false;
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    inlinePlayerController?.stop();
    if (Get.isRegistered<ScreenAwakeService>()) {
      Get.find<ScreenAwakeService>().setEnabled(
        false,
        owner: _wakeLockOwner,
      );
    }
  }

  void expandToFullscreen() {
    if (activePlayingChannel.value != null || featuredChannel.value != null) {
      if (activePlayingChannel.value == null && featuredChannel.value != null) {
        openChannel(featuredChannel.value!);
      }
      lastFullscreenEntered = DateTime.now();
      isFullscreenMode.value = true;
      hasBeenLandscapeInFullscreen = false;
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
  }

  void exitFullscreen() {
    isFullscreenMode.value = false;
    hasBeenLandscapeInFullscreen = false;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  void toggleFullscreen() {
    if (isFullscreenMode.value) {
      exitFullscreen();
    } else {
      expandToFullscreen();
    }
  }

  Future<void> toggleFavorite(MediaItem item) async {
    final isFav = favorites.any((f) => f.id == item.id) || item.favorite;
    final updatedItem = item.copyWith(favorite: !isFav);

    if (isFav) {
      favorites.removeWhere((f) => f.id == item.id);
      await favoriteRepository?.remove(item.id);
    } else {
      if (!favorites.any((f) => f.id == item.id)) {
        favorites.add(updatedItem);
      }
      await favoriteRepository?.add(updatedItem);
    }

    // Also update in _allChannels
    final allIdx = _allChannels.indexWhere((c) => c.id == item.id);
    if (allIdx != -1) {
      _allChannels[allIdx] = updatedItem;
    }

    // Update in channels and filteredChannels in-place without triggering full reload
    final channelIdx = channels.indexWhere((c) => c.id == item.id);
    if (channelIdx != -1) {
      channels[channelIdx] = updatedItem;
    }

    final filteredIdx = filteredChannels.indexWhere((c) => c.id == item.id);
    if (filteredIdx != -1) {
      filteredChannels[filteredIdx] = updatedItem;
    }

    if (featuredChannel.value?.id == item.id) {
      featuredChannel.value = updatedItem;
    }

    if (activePlayingChannel.value?.id == item.id) {
      activePlayingChannel.value = updatedItem;
    }

    if (showFavoritesOnly.value || selectedCategory.value == '★ Favorites') {
      _applyFilters();
    }
  }

  @override
  void refresh() {
    _loadLiveTVData();
  }
}
