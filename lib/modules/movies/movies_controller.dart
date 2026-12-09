import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../../core/media/enums/media_type.dart';
import '../../../core/media/media_engine.dart';
import '../../../core/media/media_library.dart';
import '../../../core/media/repositories/playback_repository.dart';
import '../../../core/routes/app_routes.dart';
import '../../../core/theme/app_icons.dart';
import '../../../data/models/curated_genre.dart';
import '../../../data/models/media_item.dart';
import '../../../data/models/movie_category.dart';
import '../../../data/models/playback_session_model.dart';
import '../../../data/repositories/catalog_repository.dart';
import '../../../data/repositories/favorite_repository.dart';
import '../../../data/repositories/provider_repository.dart';

import '../../../core/services/tmdb_catalog_service.dart';
import 'widgets/movie_category_sheet.dart';

class MoviesController extends GetxController {
  final MediaEngine mediaEngine;
  final MediaLibrary mediaLibrary;
  final CatalogRepository catalogRepository;
  final PlaybackRepository? playbackRepository;
  final FavoriteRepository? favoriteRepository;
  final TMDBCatalogService? tmdbCatalogService;

  MoviesController({
    required this.mediaEngine,
    required this.mediaLibrary,
    required this.catalogRepository,
    PlaybackRepository? playbackRepository,
    FavoriteRepository? favoriteRepository,
    TMDBCatalogService? tmdbCatalogService,
  }) : playbackRepository =
           playbackRepository ??
           (Get.isRegistered<PlaybackRepository>()
               ? Get.find<PlaybackRepository>()
               : null),
       favoriteRepository =
           favoriteRepository ??
           (Get.isRegistered<FavoriteRepository>()
               ? Get.find<FavoriteRepository>()
               : null),
       tmdbCatalogService =
           tmdbCatalogService ??
           (Get.isRegistered<TMDBCatalogService>()
               ? Get.find<TMDBCatalogService>()
               : null);

  final RxBool isLoading = true.obs;
  bool _isLoadingMovies = false;
  final RxBool isTmdbDiscovery = true.obs;
  final RxString selectedProvider = ''.obs;
  final RxList<MediaItem> movies = <MediaItem>[].obs;
  final List<MediaItem> _allMovies = <MediaItem>[];
  final List<MediaItem> _allCollections = <MediaItem>[];

  // Movie Categories
  final RxList<MovieCategory> movieCategories = <MovieCategory>[].obs;

  // Curated & Dynamic Sections
  final Rx<MediaItem?> heroMovie = Rx<MediaItem?>(null);
  final RxList<MediaItem> featuredMovies = <MediaItem>[].obs;
  final RxList<MediaItem> continueWatchingMovies = <MediaItem>[].obs;
  final RxList<MediaItem> trendingMovies = <MediaItem>[].obs;
  final RxList<MediaItem> newThisWeekMovies = <MediaItem>[].obs;
  final RxList<MediaItem> topRatedMovies = <MediaItem>[].obs;
  final RxList<MediaItem> mysteryThrillerMovies = <MediaItem>[].obs;
  final RxList<MediaItem> romanticComedyMovies = <MediaItem>[].obs;

  // Dynamic Genres: Map of genre display title -> list of movies
  final RxMap<String, List<MediaItem>> genreSections =
      <String, List<MediaItem>>{}.obs;
  final RxList<String> availableGenres = <String>[].obs;

  // Watch Progress maps
  final RxMap<String, double> progressMap = <String, double>{}.obs;
  final RxMap<String, PlaybackSessionModel> sessionsMap =
      <String, PlaybackSessionModel>{}.obs;
  final RxSet<String> completedIds = <String>{}.obs;

  Worker? _activeProviderWorker;
  StreamSubscription? _moviesSubscription;

  @override
  void onInit() {
    super.onInit();
    if (Get.isRegistered<ProviderRepository>()) {
      final providerRepo = Get.find<ProviderRepository>();
      selectedProvider.value = providerRepo.activeProviderId.value;
      _activeProviderWorker = ever(providerRepo.activeProviderId, (id) {
        if (selectedProvider.value != id) {
          selectedProvider.value = id;
          _applyProviderFilter();
        }
      });
    }
    _loadMovies();
    _moviesSubscription = mediaLibrary.moviesStream.listen((items) {
      if (items.isNotEmpty) {
        final sorted = items.toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        _allMovies
          ..clear()
          ..addAll(sorted);
        _applyProviderFilter();
      }
    });
  }

  @override
  void onClose() {
    _activeProviderWorker?.dispose();
    _activeProviderWorker = null;
    _moviesSubscription?.cancel();
    _moviesSubscription = null;
    super.onClose();
  }

  Future<void> reloadMovies() => _loadMovies();

  void setProvider(String providerId) {
    if (selectedProvider.value == providerId) return;
    selectedProvider.value = providerId;
    if (Get.isRegistered<ProviderRepository>()) {
      final providerRepo = Get.find<ProviderRepository>();
      if (providerRepo.activeProviderId.value != providerId) {
        providerRepo.setActiveProviderId(providerId);
      }
    }
    _applyProviderFilter();
  }

  Future<void> _loadMovies() async {
    if (_isLoadingMovies) return;
    _isLoadingMovies = true;
    // Cached-first render: keep the existing catalog visible while a refresh or
    // provider switch reloads data instead of blanking the screen.
    final hasCached = _allMovies.isNotEmpty;
    if (!hasCached) {
      isLoading.value = true;
    }
    try {
      // Kick off the watch-session read in parallel with the catalog fetches so
      // sections are not delayed serially after the catalog load completes.
      final sessionsFuture = _loadWatchSessions();
      var movieItems = await catalogRepository.getByType(MediaType.movie);
      if (movieItems.isEmpty) {
        movieItems = mediaLibrary.getMovies();
      }

      if (movieItems.isEmpty &&
          selectedProvider.value.isEmpty &&
          tmdbCatalogService != null) {
        isTmdbDiscovery.value = true;
        final tmdb = tmdbCatalogService!;
        final trending = await tmdb.getTrendingMovies();
        final topRated = await tmdb.getTopRatedMovies();
        final popular = await tmdb.getPopularMovies();

        if (trending.isNotEmpty || topRated.isNotEmpty) {
          final combined = <MediaItem>[...trending, ...topRated, ...popular];
          final seen = <String>{};
          final unique = combined.where((m) => seen.add(m.id)).toList();

          movies.assignAll(unique);
          featuredMovies.assignAll(trending.take(6).toList());
          heroMovie.value = trending.firstOrNull;
          trendingMovies.assignAll(trending);
          topRatedMovies.assignAll(topRated);
          newThisWeekMovies.assignAll(popular);

          // Build genres & categories
          final genreNames = tmdb.movieGenres.values.toList();
          if (genreNames.isNotEmpty) {
            availableGenres.assignAll(genreNames);
            final tmdbCats = <MovieCategory>[
              MovieCategory(
                id: 'all',
                name: 'All Movies',
                count: unique.length,
                icon: AppIcons.movies,
              ),
            ];
            for (final g in genreNames) {
              final count = unique
                  .where(
                    (m) => m.genres.any(
                      (mg) => mg.toLowerCase().trim() == g.toLowerCase().trim(),
                    ),
                  )
                  .length;
              tmdbCats.add(
                MovieCategory(
                  id: 'tmdb-genre-$g',
                  name: g,
                  count: count,
                  icon: MovieCategory.defaultIconForName(g),
                ),
              );
            }
            movieCategories.assignAll(tmdbCats);
          }

          await sessionsFuture;
          _computeContinueWatchingFromSessions();
          isLoading.value = false;
          return;
        }
      }

      isTmdbDiscovery.value = false;
      final rawCollections = await catalogRepository.getByType(
        MediaType.collection,
      );
      _allCollections
        ..clear()
        ..addAll(rawCollections);

      movieItems.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      _allMovies
        ..clear()
        ..addAll(movieItems);

      await sessionsFuture;
      _applyProviderFilter();
    } catch (e) {
      // Non-critical logging
    } finally {
      _isLoadingMovies = false;
      isLoading.value = false;
    }
  }

  void _computeContinueWatchingFromSessions() {
    final continueList = <MediaItem>[];
    for (final m in movies) {
      final p = progressMap[m.id];
      if (p != null && p > 0.0 && p < 0.90) {
        continueList.add(m);
      }
    }
    continueWatchingMovies.assignAll(continueList);
  }

  Future<void> _loadWatchSessions() async {
    final repo = playbackRepository;
    if (repo == null) return;
    try {
      final sessions = await repo.getAllWatchSessions();
      final pMap = <String, double>{};
      final sMap = <String, PlaybackSessionModel>{};
      final done = <String>{};

      for (final s in sessions) {
        pMap[s.itemId] = s.completionPercentage;
        sMap[s.itemId] = s;
        if (s.completionPercentage >= 0.90) {
          done.add(s.itemId);
        }
      }

      progressMap.assignAll(pMap);
      sessionsMap.assignAll(sMap);
      completedIds.assignAll(done);
    } catch (_) {
      // Non-critical
    }
  }

  void _applyProviderFilter() {
    if (selectedProvider.value.isEmpty &&
        tmdbCatalogService != null &&
        _allMovies.isEmpty) {
      _loadMovies();
      return;
    }
    isTmdbDiscovery.value = false;
    List<MediaItem> filtered;
    if (selectedProvider.value.isEmpty) {
      filtered = List.of(_allMovies);
    } else {
      filtered = _allMovies.where((item) {
        return item.providerId == selectedProvider.value ||
            item.providerType.displayName == selectedProvider.value;
      }).toList();
    }
    movies.assignAll(filtered);
    _computeSections(filtered);
    _computeCategories(filtered);
    _computeGenres(filtered);
  }

  void _computeSections(List<MediaItem> allMovies) {
    final now = DateTime.now();
    final weekAgo = now.subtract(const Duration(days: 7));
    final candidateSample = allMovies.length > 500
        ? allMovies.take(500).toList()
        : allMovies;

    // 1. Featured Movies (Top rated or trending)
    final featured = _takePreferred(
      preferred: candidateSample.where((item) => item.rating != null).toList()
        ..sort((a, b) {
          final ratingCompare = b.rating!.compareTo(a.rating!);
          if (ratingCompare != 0) return ratingCompare;
          return b.updatedAt.compareTo(a.updatedAt);
        }),
      fallback: candidateSample,
      limit: 5,
    );
    featuredMovies.assignAll(featured);
    heroMovie.value = featured.isNotEmpty ? featured.first : null;

    // 2. Continue Watching (In-progress items with 0% < progress < 90%)
    final continueList = <MediaItem>[];
    for (final movie in allMovies) {
      final session = sessionsMap[movie.id];
      if (session != null &&
          session.completionPercentage > 0.01 &&
          session.completionPercentage < 0.90) {
        continueList.add(movie);
      }
    }
    continueList.sort((a, b) {
      final sA = sessionsMap[a.id]?.updatedAt ?? a.updatedAt;
      final sB = sessionsMap[b.id]?.updatedAt ?? b.updatedAt;
      return sB.compareTo(sA);
    });
    continueWatchingMovies.assignAll(continueList);

    // 3. Trending
    trendingMovies.assignAll(
      _takePreferred(
        preferred: candidateSample,
        fallback: allMovies,
        limit: 15,
      ),
    );

    // 4. New This Week
    newThisWeekMovies.assignAll(
      _takePreferred(
        preferred:
            candidateSample
                .where((item) => item.createdAt.isAfter(weekAgo))
                .toList()
              ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
        fallback: candidateSample,
        limit: 15,
      ),
    );

    // 5. Mystery & Thriller
    mysteryThrillerMovies.assignAll(
      _takePreferred(
        preferred: candidateSample.where(_isMysteryOrThriller).toList(),
        fallback: candidateSample,
        limit: 15,
      ),
    );

    // 6. Romantic Comedy
    romanticComedyMovies.assignAll(
      _takePreferred(
        preferred: _sortRomanticComedyMatches(candidateSample),
        fallback: candidateSample,
        limit: 15,
      ),
    );

    // 7. Top Rated
    topRatedMovies.assignAll(
      _takePreferred(
        preferred: candidateSample.where((item) => item.rating != null).toList()
          ..sort((a, b) => b.rating!.compareTo(a.rating!)),
        fallback: candidateSample,
        limit: 15,
      ),
    );

    // 8. Dynamic Genres Extraction & Grouping
    _buildDynamicGenres(candidateSample);
  }

  void _buildDynamicGenres(List<MediaItem> allMovies) {
    final sample = allMovies.take(500);
    final Map<String, List<MediaItem>> genreMap = {};

    for (final movie in sample) {
      final candidateGenres = <String>{};

      // Add direct genres
      for (final g in movie.genres) {
        final normalized = g.trim();
        if (normalized.isNotEmpty) {
          final curated = CuratedGenre.findByQuery(normalized);
          candidateGenres.add(curated?.title ?? normalized);
        }
      }

      // Add category name if present
      final cat = movie.metadata['category_name']?.toString().trim();
      if (cat != null && cat.isNotEmpty) {
        final curated = CuratedGenre.findByQuery(cat);
        candidateGenres.add(curated?.title ?? cat);
      }

      for (final g in candidateGenres) {
        genreMap.putIfAbsent(g, () => []).add(movie);
      }
    }

    // Sort genres by number of movies descending, taking meaningful genres (min 2 movies)
    final sortedGenres = genreMap.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));

    final Map<String, List<MediaItem>> finalGenres = {};
    for (final entry in sortedGenres) {
      if (entry.value.length >= 2 && finalGenres.length < 10) {
        finalGenres[entry.key] = entry.value.take(15).toList();
      }
    }

    genreSections.assignAll(finalGenres);
  }

  List<MediaItem> _takePreferred({
    required List<MediaItem> preferred,
    required List<MediaItem> fallback,
    required int limit,
  }) {
    final result = <MediaItem>[];
    final seen = <String>{};

    void addItems(Iterable<MediaItem> items) {
      for (final item in items) {
        if (result.length >= limit) return;
        if (seen.add(item.id)) {
          result.add(item);
        }
      }
    }

    addItems(preferred);
    addItems(fallback);
    return result.take(limit).toList();
  }

  bool _isMysteryOrThriller(MediaItem item) {
    final genres = item.genres.map((genre) => genre.toLowerCase()).toList();
    return genres.any((genre) => genre.contains('mystery')) ||
        genres.any((genre) => genre.contains('thriller'));
  }

  List<MediaItem> _sortRomanticComedyMatches(List<MediaItem> items) {
    final both = <MediaItem>[];
    final partial = <MediaItem>[];

    for (final item in items) {
      final genres = item.genres.map((genre) => genre.toLowerCase()).toList();
      final hasRomance = genres.any((genre) => genre.contains('romance'));
      final hasComedy = genres.any((genre) => genre.contains('comedy'));
      if (hasRomance && hasComedy) {
        both.add(item);
      } else if (hasRomance || hasComedy) {
        partial.add(item);
      }
    }

    return [...both, ...partial];
  }

  bool canOpenMovie(MediaItem item) {
    final streamUrl = item.metadata['streamUrl']?.toString();
    final directSource = item.metadata['directSource']?.toString();
    final streamId = item.metadata['streamId']?.toString();
    return (streamUrl != null && streamUrl.isNotEmpty) ||
        (directSource != null && directSource.isNotEmpty) ||
        (streamId != null && streamId.isNotEmpty);
  }

  static final RegExp _kLiveTvMarkerPattern = RegExp(
    r'(\b(live|itv|channel|fhd|hevc|uhd|4k|sd|h265|radio|epg|stream|24/7|sports\s*\d)\b|^uk\s*:|^us\s*:|^ca\s*:|^all\s+channels$)',
    caseSensitive: false,
  );
  static final RegExp _kDigitsOnly = RegExp(r'^\d+$');
  static final RegExp _kGenreSplitter = RegExp(r'[,/|]');

  void _computeCategories(List<MediaItem> currentMovies) {
    final List<MovieCategory> results = [];
    results.add(
      MovieCategory(
        id: 'all',
        name: 'All Movies',
        count: currentMovies.length,
        icon: AppIcons.movies,
      ),
    );

    // 1. Build counts per category ID, category name, and genre across currentMovies
    final Map<String, int> countByCatId = {};
    final Map<String, int> countByCatName = {};

    final candidateSample = currentMovies.length > 500
        ? currentMovies.take(500)
        : currentMovies;
    for (final m in candidateSample) {
      final catId =
          (m.metadata['categoryId'] ??
                  m.metadata['category_id'] ??
                  m.metadata['genreId'])
              ?.toString()
              .trim();
      if (catId != null && catId.isNotEmpty) {
        countByCatId[catId] = (countByCatId[catId] ?? 0) + 1;
      }

      final catName =
          (m.metadata['category_name'] ??
                  m.metadata['categoryName'] ??
                  m.metadata['genre'] ??
                  m.metadata['group'])
              ?.toString()
              .trim();
      if (catName != null && catName.isNotEmpty) {
        for (final part in catName.split(_kGenreSplitter)) {
          final trimmed = part.trim();
          if (trimmed.isNotEmpty &&
              !_kDigitsOnly.hasMatch(trimmed) &&
              !_kLiveTvMarkerPattern.hasMatch(trimmed)) {
            countByCatName[trimmed] = (countByCatName[trimmed] ?? 0) + 1;
          }
        }
      }

      for (final g in m.genres) {
        final clean = g.trim();
        if (clean.isNotEmpty) {
          for (final part in clean.split(_kGenreSplitter)) {
            final trimmed = part.trim();
            if (trimmed.isNotEmpty &&
                !_kDigitsOnly.hasMatch(trimmed) &&
                !_kLiveTvMarkerPattern.hasMatch(trimmed)) {
              countByCatName[trimmed] = (countByCatName[trimmed] ?? 0) + 1;
            }
          }
        }
      }
    }

    final Set<String> seenCategoryNames = {'all movies'};

    // 2. Add from provider VOD collections
    for (final col in _allCollections) {
      final matchesProvider =
          selectedProvider.value.isEmpty ||
          col.providerId == selectedProvider.value ||
          col.providerType.displayName == selectedProvider.value ||
          col.providerType.name == selectedProvider.value;
      if (!matchesProvider) continue;

      final isVod =
          col.id.contains('xtream-vod-cat-') ||
          col.id.contains('-cat-vod-') ||
          col.metadata['type'] == 'vod' ||
          col.metadata['type'] == 'movie';

      final title = col.title.trim();
      if (title.isEmpty ||
          _kDigitsOnly.hasMatch(title) ||
          _kLiveTvMarkerPattern.hasMatch(title)) {
        continue;
      }

      final normalizedTitle = title.toLowerCase();
      if (seenCategoryNames.contains(normalizedTitle)) continue;

      final rawCatId =
          col.metadata['categoryId']?.toString() ??
          col.metadata['genreId']?.toString();
      final count =
          (rawCatId != null ? countByCatId[rawCatId] : null) ??
          countByCatName[title] ??
          0;

      if (isVod || count > 0) {
        seenCategoryNames.add(normalizedTitle);
        results.add(
          MovieCategory(
            id: col.id,
            name: title,
            count: count,
            icon: MovieCategory.defaultIconForName(title),
          ),
        );
      }
    }

    // 3. Add any distinct categories discovered directly from currentMovies
    for (final entry in countByCatName.entries) {
      final name = entry.key.trim();
      final normalized = name.toLowerCase();
      if (seenCategoryNames.contains(normalized)) continue;
      if (_kDigitsOnly.hasMatch(name) || _kLiveTvMarkerPattern.hasMatch(name)) {
        continue;
      }

      seenCategoryNames.add(normalized);
      results.add(
        MovieCategory(
          id: 'cat-${entry.key}',
          name: name,
          count: entry.value,
          icon: MovieCategory.defaultIconForName(name),
        ),
      );
    }

    // Sort categories (keeping 'All Movies' at index 0)
    final allCategory = results.first;
    final otherCategories = results.sublist(1)
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    movieCategories.assignAll([allCategory, ...otherCategories]);

    // Keep availableGenres synced
    final genreList = otherCategories.map((c) => c.name).toList();
    availableGenres.assignAll(genreList);
  }

  void _computeGenres(List<MediaItem> allMovies) {
    if (availableGenres.isNotEmpty) return;
    final genreSet = <String>{};
    final sample = allMovies.take(500);
    for (final m in sample) {
      for (final g in m.genres) {
        final clean = g.trim();
        if (clean.isEmpty) continue;
        if (_kDigitsOnly.hasMatch(clean)) continue;

        for (final part in clean.split(_kGenreSplitter)) {
          final trimmed = part.trim();
          if (trimmed.isNotEmpty &&
              !_kDigitsOnly.hasMatch(trimmed) &&
              !_kLiveTvMarkerPattern.hasMatch(trimmed)) {
            genreSet.add(trimmed);
          }
        }
      }

      final cat =
          m.metadata['category_name']?.toString().trim() ??
          m.metadata['categoryName']?.toString().trim() ??
          m.metadata['genre']?.toString().trim();
      if (cat != null && cat.isNotEmpty) {
        for (final part in cat.split(_kGenreSplitter)) {
          final trimmed = part.trim();
          if (trimmed.isNotEmpty &&
              !_kDigitsOnly.hasMatch(trimmed) &&
              !_kLiveTvMarkerPattern.hasMatch(trimmed)) {
            genreSet.add(trimmed);
          }
        }
      }
    }
    final sorted = genreSet.toList()..sort();
    availableGenres.assignAll(sorted);
  }

  void openMovie(MediaItem item) {
    Get.toNamed(AppRoutes.movieDetails, arguments: item);
  }

  void openGenre(String genreTitle, List<MediaItem> items) {
    Get.toNamed(
      AppRoutes.movieGenre,
      arguments: {'title': genreTitle, 'items': items},
    );
  }

  void openCategory(MovieCategory category) {
    if (category.id == 'all') {
      openGenre('All Movies', movies);
      return;
    }

    final targetName = category.name.toLowerCase().trim();
    final targetId = category.id.toLowerCase().trim();

    String? strippedId;
    if (category.id.contains('xtream-vod-cat-')) {
      strippedId = category.id
          .replaceFirst('xtream-vod-cat-', '')
          .toLowerCase()
          .trim();
    } else if (category.id.contains('-cat-vod-')) {
      final parts = category.id.split('-cat-vod-');
      if (parts.length > 1) strippedId = parts.last.toLowerCase().trim();
    }

    final matching = movies.where((m) {
      final mCatId =
          (m.metadata['categoryId'] ??
                  m.metadata['category_id'] ??
                  m.metadata['genreId'])
              ?.toString()
              .toLowerCase()
              .trim();
      if (mCatId != null && mCatId.isNotEmpty) {
        if (mCatId == targetId ||
            (strippedId != null && mCatId == strippedId)) {
          return true;
        }
      }

      final mCatName =
          (m.metadata['category_name'] ??
                  m.metadata['categoryName'] ??
                  m.metadata['genre'] ??
                  m.metadata['group'])
              ?.toString()
              .toLowerCase()
              .trim();
      if (mCatName != null && mCatName.isNotEmpty) {
        if (mCatName == targetName ||
            mCatName.contains(targetName) ||
            targetName.contains(mCatName)) {
          return true;
        }
      }

      for (final g in m.genres) {
        final gl = g.toLowerCase().trim();
        if (gl == targetName ||
            gl.contains(targetName) ||
            targetName.contains(gl)) {
          return true;
        }
      }

      return false;
    }).toList();

    openGenre(category.name, matching.isNotEmpty ? matching : movies);
  }

  void showCategoriesSheet(BuildContext context) {
    MovieCategorySheet.show(
      context,
      categories: movieCategories,
      onSelectCategory: openCategory,
    );
  }

  void openGenreByName(String genreName) {
    final cat = movieCategories.firstWhereOrNull(
      (c) => c.name.toLowerCase().trim() == genreName.toLowerCase().trim(),
    );
    if (cat != null) {
      openCategory(cat);
      return;
    }

    final target = genreName.toLowerCase().trim();
    final matching = movies.where((m) {
      final inGenres = m.genres.any((g) => g.toLowerCase().contains(target));
      final inCat =
          (m.metadata['category_name']?.toString() ??
                  m.metadata['categoryName']?.toString() ??
                  m.metadata['genre']?.toString() ??
                  m.metadata['group']?.toString() ??
                  '')
              .toLowerCase()
              .contains(target);
      return inGenres || inCat;
    }).toList();

    openGenre(genreName, matching.isNotEmpty ? matching : movies);
  }

  void playMovieDirectly(MediaItem item, {Duration? resumePosition}) {
    Get.toNamed(
      AppRoutes.fullscreenPlayer,
      arguments: {
        'items': [item],
        'currentId': item.id,
        'resumePosition': resumePosition,
      },
    );
  }

  void resumeMovie(MediaItem item) {
    openMovie(item);
  }

  Future<void> toggleFavorite(MediaItem item) async {
    final repo = favoriteRepository;
    if (repo == null) return;
    final isFav = await repo.isFavorite(item.id);
    if (isFav) {
      await repo.remove(item.id);
    } else {
      await repo.add(item.copyWith(favorite: true));
    }
    // Update local list
    final idx = _allMovies.indexWhere((m) => m.id == item.id);
    if (idx >= 0) {
      _allMovies[idx] = _allMovies[idx].copyWith(favorite: !isFav);
      _applyProviderFilter();
    }
  }

  @override
  Future<void> refresh() async {
    await _loadMovies();
  }
}
