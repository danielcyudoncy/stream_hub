import 'package:get/get.dart';
import 'package:stream_hub/core/routes/app_routes.dart';
import 'package:stream_hub/data/models/media_item.dart';
import 'package:stream_hub/modules/free_live_tv/controllers/free_live_tv_controller.dart';
import 'package:stream_hub/modules/live_tv/controllers/live_tv_controller.dart';

/// Shared navigation helper that routes live TV [MediaItem]s to either the
/// Free Live TV module or the standard Live TV module while stopping any
/// conflicting inline player instance.
class FreeTvNavigationHelper {
  FreeTvNavigationHelper._();

  /// Returns `true` when [item] belongs to the Free Live TV catalog.
  static bool isFreeLiveTvItem(MediaItem item) {
    final provider = item.providerType.displayName.toLowerCase();
    final providerId = item.providerId.toLowerCase();
    final source = item.metadata['source']?.toString().toLowerCase() ?? '';
    return provider.contains('freelivetv') ||
        provider.contains('free_live_tv') ||
        provider.contains('iptv-org') ||
        providerId.contains('freelivetv') ||
        providerId.contains('free_live_tv') ||
        item.id.startsWith('free_tv_') ||
        source == 'free_live_tv';
  }

  /// Opens [item] in the appropriate Live TV module.
  static void openChannel(MediaItem item) {
    if (isFreeLiveTvItem(item)) {
      if (Get.isRegistered<LiveTVController>()) {
        Get.find<LiveTVController>().stopInlinePlayer();
      }
      Get.toNamed(AppRoutes.freeLiveTV, arguments: {'channel': item});
    } else {
      if (Get.isRegistered<FreeLiveTvController>()) {
        Get.find<FreeLiveTvController>().stopInlinePlayer();
      }
      Get.toNamed(AppRoutes.liveTV, arguments: {'channel': item});
    }
  }
}
