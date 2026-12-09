import 'package:stream_hub/core/logging/logging_service.dart';
import 'package:stream_hub/core/media/enums/media_type.dart';
import 'package:stream_hub/core/streaming/models/provider_session.dart';
import 'package:stream_hub/core/streaming/series/next_episode_resolver.dart';
import 'package:stream_hub/data/models/media_item.dart';
import 'package:stream_hub/data/providers/stalker/stalker_portal_client.dart';

/// Fetches and normalizes series season and episode metadata from a Stalker Portal.
class StalkerSeriesInfoService {
  final LoggingService _logger;

  StalkerSeriesInfoService({LoggingService? logger})
      : _logger = logger ?? LoggingService();

  /// Loads sorted [SeasonGroup]s for [series] using [session] credentials.
  Future<List<SeasonGroup>> getSeasonGroups({
    required MediaItem series,
    required String seriesId,
    required ProviderSession session,
  }) async {
    final baseUrl = session.baseUrl ?? series.metadata['portalUrl']?.toString();
    final mac = session.macAddress ?? series.metadata['macAddress']?.toString();
    if (baseUrl == null || baseUrl.isEmpty || mac == null || mac.isEmpty) {
      return const [];
    }

    final client = StalkerPortalClient(
      baseUrl: baseUrl,
      macAddress: mac,
      serial: session.deviceId,
      token: session.portalToken,
      logger: _logger,
    );

    final rawSeasons = await client.getSeriesSeasons(seriesId);
    if (rawSeasons.isEmpty) return const [];

    final groups = <SeasonGroup>[];
    for (var i = 0; i < rawSeasons.length; i++) {
      final seasonItem = rawSeasons[i];
      final seasonName = seasonItem['name']?.toString() ?? 'Season ${i + 1}';
      final seasonNum =
          int.tryParse(seasonItem['season_num']?.toString() ?? '') ??
          int.tryParse(seasonItem['season_number']?.toString() ?? '') ??
          (seasonItem['id'] != null && seasonItem['id'].toString().contains(':')
              ? int.tryParse(seasonItem['id'].toString().split(':').last)
              : null) ??
          int.tryParse(RegExp(r'\d+').firstMatch(seasonName)?.group(0) ?? '') ??
          (i + 1);
      final seasonCmd =
          seasonItem['cmd']?.toString() ?? series.metadata['cmd']?.toString() ?? '';

      final epListRaw =
          seasonItem['series'] ?? seasonItem['episodes'] ?? seasonItem['files'];
      final epNumbers = <int>[];
      if (epListRaw is List) {
        for (final el in epListRaw) {
          final n = int.tryParse(el.toString());
          if (n != null) epNumbers.add(n);
        }
      } else if (epListRaw is String && epListRaw.isNotEmpty) {
        for (final part in epListRaw.split(RegExp(r'[,;]'))) {
          final n = int.tryParse(part.trim());
          if (n != null) epNumbers.add(n);
        }
      } else if (epListRaw is num && epListRaw > 0) {
        for (var ep = 1; ep <= epListRaw.toInt(); ep++) {
          epNumbers.add(ep);
        }
      }

      if (epNumbers.isEmpty) {
        epNumbers.add(1);
      } else {
        epNumbers.sort();
      }

      final episodes = epNumbers.map((epNum) {
        return MediaItem(
          id: '${series.id}_s${seasonNum}_ep$epNum',
          providerId: series.providerId,
          providerType: series.providerType,
          mediaType: MediaType.episode,
          title: epNumbers.length == 1 && seasonItem['name'] != null
              ? '${seasonItem['name']}'
              : 'Episode $epNum',
          subtitle: seasonName,
          poster: seasonItem['screenshot_uri']?.toString() ?? series.poster,
          backdrop: series.backdrop,
          genres: series.genres,
          metadata: {
            ...series.metadata,
            'type': 'series',
            'seriesId': seriesId,
            'seasonNumber': seasonNum,
            'episodeNumber': epNum,
            'seriesIndex': epNum,
            if (seasonCmd.isNotEmpty) 'cmd': seasonCmd,
          },
          createdAt: series.createdAt,
          updatedAt: series.updatedAt,
        );
      }).toList();

      groups.add(
        SeasonGroup(
          number: seasonNum,
          name: seasonName,
          episodes: episodes,
        ),
      );
    }

    groups.sort((a, b) => a.number.compareTo(b.number));
    for (final group in groups) {
      group.episodes.sort((a, b) {
        final epA =
            int.tryParse(a.metadata['episodeNumber']?.toString() ?? '') ?? 0;
        final epB =
            int.tryParse(b.metadata['episodeNumber']?.toString() ?? '') ?? 0;
        return epA.compareTo(epB);
      });
    }
    return groups;
  }
}
