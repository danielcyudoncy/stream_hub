import 'package:get/get.dart';
import '../../../core/logging/logging_service.dart';
import '../../../core/media/media_engine.dart';
import '../../../core/media/media_library.dart';
import '../../../core/media/enums/media_source_type.dart';
import '../../../core/media/enums/media_type.dart';
import '../../../core/media/repositories/playback_repository.dart';
import '../../../core/repositories/download_repository.dart';
import '../../../data/models/download_item.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/catalog_repository.dart';
import '../../../data/repositories/history_repository.dart';
import '../../../data/repositories/favorite_repository.dart';

class LibraryController extends GetxController {
  final MediaEngine mediaEngine;
  final MediaLibrary mediaLibrary;
  final CatalogRepository catalogRepository;
  final HistoryRepository historyRepository;
  final FavoriteRepository favoriteRepository;
  final PlaybackRepository? playbackRepository;
  final DownloadRepository? downloadRepository;
  final LoggingService? _logger;

  LibraryController({
    required this.mediaEngine,
    required this.mediaLibrary,
    required this.catalogRepository,
    required this.historyRepository,
    required this.favoriteRepository,
    PlaybackRepository? playbackRepository,
    DownloadRepository? downloadRepository,
    LoggingService? logger,
  }) : playbackRepository =
           playbackRepository ??
           (Get.isRegistered<PlaybackRepository>()
               ? Get.find<PlaybackRepository>()
               : null),
       downloadRepository =
           downloadRepository ??
           (Get.isRegistered<DownloadRepository>()
               ? Get.find<DownloadRepository>()
               : null),
       _logger =
           logger ??
           (Get.isRegistered<LoggingService>()
               ? Get.find<LoggingService>()
               : null);

  final RxBool isLoading = true.obs;
  final RxInt movieCount = 0.obs;
  final RxInt seriesCount = 0.obs;
  final RxInt favoriteCount = 0.obs;
  final RxInt downloadCount = 0.obs;

  final RxList<MediaItem> movies = <MediaItem>[].obs;
  final RxList<MediaItem> series = <MediaItem>[].obs;
  final RxList<MediaItem> favorites = <MediaItem>[].obs;
  final RxList<MediaItem> continueWatching = <MediaItem>[].obs;
  final RxList<MediaItem> downloads = <MediaItem>[].obs;
  final RxList<MediaItem> history = <MediaItem>[].obs;

  @override
  void onInit() {
    super.onInit();
    _loadLibraryData();
  }

  Future<void> _loadLibraryData() async {
    isLoading.value = true;
    try {
      final allItems = await catalogRepository.getAllItems();
      final byId = {for (final item in allItems) item.id: item};

      final movieItems = allItems
          .where((item) => item.mediaType == MediaType.movie)
          .toList();
      final seriesItems = allItems
          .where((item) => item.mediaType == MediaType.series)
          .toList();

      movies.assignAll(
        movieItems.toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)),
      );
      series.assignAll(
        seriesItems.toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)),
      );

      final favItems = await favoriteRepository.getAll();
      favorites.assignAll(
        favItems.isNotEmpty
            ? favItems
            : allItems.where((item) => item.favorite).toList(),
      );

      final cwItems = <MediaItem>[];
      final sessions = await playbackRepository?.getAllWatchSessions() ?? const [];
      for (final session in sessions) {
        if (session.resumePosition > Duration.zero &&
            session.completionPercentage < 0.95) {
          final match = byId[session.itemId];
          if (match != null) {
            cwItems.add(match);
          }
        }
      }
      continueWatching.assignAll(cwItems);

      final dlRecords = await downloadRepository?.getAllDownloads() ?? const [];
      final completedDownloads = dlRecords
          .where((d) => d.status == DownloadStatus.completed)
          .map((d) {
            final existing = byId[d.mediaItemId];
            if (existing != null) return existing;
            return MediaItem(
              id: d.mediaItemId,
              providerId: d.metadata['providerId']?.toString() ?? 'local_storage',
              providerType: MediaSourceType.localPlaylist,
              mediaType: d.mediaType == 'series'
                  ? MediaType.series
                  : MediaType.movie,
              title: d.title,
              poster: d.posterUrl,
              createdAt: d.createdAt,
              updatedAt: d.completedAt ?? d.createdAt,
              metadata: {'localFilePath': d.localFilePath, 'isOffline': true},
            );
          })
          .toList();
      downloads.assignAll(completedDownloads);
      downloadCount.value = downloads.length;

      movieCount.value = movies.length;
      seriesCount.value = series.length;
      favoriteCount.value = favorites.length;

      final historyItems = await historyRepository.getRecent(limit: 20);
      history.assignAll(historyItems);
    } catch (e, st) {
      _logger?.error(
        'Failed to load library data',
        tag: 'LibraryController',
        error: e,
        stackTrace: st,
      );
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> toggleFavorite(MediaItem item) async {
    final isFav = favorites.any((f) => f.id == item.id) || item.favorite;
    final updatedItem = item.copyWith(favorite: !isFav);

    if (isFav) {
      favorites.removeWhere((f) => f.id == item.id);
      await favoriteRepository.remove(item.id);
    } else {
      favorites.add(updatedItem);
      await favoriteRepository.add(updatedItem);
    }
    favoriteCount.value = favorites.length;
  }

  @override
  Future<void> refresh() async {
    await _loadLibraryData();
  }
}