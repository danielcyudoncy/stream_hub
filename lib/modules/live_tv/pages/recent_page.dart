import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/responsive_helper.dart';

import '../controllers/live_tv_controller.dart';
import '../../../core/routes/app_routes.dart';
import '../../../shared/widgets/app_scaffold.dart';
import '../../../shared/widgets/channel_card.dart';
import '../../../shared/widgets/section_header.dart';
import '../../../shared/widgets/empty_library.dart';

class RecentPage extends GetView<LiveTVController> {
  const RecentPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'Recent',
      showNavigation: false,
      body: Obx(() {
        if (controller.isLoading.value) {
          return const Center(
            child: CircularProgressIndicator(),
          );
        }

        if (controller.recentChannels.isEmpty) {
          return const EmptyLibrary(
            title: 'No Recent Activity',
            description:
                'Watch a channel to see your recent activity here.',
          );
        }

        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm,
                ),
                child: SectionHeader(
                  title: 'Recently Viewed',
                  subtitle: '${controller.recentChannels.length} channels',
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.all(AppSpacing.md),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: ResponsiveHelper.isPhone(context) ? 2 : (ResponsiveHelper.isDesktop(context) ? 4 : 3),
                  crossAxisSpacing: AppSpacing.md,
                  mainAxisSpacing: AppSpacing.md,
                  childAspectRatio: 0.75,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final item = controller.recentChannels[index];
                    return ChannelCard(
                      channel: item,
                      onTap: () => Get.toNamed(
                        AppRoutes.channelDetails,
                        parameters: {'channelId': item.id},
                      ),
                      onFavorite: () => controller.toggleFavorite(item),
                      showFavoriteButton: true,
                    );
                  },
                  childCount: controller.recentChannels.length,
                ),
              ),
            ),
          ],
        );
      }),
    );
  }
}
