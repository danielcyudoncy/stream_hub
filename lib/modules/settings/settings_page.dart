import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:stream_hub/core/media/enums/playback_engine_preference.dart';
import 'package:stream_hub/core/routes/app_routes.dart';
import 'package:stream_hub/core/theme/app_radius.dart';
import 'package:stream_hub/core/theme/app_spacing.dart';
import 'package:stream_hub/core/theme/app_typography.dart';
import 'package:stream_hub/core/utils/responsive_helper.dart';
import 'package:stream_hub/modules/player/widgets/subtitle_selector.dart';
import 'package:stream_hub/shared/widgets/app_card.dart';
import 'package:stream_hub/shared/widgets/app_scaffold.dart';
import 'package:stream_hub/shared/widgets/section_header.dart';
import 'package:stream_hub/shared/widgets/settings_tile.dart';
import 'package:stream_hub/shared/widgets/tv_focusable.dart';
import 'package:stream_hub/modules/provider_manager/models/provider_enums.dart';
import 'package:stream_hub/core/services/app_update_service.dart';
import 'package:stream_hub/shared/dialogs/confirmation_dialog.dart';
import 'package:stream_hub/shared/dialogs/parental_pin_dialog.dart';
import 'package:stream_hub/data/repositories/subscription_repository.dart';
import 'settings_controller.dart';

class SettingsPage extends GetView<SettingsController> {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AppScaffold(
      title: 'Settings',
      body: Obx(() {
        if (controller.isLoading.value &&
            controller.errorMessage.value.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }

        return ListView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: [
            _buildMediaSourcesSection(context, colorScheme),
            AppSpacing.heightXL,
            _buildSubscriptionSection(context, colorScheme),
            AppSpacing.heightXL,
            _buildCloudSyncSection(context, colorScheme),
            AppSpacing.heightXL,
            _buildAppearanceSection(context, colorScheme),
            AppSpacing.heightXL,
            _buildPlaybackSection(context, colorScheme),
            AppSpacing.heightXL,
            _buildDownloadsSection(context, colorScheme),
            AppSpacing.heightXL,
            _buildStorageSection(context, colorScheme),
            AppSpacing.heightXL,
            _buildNotificationsSection(context, colorScheme),
            AppSpacing.heightXL,
            _buildAccountSection(context, colorScheme),
            AppSpacing.heightXL,
            _buildPrivacySection(context, colorScheme),
            AppSpacing.heightXL,
            _buildAboutSection(context, colorScheme),
            Obx(() {
              final isDevUnlocked = controller.isDeveloperModeUnlocked.value;
              final isOwner = Get.isRegistered<SubscriptionRepository>() &&
                  Get.find<SubscriptionRepository>().isOwnerVip;
              if (!isDevUnlocked && !isOwner) {
                return const SizedBox.shrink();
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppSpacing.heightXL,
                  _buildDeveloperSection(context, colorScheme),
                  Builder(builder: (context) {
                    final isSuperAdminRx = controller.isSuperAdminRx;
                    if (isSuperAdminRx == null) {
                      return const SizedBox.shrink();
                    }
                    return Obx(() {
                      if (!isSuperAdminRx.value) {
                        return const SizedBox.shrink();
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AppSpacing.heightMD,
                          _buildAdminSection(context, colorScheme),
                        ],
                      );
                    });
                  }),
                ],
              );
            }),
            AppSpacing.heightXXL,
          ],
        );
      }),
    );
  }

  Widget _buildMediaSourcesSection(
    BuildContext context,
    ColorScheme colorScheme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          title: 'Media Sources',
          subtitle: 'Manage your IPTV providers and streaming sources',
        ),
        AppSpacing.heightXS,
        AppCard(
          child: Column(
            children: [
              SettingsTile(
                title: 'Manage Media Sources',
                subtitle: 'View, edit, or remove configured IPTV providers',
                leadingIcon: Icons.folder_shared_outlined,
                onTap: () => Get.toNamed(AppRoutes.providerManager),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
              ),
              SettingsTile(
                title: 'Add M3U Playlist',
                subtitle: 'Connect via M3U URL or local file',
                leadingIcon: Icons.video_library_outlined,
                onTap: () => Get.toNamed(
                  AppRoutes.providerForm,
                  arguments: ProviderType.m3u,
                ),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
              ),
              SettingsTile(
                title: 'Add Xtream Codes API',
                subtitle: 'Connect using server address, username & password',
                leadingIcon: Icons.api_outlined,
                onTap: () => Get.toNamed(
                  AppRoutes.providerForm,
                  arguments: ProviderType.xtream,
                ),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
              ),
              SettingsTile(
                title: 'Add Stalker Portal',
                subtitle: 'Connect with MAC address authentication',
                leadingIcon: Icons.satellite_alt_outlined,
                onTap: () => Get.toNamed(
                  AppRoutes.providerForm,
                  arguments: ProviderType.stalker,
                ),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
              ),
              SettingsTile(
                title: 'Add XMLTV Guide',
                subtitle: 'External XMLTV EPG program guide',
                leadingIcon: Icons.public_outlined,
                onTap: () => Get.toNamed(
                  AppRoutes.providerForm,
                  arguments: ProviderType.xmltv,
                ),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
              ),
              SettingsTile(
                title: 'Plex',
                subtitle: 'Plex media server',
                leadingIcon: Icons.live_tv_outlined,
                onTap: () => _showComingSoon('Plex'),
                trailing: _buildComingSoonBadge(colorScheme),
              ),
              SettingsTile(
                title: 'Jellyfin',
                subtitle: 'Jellyfin media server',
                leadingIcon: Icons.movie_outlined,
                onTap: () => _showComingSoon('Jellyfin'),
                trailing: _buildComingSoonBadge(colorScheme),
              ),
              SettingsTile(
                title: 'Emby',
                subtitle: 'Emby media server',
                leadingIcon: Icons.video_collection_outlined,
                onTap: () => _showComingSoon('Emby'),
                trailing: _buildComingSoonBadge(colorScheme),
                showDivider: false,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSubscriptionSection(
    BuildContext context,
    ColorScheme colorScheme,
  ) {
    final subscriptionRepo = Get.isRegistered<SubscriptionRepository>()
        ? Get.find<SubscriptionRepository>()
        : null;
    final sub = subscriptionRepo?.currentSubscription;
    final isOwner = sub?.isOwnerVip ?? false;
    final isTrial = !isOwner && (sub?.isTrial ?? false);
    final isPaid = !isOwner && (sub?.isPremium ?? false) && !isTrial;

    final String tileTitle = isOwner
        ? '👑 Owner Lifetime VIP'
        : isPaid
            ? 'Premium Member'
            : isTrial
                ? '30-Day VIP Trial'
                : 'StreamHub Pro Premium';

    final String tileSubtitle = isOwner
        ? 'Permanent VIP access unlocked for app owner'
        : isPaid
            ? (sub?.isAutoRenewing == true
                ? 'Active (Auto-renewing) • ₦1,000 / month'
                : 'Active (Expires in ${sub?.daysRemaining} days)')
            : isTrial
                ? '${sub?.daysRemaining ?? 30} days remaining • Full access unlocked'
                : 'Unlock unlimited IPTV playlists, multi-view & VOD downloads';

    final String badgeText = isOwner
        ? 'OWNER VIP'
        : isPaid
            ? 'ACTIVE'
            : isTrial
                ? 'TRIAL (${sub?.daysRemaining ?? 30}d)'
                : 'UPGRADE';

    final Color badgeColor = isOwner
        ? Colors.amber
        : isPaid
            ? Colors.green
            : isTrial
                ? Colors.cyan
                : Colors.amber;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          title: 'Subscription',
          subtitle: 'Manage your StreamHub Pro membership and billing',
        ),
        AppSpacing.heightXS,
        AppCard(
          child: TvFocusable(
            onTap: () => Get.toNamed(AppRoutes.subscription),
            borderRadius: BorderRadius.circular(12),
            scale: 1.01,
            child: InkWell(
              onTap: () => Get.toNamed(AppRoutes.subscription),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.workspace_premium_rounded,
                          color: badgeColor,
                          size: 24,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            tileTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.getBody(color: colorScheme.onSurface).copyWith(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: badgeColor.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: badgeColor,
                            ),
                          ),
                          child: Text(
                            badgeText,
                            style: TextStyle(
                              color: badgeColor,
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(
                          Icons.arrow_forward_ios,
                          size: 14,
                          color: colorScheme.onSurface.withValues(alpha: 0.4),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Padding(
                      padding: const EdgeInsets.only(left: 34),
                      child: Text(
                        tileSubtitle,
                        style: AppTypography.getCaption(
                          color: colorScheme.onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildComingSoonBadge(ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colorScheme.outline.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        'Coming Soon',
        style: AppTypography.getCaption(
          color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
        ).copyWith(fontSize: 11, fontWeight: FontWeight.w600),
      ),
    );
  }

  void _showComingSoon(String serviceName) {
    Get.snackbar(
      '$serviceName Integration',
      '$serviceName support will be available in an upcoming update.',
      snackPosition: SnackPosition.BOTTOM,
      backgroundColor: Get.theme.colorScheme.surfaceContainerHighest,
      colorText: Get.theme.colorScheme.onSurface,
    );
  }

  Widget _buildDownloadsSection(BuildContext context, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          title: 'Downloads',
          subtitle: 'Manage downloaded content',
        ),
        AppSpacing.heightXS,
        AppCard(
          child: Column(
            children: [
              SettingsTile(
                title: 'Download Manager',
                subtitle: 'View and manage your downloaded content',
                leadingIcon: Icons.download_outlined,
                onTap: () => Get.toNamed(AppRoutes.downloads),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
              ),
              SettingsTile(
                title: 'Storage Usage',
                subtitle: 'Check download storage usage',
                leadingIcon: Icons.storage_outlined,
                onTap: () => Get.toNamed(AppRoutes.storage),
                showDivider: false,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAppearanceSection(
    BuildContext context,
    ColorScheme colorScheme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          title: 'Appearance',
          subtitle: 'Customize the visual theme',
        ),
        AppSpacing.heightXS,
        AppCard(
          child: Column(
            children: [
              SettingsTile(
                title: 'Theme Mode',
                subtitle: _themeLabel(controller.themeMode.value),
                leadingIcon: Icons.brightness_6_outlined,
                onTap: () => _showThemePicker(context),
              ),
              SettingsTile(
                title: 'Language',
                subtitle: controller.language.value == 'en'
                    ? 'English'
                    : controller.language.value,
                leadingIcon: Icons.language_outlined,
                onTap: () => _showLanguagePicker(context),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCloudSyncSection(BuildContext context, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          title: 'Cloud Synchronization',
          subtitle: 'Sync favorites, watch progress, and settings across your devices',
        ),
        AppSpacing.heightXS,
        AppCard(
          child: Column(
            children: [
              Obx(() {
                final enabled = controller.isCloudSyncEnabled.value;
                return SettingsTile(
                  title: 'Enable Cloud Sync',
                  subtitle: enabled
                      ? 'Favorites, continue watching, and settings are backed up to your cloud account.'
                      : 'Disabled. Data is stored locally on this device only.',
                  leadingIcon: Icons.cloud_sync_outlined,
                  trailing: Switch.adaptive(
                    value: enabled,
                    onChanged: (val) => controller.toggleCloudSync(val),
                  ),
                );
              }),
              Obx(() {
                final enabled = controller.isCloudSyncEnabled.value;
                if (!enabled) return const SizedBox.shrink();

                final isSyncing = controller.isCloudSyncing.value;
                final lastSync = controller.lastCloudSyncTime.value;
                final status = controller.cloudSyncStatusMessage.value;

                String lastSyncText = 'Never';
                if (lastSync != null) {
                  final diff = DateTime.now().difference(lastSync);
                  if (diff.inSeconds < 60) {
                    lastSyncText = 'Just now';
                  } else if (diff.inMinutes < 60) {
                    lastSyncText = '${diff.inMinutes}m ago';
                  } else {
                    lastSyncText = '${diff.inHours}h ago';
                  }
                }

                return SettingsTile(
                  title: 'Sync Now',
                  subtitle: isSyncing
                      ? 'Synchronizing data with cloud...'
                      : (status.isNotEmpty ? '$status • Last sync: $lastSyncText' : 'Last sync: $lastSyncText'),
                  leadingIcon: Icons.sync,
                  trailing: isSyncing
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : TextButton(
                          onPressed: () => controller.triggerManualSync(),
                          child: const Text('Sync'),
                        ),
                  showDivider: false,
                );
              }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAccountSection(BuildContext context, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          title: 'Account',
          subtitle: 'Manage your account details',
        ),
        AppSpacing.heightXS,
        AppCard(
          child: Column(
            children: [
              SettingsTile(
                title: 'Edit Profile',
                subtitle: 'Change your display name and photo',
                leadingIcon: Icons.person_outline,
                onTap: () => Get.toNamed('/profile'),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
              ),
              SettingsTile(
                title: 'Change Password',
                subtitle: 'Update your account password',
                leadingIcon: Icons.lock_outline,
                onTap: () => _showChangePasswordDialog(context),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
              ),
              SettingsTile(
                title: 'Sign Out',
                leadingIcon: Icons.logout,
                iconColor: colorScheme.error,
                onTap: () => _showSignOutDialog(context),
              ),
              SettingsTile(
                title: 'Delete Account',
                leadingIcon: Icons.delete_outline,
                iconColor: colorScheme.error,
                onTap: () => _showDeleteAccountDialog(context),
                showDivider: false,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStorageSection(BuildContext context, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          title: 'Storage',
          subtitle: 'Manage local data and cache',
        ),
        AppSpacing.heightXS,
        AppCard(
          child: Column(
            children: [
              SettingsTile(
                title: 'Clear Cache',
                subtitle: 'Delete cached logos, EPG, and temporary files',
                leadingIcon: Icons.cleaning_services_outlined,
                onTap: () => controller.clearCache(),
              ),
              SettingsTile(
                title: 'Optimize Storage',
                subtitle: 'Compact local database and remove orphaned data',
                leadingIcon: Icons.storage_outlined,
                onTap: () => _showOptimizeDialog(context),
                showDivider: false,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPlaybackSection(BuildContext context, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          title: 'Playback',
          subtitle: 'Video and audio settings',
        ),
        AppSpacing.heightXS,
        AppCard(
          child: Column(
            children: [
              Obx(
                () => SettingsTile(
                  title: 'Preferred Player',
                  subtitle: _playerLabel(controller.preferredPlayer.value),
                  leadingIcon: Icons.play_circle_outline,
                  onTap: () => _showPlayerPicker(context),
                  trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                ),
              ),
              Obx(
                () => SettingsTile(
                  title: 'Stream Buffer Size',
                  subtitle: _bufferLabel(controller.bufferSizeSeconds.value),
                  leadingIcon: Icons.speed_rounded,
                  onTap: () => _showBufferPicker(context),
                  trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                ),
              ),
              Obx(
                () => TvFocusable(
                  borderRadius: AppRadius.medium,
                  scale: 1.01,
                  onTap: () => controller.toggleAutoplayNextEpisode(
                    !controller.autoplayNextEpisode.value,
                  ),
                  child: SwitchListTile(
                    title: Text(
                      'Autoplay Next Episode',
                      style: AppTypography.getBody(color: colorScheme.onSurface),
                    ),
                    subtitle: Text(
                      'Automatically countdown and play the next episode in a series',
                      style: AppTypography.getCaption(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    value: controller.autoplayNextEpisode.value,
                    onChanged: controller.toggleAutoplayNextEpisode,
                    secondary: const Icon(Icons.playlist_play),
                  ),
                ),
              ),
              Obx(
                () => TvFocusable(
                  borderRadius: AppRadius.medium,
                  scale: 1.01,
                  onTap: () => controller.toggleAutoSkipIntro(
                    !controller.autoSkipIntro.value,
                  ),
                  child: SwitchListTile(
                    title: Text(
                      'Auto-Skip Intro',
                      style: AppTypography.getBody(color: colorScheme.onSurface),
                    ),
                    subtitle: Text(
                      'Automatically skip episode intro when timestamp is available',
                      style: AppTypography.getCaption(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    value: controller.autoSkipIntro.value,
                    onChanged: controller.toggleAutoSkipIntro,
                    secondary: const Icon(Icons.fast_forward_outlined),
                  ),
                ),
              ),
              Obx(
                () => Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.sm,
                    AppSpacing.md,
                    AppSpacing.md,
                  ),
                  child: SubtitleSizePicker(
                    fontSize: controller.subtitleFontSize.value,
                    onChanged: controller.changeSubtitleFontSize,
                    showSlider: !ResponsiveHelper.isTV(context),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }


  Widget _buildNotificationsSection(
    BuildContext context,
    ColorScheme colorScheme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          title: 'Notifications',
          subtitle: 'Manage push notifications',
        ),
        AppSpacing.heightXS,
        AppCard(
          child: TvFocusable(
            borderRadius: AppRadius.medium,
            scale: 1.01,
            onTap: () => controller.toggleNotifications(
              !controller.notificationsEnabled.value,
            ),
            child: SwitchListTile(
              title: Text(
                'Enable Notifications',
                style: AppTypography.getBody(color: colorScheme.onSurface),
              ),
              subtitle: Text(
                'Receive updates about your providers',
                style: AppTypography.getCaption(
                  color: colorScheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
              value: controller.notificationsEnabled.value,
              onChanged: (value) => controller.toggleNotifications(value),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPrivacySection(BuildContext context, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          title: 'Privacy',
          subtitle: 'Privacy and security settings',
        ),
        AppSpacing.heightXS,
        AppCard(
          child: Column(
            children: [
              TvFocusable(
                borderRadius: AppRadius.medium,
                scale: 1.01,
                onTap: () {
                  final next = !controller.parentalLockEnabled.value;
                  if (next) {
                    _showSetParentalPinDialog(context);
                  } else {
                    _showDisableParentalLockDialog(context);
                  }
                },
                child: SwitchListTile(
                  title: Text(
                    'Parental Lock',
                    style: AppTypography.getBody(color: colorScheme.onSurface),
                  ),
                  subtitle: Text(
                    'Restrict access to playback and settings with a 4-digit PIN',
                    style: AppTypography.getCaption(
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                  value: controller.parentalLockEnabled.value,
                  onChanged: (value) {
                    if (value) {
                      _showSetParentalPinDialog(context);
                    } else {
                      _showDisableParentalLockDialog(context);
                    }
                  },
                ),
              ),
              if (controller.parentalLockEnabled.value)
                SettingsTile(
                  title: controller.hasParentalPin
                      ? 'Change Parental PIN'
                      : 'Set Parental PIN',
                  subtitle: controller.hasParentalPin
                      ? 'Update your 4-digit security PIN'
                      : 'Configure your 4-digit security PIN',
                  leadingIcon: Icons.password_rounded,
                  onTap: () => controller.hasParentalPin
                      ? _showChangeParentalPinDialog(context)
                      : _showSetParentalPinDialog(context),
                  trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                ),
              SettingsTile(
                title: 'Manage Categories & Visibility',
                subtitle: 'Hide or organize playlist categories',
                leadingIcon: Icons.category_rounded,
                onTap: () => Get.toNamed(AppRoutes.categories),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
              ),
              SettingsTile(
                title: 'Privacy Policy',
                leadingIcon: Icons.privacy_tip_outlined,
                onTap: () => Get.toNamed('/privacy-policy'),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
              ),
              SettingsTile(
                title: 'Terms of Service',
                leadingIcon: Icons.description_outlined,
                onTap: () => Get.toNamed('/terms-of-service'),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                showDivider: false,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAboutSection(BuildContext context, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          title: 'About',
          subtitle: 'Application information & updates',
        ),
        AppSpacing.heightXS,
        AppCard(
          child: Column(
            children: [
              Obx(() {
                final version = controller.currentAppVersion.value;
                final build = controller.currentBuildNumber.value;
                return SettingsTile(
                  title: 'App Version',
                  subtitle: 'StreamHub Pro v$version (Build $build)',
                  leadingIcon: Icons.info_outline,
                  onTap: () => controller.handleSecretVersionTap(),
                  trailing: const Icon(Icons.touch_app_outlined, size: 18),
                );
              }),
              Obx(() {
                final status = controller.updateStatus.value;
                final isChecking = status == AppUpdateStatus.checking;
                final isDownloading = status == AppUpdateStatus.downloading;

                String subtitle = 'Tap to check for latest release';
                if (isChecking) {
                  subtitle = 'Checking for updates...';
                } else if (isDownloading) {
                  subtitle = 'Downloading update...';
                } else if (status == AppUpdateStatus.updateAvailable) {
                  subtitle = 'Update available! Tap to install';
                }

                return SettingsTile(
                  title: 'Check for Updates',
                  subtitle: subtitle,
                  leadingIcon: Icons.system_update_rounded,
                  trailing: isChecking
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 20),
                  onTap: isChecking
                      ? null
                      : () => controller.checkForUpdates(showFeedback: true),
                );
              }),
              SettingsTile(
                title: 'About StreamHub Pro',
                subtitle: 'Application details & licenses',
                leadingIcon: Icons.info_outline,
                onTap: () => Get.toNamed('/about'),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                showDivider: false,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDeveloperSection(BuildContext context, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          title: 'Developer',
          subtitle: 'Advanced options and diagnostics',
        ),
        AppSpacing.heightXS,
        AppCard(
          child: SettingsTile(
            title: 'Developer Tools',
            subtitle: 'Stream, provider and playback diagnostics',
            leadingIcon: Icons.bug_report_outlined,
            onTap: () => Get.toNamed(AppRoutes.developer),
            trailing: const Icon(Icons.arrow_forward_ios, size: 16),
          ),
        ),
        AppSpacing.heightXS,
        AppCard(
          child: SettingsTile(
            title: 'Open Source Licenses',
            leadingIcon: Icons.code_outlined,
            onTap: () => Get.toNamed('/licenses'),
            trailing: const Icon(Icons.arrow_forward_ios, size: 16),
          ),
        ),
      ],
    );
  }

  Widget _buildAdminSection(BuildContext context, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          title: 'Administration',
          subtitle: 'Super admin tools and user entitlements',
        ),
        AppSpacing.heightXS,
        AppCard(
          child: SettingsTile(
            title: 'Super Admin Console',
            subtitle: 'View users, stats, and grant or revoke access',
            leadingIcon: Icons.admin_panel_settings_outlined,
            onTap: () => Get.toNamed(AppRoutes.admin),
            trailing: const Icon(Icons.arrow_forward_ios, size: 16),
            showDivider: false,
          ),
        ),
      ],
    );
  }

  String _themeLabel(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 'Light';
      case ThemeMode.dark:
        return 'Dark';
      default:
        return 'System Default';
    }
  }

  String _playerLabel(PlaybackEnginePreference preference) {
    switch (preference) {
      case PlaybackEnginePreference.mediaKit:
        return 'MediaKit';
      case PlaybackEnginePreference.exoPlayer:
        return 'ExoPlayer';
      case PlaybackEnginePreference.nativeActivity:
        return 'Native Player';
      case PlaybackEnginePreference.vlc:
        return 'VLC';
      case PlaybackEnginePreference.ijk:
        return 'IJK (Experimental)';
      case PlaybackEnginePreference.auto:
        return 'Auto (Recommended)';
    }
  }

  String _playerDescription(PlaybackEnginePreference preference) {
    switch (preference) {
      case PlaybackEnginePreference.mediaKit:
        return 'Always use MediaKit. Best for VOD files.';
      case PlaybackEnginePreference.exoPlayer:
        return 'Always use ExoPlayer. Native Android player with SurfaceView '
            'rendering; fixes black video on some devices.';
      case PlaybackEnginePreference.nativeActivity:
        return 'Always use the fullscreen native Android player. Renders video '
            'outside Flutter, the most reliable option on low-end devices.';
      case PlaybackEnginePreference.vlc:
        return 'Always use VLC. Best for problematic live streams.';
      case PlaybackEnginePreference.ijk:
        return 'Experimental FFmpeg-based engine under evaluation. Use only '
            'for A/B testing against the other engines; not recommended for '
            'daily viewing yet.';
      case PlaybackEnginePreference.auto:
        return 'Pick the best engine per stream. Uses the native player for '
            'problematic live streams.';
    }
  }

  void _showPlayerPicker(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    showModalBottomSheet(
      context: context,
      builder: (context) => Container(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Preferred Player',
                style: AppTypography.getHeadline(color: colorScheme.onSurface),
              ),
              AppSpacing.heightMD,
              RadioGroup<PlaybackEnginePreference>(
                groupValue: controller.preferredPlayer.value,
                onChanged: (value) {
                  if (value != null) {
                    controller.changePreferredPlayer(value);
                    Get.back();
                  }
                },
                child: Column(
                  children: PlaybackEnginePreference.values.map((preference) {
                    final selected =
                        controller.preferredPlayer.value == preference;
                    return TvFocusable(
                      onTap: () {
                        controller.changePreferredPlayer(preference);
                        Get.back();
                      },
                      borderRadius: AppRadius.medium,
                      scale: 1.02,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpacing.xs,
                          horizontal: AppSpacing.xs,
                        ),
                        child: Row(
                          children: [
                            Radio<PlaybackEnginePreference>(value: preference),
                            AppSpacing.widthXS,
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _playerLabel(preference),
                                    style: AppTypography.getBody(
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                  Text(
                                    _playerDescription(preference),
                                    style: AppTypography.getCaption(
                                      color: colorScheme.onSurface.withValues(
                                        alpha: 0.6,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (selected)
                              Icon(Icons.check, color: colorScheme.primary),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _bufferLabel(int seconds) {
    switch (seconds) {
      case 10:
        return '10s (Fast Start)';
      case 20:
        return '20s (Balanced)';
      case 30:
        return '30s (Default)';
      case 60:
        return '60s (Slow / Unstable Networks)';
      default:
        return '${seconds}s';
    }
  }

  void _showBufferPicker(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bufferOptions = [
      (10, '10 Seconds', 'Fast stream start time, best for low-latency'),
      (20, '20 Seconds', 'Balanced buffering for high definition content'),
      (30, '30 Seconds (Default)', 'Recommended buffer for most home Wi-Fi networks'),
      (60, '60 Seconds', 'Extended buffer to prevent stuttering on unstable connections'),
    ];

    showModalBottomSheet(
      context: context,
      builder: (context) => Container(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Stream Buffer Size',
                style: AppTypography.getHeadline(color: colorScheme.onSurface),
              ),
              AppSpacing.heightMD,
              RadioGroup<int>(
                groupValue: controller.bufferSizeSeconds.value,
                onChanged: (value) {
                  if (value != null) {
                    controller.changeBufferSize(value);
                    Get.back();
                  }
                },
                child: Column(
                  children: bufferOptions.map((opt) {
                    final selected = controller.bufferSizeSeconds.value == opt.$1;
                    return TvFocusable(
                      onTap: () {
                        controller.changeBufferSize(opt.$1);
                        Get.back();
                      },
                      borderRadius: AppRadius.medium,
                      scale: 1.02,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpacing.xs,
                          horizontal: AppSpacing.xs,
                        ),
                        child: Row(
                          children: [
                            Radio<int>(value: opt.$1),
                            AppSpacing.widthXS,
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    opt.$2,
                                    style: AppTypography.getBody(
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                  Text(
                                    opt.$3,
                                    style: AppTypography.getCaption(
                                      color: colorScheme.onSurface.withValues(
                                        alpha: 0.6,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (selected)
                              Icon(Icons.check, color: colorScheme.primary),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showThemePicker(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    showModalBottomSheet(
      context: context,
      builder: (context) => Container(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Select Theme',
              style: AppTypography.getHeadline(color: colorScheme.onSurface),
            ),
            AppSpacing.heightMD,
            RadioGroup<ThemeMode>(
              groupValue: controller.themeMode.value,
              onChanged: (value) {
                if (value != null) {
                  controller.changeThemeMode(value);
                  Get.back();
                }
              },
              child: Column(
                children: ThemeMode.values
                    .map(
                      (mode) => TvFocusable(
                        onTap: () {
                          controller.changeThemeMode(mode);
                          Get.back();
                        },
                        borderRadius: AppRadius.medium,
                        scale: 1.02,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: AppSpacing.xs,
                            horizontal: AppSpacing.xs,
                          ),
                          child: Row(
                            children: [
                              Radio<ThemeMode>(value: mode),
                              AppSpacing.widthXS,
                              Text(
                                _themeLabel(mode),
                                style: AppTypography.getBody(
                                  color: colorScheme.onSurface,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showLanguagePicker(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    showModalBottomSheet(
      context: context,
      builder: (context) => Container(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Select Language',
              style: AppTypography.getHeadline(color: colorScheme.onSurface),
            ),
            AppSpacing.heightMD,
            RadioGroup<String>(
              groupValue: controller.language.value,
              onChanged: (value) {
                if (value != null) {
                  controller.changeLanguage(value);
                  Get.back();
                }
              },
              child: const Column(
                children: [
                  Row(
                    children: [
                      Radio<String>(value: 'en'),
                      Text('English'),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showChangePasswordDialog(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.large),
        title: Text(
          'Change Password',
          style: AppTypography.getHeadline(color: colorScheme.onSurface),
        ),
        content: const Text(
          'Password change is managed through your authentication provider.',
          style: TextStyle(fontSize: 14),
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: const Text('OK')),
        ],
      ),
    );
  }

  void _showSignOutDialog(BuildContext context) {
    Get.dialog(
      ConfirmationDialog(
        title: 'Sign Out',
        message: 'Are you sure you want to sign out?',
        confirmText: 'Sign Out',
        onConfirm: controller.logout,
      ),
    );
  }

  void _showDeleteAccountDialog(BuildContext context) {
    Get.dialog(
      ConfirmationDialog(
        title: 'Delete Account',
        message:
            'This action cannot be undone. All your data will be permanently removed.',
        confirmText: 'Delete',
        isDestructive: true,
        onConfirm: () {
          Get.back();
          Get.snackbar(
            'Account Deletion',
            'Account deletion is not yet implemented in offline mode.',
            snackPosition: SnackPosition.BOTTOM,
          );
        },
      ),
    );
  }

  void _showOptimizeDialog(BuildContext context) {
    Get.snackbar(
      'Optimize Storage',
      'Storage optimization will be available in a future update.',
      snackPosition: SnackPosition.BOTTOM,
    );
  }

  Future<void> _showSetParentalPinDialog(BuildContext context) async {
    final success = await ParentalPinDialog.showSetPinDialog(
      context: context,
      onSetPin: (pin) async {
        return await controller.enableParentalLock(pin);
      },
    );

    if (success == true && context.mounted) {
      Get.snackbar(
        'Parental Lock Enabled',
        'PIN protection is now active for playback and restricted settings.',
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
        colorText: Theme.of(context).colorScheme.onSurface,
      );
    }
  }

  Future<void> _showDisableParentalLockDialog(BuildContext context) async {
    if (!controller.hasParentalPin) {
      await controller.disableParentalLock('');
      if (context.mounted) {
        Get.snackbar(
          'Parental Lock Disabled',
          'Parental protection has been turned off.',
          snackPosition: SnackPosition.BOTTOM,
          backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
          colorText: Theme.of(context).colorScheme.onSurface,
        );
      }
      return;
    }

    final success = await ParentalPinDialog.showDisableDialog(
      context: context,
      onValidate: (pin) async {
        return await controller.disableParentalLock(pin);
      },
    );

    if (success == true && context.mounted) {
      Get.snackbar(
        'Parental Lock Disabled',
        'Parental protection has been turned off.',
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
        colorText: Theme.of(context).colorScheme.onSurface,
      );
    }
  }

  Future<void> _showChangeParentalPinDialog(BuildContext context) async {
    if (!controller.hasParentalPin) {
      await _showSetParentalPinDialog(context);
      return;
    }

    final success = await ParentalPinDialog.showChangePinDialog(
      context: context,
      onChangePin: (currentPin, newPin) async {
        return await controller.changeParentalPin(
          currentPin: currentPin,
          newPin: newPin,
        );
      },
    );

    if (success == true && context.mounted) {
      Get.snackbar(
        'PIN Updated',
        'Parental security PIN has been updated successfully.',
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
        colorText: Theme.of(context).colorScheme.onSurface,
      );
    }
  }
}

