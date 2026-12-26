import 'package:flutter_test/flutter_test.dart';
import 'package:stream_hub/core/media/enums/media_source_type.dart';
import 'package:stream_hub/core/media/enums/media_type.dart';
import 'package:stream_hub/core/services/clean_logo_service.dart';
import 'package:stream_hub/data/models/media_item.dart';

void main() {
  group('CleanLogoService', () {
    test('normalizes provider prefixes, brackets, quality tags, and accents', () {
      expect(CleanLogoService.normalizeChannelName('|AF| SABC 2 HD'), 'sabc 2');
      expect(CleanLogoService.normalizeChannelName('|DSTV| CGTN Africa FHD'), 'cgtn africa');
      expect(CleanLogoService.normalizeChannelName('[PT] RTP África 4K'), 'rtp africa');
      expect(CleanLogoService.normalizeChannelName('BBC News (UK) HEVC'), 'bbc news');
      expect(CleanLogoService.normalizeChannelName('ESPN 2 |BACKUP|'), 'espn 2');
    });

    test('finds clean logo URLs for known channels', () {
      final sabc2 = CleanLogoService.findCleanLogoUrl('|AF| SABC 2 HD');
      expect(sabc2, contains('sabc-2-za.png'));

      final cgtn = CleanLogoService.findCleanLogoUrl('|AF| CGTN AFRICA');
      expect(cgtn, contains('cgtn-int.png'));

      final rtp = CleanLogoService.findCleanLogoUrl('|AF| RTP ÁFRICA');
      expect(rtp, contains('rtp-africa-pt.png'));
    });

    test('returns null primaryUrl when no clean logo matches (no provider logo)', () {
      final now = DateTime.now();
      final item = MediaItem(
        id: 'ch-unknown',
        providerId: 'prov-1',
        providerType: MediaSourceType.xtream,
        mediaType: MediaType.channel,
        title: '|AF| Super Rare Local Station',
        createdAt: now,
        updatedAt: now,
      );

      final resolved = CleanLogoService.resolve(
        item,
        providerPoster: 'https://provider.example/logo.png',
      );
      expect(resolved.isCleanOverride, isFalse);
      expect(resolved.primaryUrl, isNull);
      expect(resolved.fallbackUrl, isNull);
    });

    test('returns clean logo as primary with no provider fallback', () {
      final now = DateTime.now();
      final item = MediaItem(
        id: 'ch-sabc3',
        providerId: 'prov-1',
        providerType: MediaSourceType.xtream,
        mediaType: MediaType.channel,
        title: '|AF| SABC 3 HD',
        createdAt: now,
        updatedAt: now,
      );

      final resolved = CleanLogoService.resolve(
        item,
        providerPoster: 'https://provider.example/watermarked-sabc3.png',
      );
      expect(resolved.isCleanOverride, isTrue);
      expect(resolved.primaryUrl, contains('sabc-3-za.png'));
      expect(resolved.fallbackUrl, isNull);
    });
  });
}
