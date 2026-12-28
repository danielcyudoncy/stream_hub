import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/helpers/platform_helper.dart';
import '../../core/services/app_update_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_radius.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../data/models/app_update_info.dart';
import '../widgets/tv_focusable.dart';

class AppUpdateDialog extends StatefulWidget {
  final AppUpdateInfo updateInfo;

  const AppUpdateDialog({
    super.key,
    required this.updateInfo,
  });

  static Future<void> show({
    required AppUpdateInfo updateInfo,
  }) async {
    await Get.dialog(
      AppUpdateDialog(updateInfo: updateInfo),
      barrierDismissible: !updateInfo.forceUpdate,
    );
  }

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog>
    with WidgetsBindingObserver {
  AppUpdateInfo get updateInfo => widget.updateInfo;

  String get _displayFileSize => PlatformHelper.isMacOS
      ? updateInfo.formattedMacosFileSize
      : updateInfo.formattedFileSize;

  String get _browserDownloadUrl => PlatformHelper.isMacOS
      ? (updateInfo.macosDownloadUrl ?? '')
      : updateInfo.apkUrl;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (!Get.isRegistered<AppUpdateService>()) return;
    final updateService = Get.find<AppUpdateService>();
    updateService.onAppResumed(updateInfo).then((updated) {
      if (updated && mounted && (Get.isDialogOpen ?? false)) {
        Get.back();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final updateService = Get.find<AppUpdateService>();

    return PopScope(
      canPop: !updateInfo.forceUpdate,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 600),
          child: Material(
            color: Colors.transparent,
            child: Container(
              margin: const EdgeInsets.all(AppSpacing.lg),
              padding: const EdgeInsets.all(AppSpacing.xl),
              decoration: BoxDecoration(
                color: colorScheme.surface,
                borderRadius: AppRadius.large,
                border: Border.all(
                  color: colorScheme.onSurface.withValues(alpha: 0.12),
                  width: 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.5),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Obx(() {
                final status = updateService.status.value;
                final isDownloading = status == AppUpdateStatus.downloading;
                final isInstalling = status == AppUpdateStatus.installing;
                final isDownloaded = status == AppUpdateStatus.downloaded;

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeader(context, colorScheme),
                    AppSpacing.heightMD,
                    if (updateInfo.forceUpdate) ...[
                      _buildMandatoryBanner(context),
                      AppSpacing.heightMD,
                    ],
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (updateInfo.releaseNotes.isNotEmpty) ...[
                              Text(
                                "What's New:",
                                style: AppTypography.getBody(
                                  color: colorScheme.onSurface,
                                ).copyWith(fontWeight: FontWeight.bold),
                              ),
                              AppSpacing.heightSM,
                              ...updateInfo.releaseNotes.map(
                                (note) => Padding(
                                  padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '• ',
                                        style: AppTypography.getBody(
                                          color: colorScheme.primary,
                                        ),
                                      ),
                                      Expanded(
                                        child: Text(
                                          note,
                                          style: AppTypography.getBody(
                                            color: colorScheme.onSurface.withValues(alpha: 0.85),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (isDownloading) ...[
                      AppSpacing.heightMD,
                      _buildDownloadProgress(context, colorScheme, updateService),
                    ] else if (isInstalling) ...[
                      AppSpacing.heightMD,
                      _buildInstallingIndicator(context, colorScheme),
                    ] else if (isDownloaded) ...[
                      AppSpacing.heightMD,
                      _buildReadyToInstallBanner(context, colorScheme),
                    ] else if (status == AppUpdateStatus.error) ...[
                      AppSpacing.heightMD,
                      _buildErrorBanner(context, updateService.errorMessage.value),
                    ],
                    AppSpacing.heightLG,
                    _buildActions(context, colorScheme, updateService, isDownloading, isInstalling, isDownloaded),
                  ],
                );
              }),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, ColorScheme colorScheme) {
    return Row(
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: AppColors.primaryGradient),
            borderRadius: AppRadius.medium,
          ),
          child: const Icon(
            Icons.system_update_rounded,
            color: Colors.white,
            size: 28,
          ),
        ),
        AppSpacing.widthMD,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Update Available',
                style: AppTypography.getHeadline(color: colorScheme.onSurface),
              ),
              AppSpacing.heightXS,
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                children: [
                  Text(
                    'v${updateInfo.latestVersion} (Build ${updateInfo.buildNumber})',
                    style: AppTypography.getCaption(
                      color: colorScheme.primary,
                    ).copyWith(fontWeight: FontWeight.w600),
                  ),
                  if (_displayFileSize.isNotEmpty) ...[
                    Container(
                      width: 4,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colorScheme.onSurface.withValues(alpha: 0.3),
                        shape: BoxShape.circle,
                      ),
                    ),
                    Text(
                      _displayFileSize,
                      style: AppTypography.getCaption(
                        color: colorScheme.onSurface.withValues(alpha: 0.7),
                      ).copyWith(fontWeight: FontWeight.w600),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMandatoryBanner(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.15),
        borderRadius: AppRadius.small,
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline, color: AppColors.warning, size: 20),
          AppSpacing.widthSM,
          Expanded(
            child: Text(
              'This update is required to continue enjoying StreamHub Pro.',
              style: AppTypography.getCaption(color: AppColors.warning).copyWith(fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDownloadProgress(
    BuildContext context,
    ColorScheme colorScheme,
    AppUpdateService service,
  ) {
    final progress = service.downloadProgress.value;
    final pct = (progress * 100).toInt();
    final message = service.downloadStatusMessage.value.isNotEmpty
        ? service.downloadStatusMessage.value
        : 'Connecting to download server...';

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: AppRadius.medium,
        border: Border.all(
          color: colorScheme.primary.withValues(alpha: 0.3),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      value: progress > 0 ? progress : null,
                      valueColor: AlwaysStoppedAnimation<Color>(colorScheme.primary),
                    ),
                  ),
                  AppSpacing.widthSM,
                  Text(
                    'Downloading update...',
                    style: AppTypography.getBody(color: colorScheme.onSurface).copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$pct%',
                  style: AppTypography.getCaption(color: colorScheme.primary).copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          AppSpacing.heightSM,
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress > 0 ? progress : null,
              backgroundColor: colorScheme.onSurface.withValues(alpha: 0.12),
              valueColor: AlwaysStoppedAnimation<Color>(colorScheme.primary),
              minHeight: 8,
            ),
          ),
          AppSpacing.heightSM,
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  message,
                  style: AppTypography.getCaption(
                    color: colorScheme.onSurface.withValues(alpha: 0.8),
                  ).copyWith(fontWeight: FontWeight.w500),
                ),
              ),
              if (updateInfo.formattedFileSize.isNotEmpty)
                Text(
                  'Total: ${updateInfo.formattedFileSize}',
                  style: AppTypography.getCaption(
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInstallingIndicator(BuildContext context, ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colorScheme.primary.withValues(alpha: 0.1),
        borderRadius: AppRadius.small,
      ),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              valueColor: AlwaysStoppedAnimation<Color>(colorScheme.primary),
            ),
          ),
          AppSpacing.widthMD,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Launching installer...',
                  style: AppTypography.getBody(color: colorScheme.onSurface).copyWith(fontWeight: FontWeight.bold),
                ),
                Text(
                  'If prompted by Android, allow "Install unknown apps" to complete.',
                  style: AppTypography.getCaption(color: colorScheme.onSurface.withValues(alpha: 0.7)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReadyToInstallBanner(BuildContext context, ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colorScheme.primary.withValues(alpha: 0.1),
        borderRadius: AppRadius.small,
        border: Border.all(color: colorScheme.primary.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(Icons.install_mobile_rounded, color: colorScheme.primary, size: 22),
          AppSpacing.widthSM,
          Expanded(
            child: Text(
              'Update downloaded. Tap Retry Install to finish, or use Open in Browser if Android blocked the update.',
              style: AppTypography.getCaption(color: colorScheme.onSurface),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(BuildContext context, String error) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.15),
        borderRadius: AppRadius.small,
        border: Border.all(color: AppColors.error.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: AppColors.error, size: 20),
          AppSpacing.widthSM,
          Expanded(
            child: Text(
              error.isNotEmpty ? error : 'Download failed. Please check connection.',
              style: AppTypography.getCaption(color: AppColors.error),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActions(
    BuildContext context,
    ColorScheme colorScheme,
    AppUpdateService service,
    bool isDownloading,
    bool isInstalling,
    bool isDownloaded,
  ) {
    final hasDownloadedApk =
        (service.lastDownloadedApkPath.value ?? '').isNotEmpty;

    return Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        if (!updateInfo.forceUpdate && !isInstalling) ...[
          TvFocusable(
            onTap: () async {
              if (isDownloading) {
                service.cancelDownload();
              } else {
                await service.dismissOptionalUpdate(updateInfo.buildNumber);
              }
              Get.back();
            },
            borderRadius: AppRadius.medium,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
              decoration: BoxDecoration(
                borderRadius: AppRadius.medium,
                border: Border.all(color: colorScheme.onSurface.withValues(alpha: 0.2)),
              ),
              child: Text(
                isDownloading ? 'Cancel' : 'Later',
                style: AppTypography.getBody(color: colorScheme.onSurface),
              ),
            ),
          ),
        ],
        if (_browserDownloadUrl.isNotEmpty)
          TvFocusable(
            onTap: () async {
              await service.openInBrowser(_browserDownloadUrl);
            },
            borderRadius: AppRadius.medium,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
              decoration: BoxDecoration(
                borderRadius: AppRadius.medium,
                border: Border.all(color: colorScheme.primary.withValues(alpha: 0.4)),
                color: colorScheme.primary.withValues(alpha: 0.08),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.open_in_browser_rounded, color: colorScheme.primary, size: 18),
                  AppSpacing.widthXS,
                  Text(
                    'Open in Browser',
                    style: AppTypography.getBody(color: colorScheme.primary).copyWith(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
        TvFocusable(
          autofocus: true,
          onTap: isDownloading
              ? null
              : () async {
                  if (hasDownloadedApk && (isDownloaded || isInstalling || service.status.value == AppUpdateStatus.error)) {
                    await service.retryInstall();
                  } else {
                    await service.startDownloadAndInstall(updateInfo);
                  }
                },
          borderRadius: AppRadius.medium,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl, vertical: AppSpacing.sm),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: AppColors.primaryGradient),
              borderRadius: AppRadius.medium,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isDownloading
                      ? Icons.hourglass_top_rounded
                      : (hasDownloadedApk && (isDownloaded || isInstalling || service.status.value == AppUpdateStatus.error)
                            ? Icons.install_mobile_rounded
                            : Icons.download_rounded),
                  color: Colors.white,
                  size: 20,
                ),
                AppSpacing.widthXS,
                Text(
                  isDownloading
                      ? '${(service.downloadProgress.value * 100).toInt()}% Downloading...'
                      : (hasDownloadedApk && (isDownloaded || isInstalling || service.status.value == AppUpdateStatus.error)
                            ? 'Retry Install'
                            : (PlatformHelper.isMacOS
                                  ? (_displayFileSize.isNotEmpty
                                        ? 'Download DMG ($_displayFileSize)'
                                        : 'Download DMG')
                                  : (_displayFileSize.isNotEmpty
                                        ? 'Install In-App ($_displayFileSize)'
                                        : 'Install In-App'))),
                  style: AppTypography.getBody(color: Colors.white).copyWith(fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
