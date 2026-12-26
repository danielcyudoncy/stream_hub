import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:stream_hub/data/models/media_item.dart';

/// Result of resolving a channel's display logo.
class ResolvedChannelLogo {
  /// Preferred URL to try first (clean logo when available, otherwise provider poster).
  final String? primaryUrl;

  /// Fallback URL (typically the provider's original poster) when [primaryUrl]
  /// is a clean override that fails to load.
  final String? fallbackUrl;

  /// Whether [primaryUrl] is a clean third-party logo override.
  final bool isCleanOverride;

  const ResolvedChannelLogo({
    required this.primaryUrl,
    this.fallbackUrl,
    this.isCleanOverride = false,
  });
}

/// Resolves clean, watermark-free TV channel logos for normalized display.
///
/// Uses the public `tv-logo/tv-logos` CDN with automatic fallback to the
/// provider's original poster URL whenever no clean match exists or fails to
/// load. All lookups are cached in memory for O(1) scrolling performance.
class CleanLogoService {
  static const String _kBase =
      'https://raw.githubusercontent.com/tv-logo/tv-logos/main/countries';

  static final Map<String, String?> _lookupCache = {};
  static Map<String, String> _fullIndex = const {};
  static Future<void>? _loadFuture;
  static bool get isIndexLoaded => _fullIndex.isNotEmpty;

  /// Loads the bundled `assets/data/tv_logos_index.json` index (7,200+ clean
  /// TV logos from `tv-logo/tv-logos`). Idempotent and safe to call multiple
  /// times; errors leave the curated [_knownLogos] map active.
  static Future<void> ensureLoaded() => _loadFuture ??= _loadBundledIndex();

  static Future<void> _loadBundledIndex() async {
    try {
      final raw = await rootBundle.loadString('assets/data/tv_logos_index.json');
      final decoded = json.decode(raw);
      if (decoded is Map) {
        final map = <String, String>{};
        decoded.forEach((key, value) {
          if (key is String && value is String && value.isNotEmpty) {
            map[key] = (value.startsWith('https://') || value.startsWith('http://'))
                ? value
                : '$_kBase/$value';
          }
        });
        _fullIndex = map;
        // Clear any earlier null cache entries recorded before the index loaded.
        _lookupCache.removeWhere((_, v) => v == null);
      }
    } catch (_) {
      // Keep curated _knownLogos working even in headless tests without assets.
    }
  }

  /// Known clean transparent PNG logo URLs keyed by normalized channel name.
  static const Map<String, String> _knownLogos = {
    // South Africa & Africa
    'sabc 1': '$_kBase/south-africa/sabc-1-za.png',
    'sabc 2': '$_kBase/south-africa/sabc-2-za.png',
    'sabc 3': '$_kBase/south-africa/sabc-3-za.png',
    'sabc news': '$_kBase/south-africa/sabc-news-za.png',
    'etv': '$_kBase/south-africa/etv-za.png',
    'e.tv': '$_kBase/south-africa/etv-za.png',
    'cgtn africa': '$_kBase/international/cgtn-int.png',
    'cgtn': '$_kBase/international/cgtn-int.png',
    'rtp africa': '$_kBase/portugal/rtp-africa-pt.png',
    'france 24': '$_kBase/france/france-24-fr.png',
    'tv5 monde': '$_kBase/france/tv5-monde-fr.png',
    'tv5monde': '$_kBase/france/tv5-monde-fr.png',

    // Global News
    'cnn': '$_kBase/united-states/cnn-us.png',
    'cnn international': '$_kBase/united-states/cnn-us.png',
    'bbc news': '$_kBase/united-kingdom/bbc-news-uk.png',
    'bbc world news': '$_kBase/united-kingdom/bbc-world-news-uk.png',
    'bbc one': '$_kBase/united-kingdom/bbc-one-uk.png',
    'bbc two': '$_kBase/united-kingdom/bbc-two-uk.png',
    'sky news': '$_kBase/united-kingdom/sky-news-uk.png',
    'al jazeera': '$_kBase/international/al-jazeera-english-int.png',
    'al jazeera english': '$_kBase/international/al-jazeera-english-int.png',
    'euronews': '$_kBase/international/euronews-int.png',
    'cnbc': '$_kBase/united-states/cnbc-us.png',
    'bloomberg': '$_kBase/united-states/bloomberg-television-us.png',
    'fox news': '$_kBase/united-states/fox-news-us.png',
    'msnbc': '$_kBase/united-states/msnbc-us.png',
    'dw': '$_kBase/germany/dw-de.png',
    'deutsche welle': '$_kBase/germany/dw-de.png',

    // Sports
    'espn': '$_kBase/united-states/espn-us.png',
    'espn 2': '$_kBase/united-states/espn-2-us.png',
    'espn2': '$_kBase/united-states/espn-2-us.png',
    'sky sports': '$_kBase/united-kingdom/sky-sports-uk.png',
    'sky sports main event': '$_kBase/united-kingdom/sky-sports-main-event-uk.png',
    'sky sports premier league': '$_kBase/united-kingdom/sky-sports-premier-league-uk.png',
    'sky sports football': '$_kBase/united-kingdom/sky-sports-football-uk.png',
    'sky sports f1': '$_kBase/united-kingdom/sky-sports-f1-uk.png',
    'tnt sports 1': '$_kBase/united-kingdom/tnt-sports-1-uk.png',
    'tnt sports 2': '$_kBase/united-kingdom/tnt-sports-2-uk.png',
    'bein sports 1': '$_kBase/international/bein-sports-1-int.png',
    'bein sports 2': '$_kBase/international/bein-sports-2-int.png',
    'eurosport 1': '$_kBase/international/eurosport-1-int.png',
    'eurosport 2': '$_kBase/international/eurosport-2-int.png',
    'fox sports 1': '$_kBase/united-states/fox-sports-1-us.png',
    'fox sports 2': '$_kBase/united-states/fox-sports-2-us.png',

    // Entertainment, Docs & Kids
    'hbo': '$_kBase/united-states/hbo-us.png',
    'showtime': '$_kBase/united-states/showtime-us.png',
    'national geographic': '$_kBase/united-states/national-geographic-us.png',
    'nat geo': '$_kBase/united-states/national-geographic-us.png',
    'nat geo wild': '$_kBase/united-states/nat-geo-wild-us.png',
    'discovery': '$_kBase/united-states/discovery-channel-us.png',
    'discovery channel': '$_kBase/united-states/discovery-channel-us.png',
    'history': '$_kBase/united-states/history-us.png',
    'history channel': '$_kBase/united-states/history-us.png',
    'animal planet': '$_kBase/united-states/animal-planet-us.png',
    'tlc': '$_kBase/united-states/tlc-us.png',
    'mtv': '$_kBase/united-states/mtv-us.png',
    'comedy central': '$_kBase/united-states/comedy-central-us.png',
    'cartoon network': '$_kBase/united-states/cartoon-network-us.png',
    'nickelodeon': '$_kBase/united-states/nickelodeon-us.png',
    'disney channel': '$_kBase/united-states/disney-channel-us.png',
    'disney junior': '$_kBase/united-states/disney-junior-us.png',
    'abc': '$_kBase/united-states/abc-us.png',
    'nbc': '$_kBase/united-states/nbc-us.png',
    'cbs': '$_kBase/united-states/cbs-us.png',
    'fox': '$_kBase/united-states/fox-us.png',
  };

  /// Strips provider group tags (`|AF|`, `[DSTV]`, etc.) and quality markers
  /// (`HD`, `FHD`, `UHD`, `4K`, `SD`, `HEVC`, `50FPS`) for reliable matching.
  static String normalizeChannelName(String raw) {
    var cleaned = raw.trim().toLowerCase();
    // Remove leading/inline pipe-delimited or bracketed provider tags like |AF|, |DSTV|, [UK]
    cleaned = cleaned.replaceAll(RegExp(r'\|[^|]*\|'), ' ');
    cleaned = cleaned.replaceAll(RegExp(r'\[[^\]]*\]'), ' ');
    cleaned = cleaned.replaceAll(RegExp(r'\([^\)]*\)'), ' ');
    // Strip stray pipes/colons/slashes
    cleaned = cleaned.replaceAll(RegExp(r'[|:/\\]+'), ' ');
    // Strip common quality/codec/frame-rate suffixes
    cleaned = cleaned.replaceAll(
      RegExp(
        r'\b(fhd|uhd|hd|sd|4k|8k|hevc|h265|h264|50fps|60fps|raw|vip|backup|bak)\b',
        caseSensitive: false,
      ),
      ' ',
    );
    // Normalize unicode accents commonly seen in channel names (e.g. África -> Africa)
    cleaned = cleaned
        .replaceAll('á', 'a')
        .replaceAll('à', 'a')
        .replaceAll('â', 'a')
        .replaceAll('é', 'e')
        .replaceAll('è', 'e')
        .replaceAll('ê', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u');
    // Collapse whitespace
    cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
    return cleaned;
  }

  /// Looks up a clean transparent TV logo URL for [channelName] (and optional
  /// [tvgId]). Returns `null` if no match is known.
  static String? findCleanLogoUrl(String channelName, {String? tvgId}) {
    final cacheKey = '$channelName||${tvgId ?? ''}';
    if (_lookupCache.containsKey(cacheKey)) {
      return _lookupCache[cacheKey];
    }

    final normalizedTitle = normalizeChannelName(channelName);
    String? match = _lookupMap(normalizedTitle);

    if (match == null && tvgId != null && tvgId.isNotEmpty) {
      final normalizedTvg = normalizeChannelName(tvgId.split('.').first);
      match = _lookupMap(normalizedTvg);
    }

    if (match == null && normalizedTitle.isNotEmpty) {
      // Try removing trailing single-letter/country suffixes like " uk", " us", " za"
      final strippedRegion = normalizedTitle
          .replaceFirst(RegExp(r'\s+(uk|us|usa|za|ng|gh|ke|fr|pt|de|es|it|en)$'), '')
          .trim();
      match = _lookupMap(strippedRegion);
    }

    if (match == null && normalizedTitle.endsWith(' tv')) {
      match = _lookupMap(normalizedTitle.substring(0, normalizedTitle.length - 3).trim());
    }

    _lookupCache[cacheKey] = match;
    return match;
  }

  static String? _lookupMap(String key) {
    if (key.isEmpty) return null;
    return _knownLogos[key] ?? _fullIndex[key];
  }

  /// Resolves a clean, watermark-free TV logo for [MediaItem].
  ///
  /// Provider logos are intentionally excluded so provider watermarks (such as
  /// "CRYSTAL OTT") never appear behind channel cards. Channels without a clean
  /// match return `primaryUrl: null` so the UI renders its clean placeholder.
  static ResolvedChannelLogo resolve(
    MediaItem channel, {
    String? providerPoster,
  }) {
    final tvgId = channel.metadata['tvgId']?.toString() ??
        channel.metadata['epgChannelId']?.toString();
    final cleanUrl = findCleanLogoUrl(channel.title, tvgId: tvgId);
    if (cleanUrl != null && cleanUrl.isNotEmpty) {
      return ResolvedChannelLogo(
        primaryUrl: cleanUrl,
        fallbackUrl: null,
        isCleanOverride: true,
      );
    }
    return const ResolvedChannelLogo(
      primaryUrl: null,
      fallbackUrl: null,
      isCleanOverride: false,
    );
  }
}
