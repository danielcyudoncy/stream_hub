// modules/live_tv/pages/live_tv_page.dart
import 'dart:async';
import 'dart:io';
import 'package:floating/floating.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../../core/iptv/models/player_negotiation.dart';
import '../../../core/media/enums/playback_state.dart';
import '../../../core/media/player/pip_floating_capable.dart';
import '../../../data/models/media_item.dart';
import '../../../data/services/provider_sync_service.dart';
import '../../../core/routes/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/helpers/platform_helper.dart';
import '../../../core/utils/responsive_helper.dart';
import '../../../shared/widgets/app_scaffold.dart';
import '../../../shared/widgets/empty_library.dart';
import '../../../shared/widgets/keep_screen_on.dart';
import '../../../shared/widgets/provider_selector_button.dart';
import '../controllers/live_tv_controller.dart';
import '../widgets/live_tv_category_bar.dart';
import '../widgets/live_tv_channel_card.dart';
import '../widgets/live_tv_embedded_player.dart';
import '../widgets/live_tv_skeleton.dart';
import '../widgets/multi_view_layout_dialog.dart';
import '../../epg/pages/tv_guide_page.dart';
import '../../../shared/widgets/tv_focusable.dart';

class LiveTVPage extends StatefulWidget {
  const LiveTVPage({super.key});

  @override
  State<LiveTVPage> createState() => _LiveTVPageState();
}

class _LiveTVPageState extends State<LiveTVPage> {
  LiveTVController get controller => Get.find<LiveTVController>();

  Floating? _floating;
  StreamSubscription<PlaybackState>? _stateSub;
  StreamSubscription<PlaybackEngineKind>? _engineKindSub;
  Worker? _activeChannelWorker;
  Worker? _scrollWorker;
  final ScrollController _scrollController = ScrollController();

  static bool get _isPiPSupported => Platform.isAndroid;

  final GlobalKey<PopupMenuButtonState<String>> _sortPopupKey =
      GlobalKey<PopupMenuButtonState<String>>();
  final GlobalKey<PopupMenuButtonState<String>> _morePopupKey =
      GlobalKey<PopupMenuButtonState<String>>();

  final GlobalKey<LiveTvEmbeddedPlayerState> _embeddedPlayerKey =
      GlobalKey<LiveTvEmbeddedPlayerState>();
  final FocusNode _providerButtonFocusNode =
      FocusNode(debugLabel: 'LiveTvProviderButton');
  FocusNode? _lastFocusedCategoryNode;
  bool _didInitialEmptyReload = false;

  @override
  void initState() {
    super.initState();
    if (_isPiPSupported) {
      _floating = Floating();
    }
    _setupAutoPiP();
    _scrollWorker = ever(controller.scrollToChannelId, (id) {
      if (id != null) {
        _triggerScrollToChannel(id);
      }
    });
  }

  void _setupAutoPiP() {
    _activeChannelWorker = ever(controller.activePlayingChannel, (_) {
      _bindPlayerController();
    });
    _bindPlayerController();
  }

  void _injectFloatingIntoAdapter() {
    final playerCtrl = controller.inlinePlayerController;
    final f = _floating;
    if (playerCtrl == null || f == null) return;
    final a = playerCtrl.playbackController.engine.adapter;
    if (a is PipFloatingCapable) {
      (a as PipFloatingCapable).setFloating(f);
    }
  }

  void _bindPlayerController() {
    _stateSub?.cancel();
    _stateSub = null;
    _engineKindSub?.cancel();
    _engineKindSub = null;

    void attach() {
      final playerCtrl = controller.inlinePlayerController;
      if (playerCtrl == null) return;

      _injectFloatingIntoAdapter();

      _engineKindSub = playerCtrl.playbackController.engine.engineKindRx.stream
          .listen((_) {
            _injectFloatingIntoAdapter();
          });

      _stateSub = playerCtrl.playbackController.engine.stateRx.listen((state) {
        if (state == PlaybackState.playing) {
          _enableAutoPiP();
        } else if (state == PlaybackState.paused ||
            state == PlaybackState.stopped ||
            state == PlaybackState.completed ||
            state == PlaybackState.error) {
          _disableAutoPiP();
        }
      });

      if (playerCtrl.playbackController.engine.stateRx.value ==
          PlaybackState.playing) {
        _enableAutoPiP();
      }
    }

    if (controller.inlinePlayerController != null) {
      attach();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) attach();
      });
    }
  }

  Future<void> _enableAutoPiP() async {
    if (!_isPiPSupported || _floating == null) return;
    try {
      final pipAvailable = await _floating!.isPipAvailable;
      if (pipAvailable) {
        await _floating!.enable(const OnLeavePiP());
      }
    } catch (_) {}
  }

  Future<void> _disableAutoPiP() async {
    if (!_isPiPSupported || _floating == null) return;
    try {
      await _floating!.cancelOnLeavePiP();
    } catch (_) {}
  }

  void _triggerScrollToChannel(String channelId) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final index = controller.filteredChannels.indexWhere(
        (c) => c.id == channelId,
      );
      if (index < 0) return;

      final isTV = ResponsiveHelper.isTV(context);
      final isDesktop = ResponsiveHelper.isDesktop(context);
      final isTablet = ResponsiveHelper.isTablet(context);
      final crossAxisCount = isTV ? 5 : (isDesktop ? 4 : (isTablet ? 3 : 2));
      final isList = controller.selectedView.value == 'list';

      double offset = 0;
      if (isList) {
        offset = index * 68.0;
      } else {
        final rowIndex = index ~/ crossAxisCount;
        final screenWidth = MediaQuery.of(context).size.width;
        final totalSpacing =
            (crossAxisCount - 1) * AppSpacing.sm + AppSpacing.md * 2;
        final cardWidth = (screenWidth - totalSpacing) / crossAxisCount;
        final cardHeight = cardWidth / (isTV ? 1.1 : 1.0);
        offset = rowIndex * (cardHeight + AppSpacing.sm);
      }

      final maxScroll = _scrollController.position.maxScrollExtent;
      final clamped = offset.clamp(0.0, maxScroll);
      _scrollController.animateTo(
        clamped,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeInOut,
      );
    });
  }

  @override
  void dispose() {
    _providerButtonFocusNode.dispose();
    _scrollWorker?.dispose();
    _scrollController.dispose();
    _disableAutoPiP();
    _stateSub?.cancel();
    _engineKindSub?.cancel();
    _activeChannelWorker?.dispose();
    if (Get.isRegistered<LiveTVController>()) {
      Get.find<LiveTVController>().stopInlinePlayer();
    }
    super.dispose();
  }

  void _focusPlayerFromCategory() {
    _embeddedPlayerKey.currentState?.focusPlayer();
  }

  void _focusLastCategory() {
    if (_lastFocusedCategoryNode != null &&
        _lastFocusedCategoryNode!.canRequestFocus) {
      _lastFocusedCategoryNode!.requestFocus();
    }
  }

  void _focusProviderButton() {
    if (_providerButtonFocusNode.canRequestFocus) {
      _providerButtonFocusNode.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop =
        PlatformHelper.isDesktop || ResponsiveHelper.isDesktop(context);
    final isTV =
        !isDesktop && (PlatformHelper.isTV || ResponsiveHelper.isTV(context));
    final isTablet = ResponsiveHelper.isTablet(context);
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    final crossAxisCount = isTV ? 5 : (isDesktop ? 4 : (isTablet ? 3 : 2));

    if (controller.channels.isNotEmpty) {
      _didInitialEmptyReload = false;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!controller.isLoading.value) {
        if (controller.channels.isEmpty && !_didInitialEmptyReload) {
          _didInitialEmptyReload = true;
          controller.reloadLiveTVData();
        }
        controller.syncHiddenCategories();
        controller.handleNavigationArguments();
      }
    });

    if (isTV) {
      return const TVGuidePage();
    }

    // Track landscape state while in fullscreen to prevent premature auto-exit race
    if (isLandscape && controller.isFullscreenMode.value) {
      controller.hasBeenLandscapeInFullscreen = true;
    }

    // Auto-exit fullscreen only if device was actually in landscape and is now rotated back to portrait
    if (!isLandscape &&
        controller.isFullscreenMode.value &&
        !isTV &&
        !isDesktop) {
      if (controller.hasBeenLandscapeInFullscreen &&
          DateTime.now()
                  .difference(controller.lastFullscreenEntered)
                  .inMilliseconds >
              800) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (controller.isFullscreenMode.value) {
            controller.exitFullscreen();
          }
        });
      }
    }

    final mainScaffold = Obx(() {
      final isFullscreen = controller.isFullscreenMode.value;
      final isSyncingCatalog = Get.isRegistered<ProviderSyncService>() &&
          Get.find<ProviderSyncService>().isPreparingCatalog;
      if (controller.isLoading.value ||
          (controller.channels.isEmpty && isSyncingCatalog)) {
        return PopScope(
          canPop: !isFullscreen,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (controller.isFullscreenMode.value) {
              controller.exitFullscreen();
            }
          },
          child: const AppScaffold(
            title: 'Live TV',
            showAppBar: false,
            resizeToAvoidBottomInset: false,
            body: LiveTvSkeleton(),
          ),
        );
      }

      final filtered = controller.filteredChannels;
      final isList = controller.selectedView.value == 'list';
      final query = controller.searchQuery.value;
      final favoritesOnly = controller.showFavoritesOnly.value;
      final selectedCat = controller.selectedCategory.value;

      PopScope wrapPop(Widget child) => PopScope(
            canPop: !isFullscreen,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              if (controller.isFullscreenMode.value) {
                controller.exitFullscreen();
              }
            },
            child: child,
          );

      // Intentional Fullscreen Toggle Mode (Preserves stream continuously!)
      if (isFullscreen) {
        return wrapPop(
          AppScaffold(
            title: 'Live TV',
            showAppBar: false,
            showNavigation: false,
            body: Container(
              color: Colors.black,
              width: double.infinity,
              height: double.infinity,
              child: LiveTvEmbeddedPlayer(
                key: _embeddedPlayerKey,
                controller: controller,
                isFullscreen: true,
                autofocus: true,
              ),
            ),
          ),
        );
      }

      // Landscape 2-Pane Side-by-Side View (Player on left, channels on right)
      if (isLandscape && !isDesktop) {
        return wrapPop(
          AppScaffold(
            title: 'Live TV',
            showAppBar: false,
            resizeToAvoidBottomInset: false,
            body: LayoutBuilder(
              builder: (context, constraints) {
                return Row(
                  children: [
                    // Left Pane (44%): Top Bar + Featured Hero / Embedded Player + Category Bar
                    SizedBox(
                      width: constraints.maxWidth * 0.44,
                      child: Column(
                        children: [
                          _buildTopAppBar(context, isList),
                          Expanded(
                            child: LiveTvEmbeddedPlayer(
                              key: _embeddedPlayerKey,
                              controller: controller,
                              isFullscreen: false,
                              autofocus: false,
                              onMoveDown: _focusLastCategory,
                              onMoveUp: _focusProviderButton,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(
                              top: 2.0,
                              bottom: 2.0,
                            ),
                            child: LiveTvCategoryBar(
                              categories: controller.categories,
                              selectedCategory:
                                  controller.selectedCategory.value,
                              showFavoritesOnly:
                                  controller.showFavoritesOnly.value,
                              favoritesCount: controller.favorites.length,
                              onCategorySelected: (cat) =>
                                  controller.setCategory(cat),
                              onFavoritesToggle: (fav) =>
                                  controller.setFavoritesOnly(fav),
                              onMoveUp: _focusPlayerFromCategory,
                              onFocusCategory: (node) =>
                                  _lastFocusedCategoryNode = node,
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Vertical subtle separator
                    Container(
                      width: 1.0,
                      color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.12),
                    ),

                    // Right Pane (56%): Channels header + Independent list/grid
                    Expanded(
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.md,
                              vertical: 3.0,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    favoritesOnly
                                        ? 'Favorite Channels'
                                        : selectedCat,
                                    style: TextStyle(
                                      fontSize: 13.0,
                                      fontWeight: FontWeight.w700,
                                      color: Theme.of(context).colorScheme.onSurface,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: AppSpacing.xs),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7.0,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.primary.withValues(
                                      alpha: 0.15,
                                    ),
                                    borderRadius: AppRadius.pill,
                                    border: Border.all(
                                      color: AppColors.primary.withValues(
                                        alpha: 0.3,
                                      ),
                                    ),
                                  ),
                                  child: Text(
                                    '${filtered.length}',
                                    style: const TextStyle(
                                      color: AppColors.primary,
                                      fontSize: 10.0,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: RefreshIndicator(
                              onRefresh: () async => controller.refresh(),
                              child: _buildChannelListView(
                                filtered,
                                isList,
                                isTV,
                                crossAxisCount,
                                query,
                                favoritesOnly,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      }

      // Default Portrait View: Pinned Top Section + Independent Channel List Below
      return wrapPop(
        AppScaffold(
          title: 'Live TV',
          showAppBar: false,
          resizeToAvoidBottomInset: false,
          body: Column(
            children: [
              // 1. Fixed Sticky App Bar at Top
              _buildTopAppBar(context, isList),

              // 2. Fixed Pinned Top Player (Never scrolls away!)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: isDesktop || isTablet
                      ? (MediaQuery.sizeOf(context).height * 0.40).clamp(
                          200.0,
                          360.0,
                        )
                      : double.infinity,
                ),
                child: LiveTvEmbeddedPlayer(
                  key: _embeddedPlayerKey,
                  controller: controller,
                  isFullscreen: false,
                  autofocus: false,
                  onMoveDown: _focusLastCategory,
                  onMoveUp: _focusProviderButton,
                ),
              ),

              // 3. Fixed Pinned Category Bar (Never scrolls away!)
              Padding(
                padding: const EdgeInsets.only(top: 2.0, bottom: 2.0),
                child: LiveTvCategoryBar(
                  categories: controller.categories,
                  selectedCategory: controller.selectedCategory.value,
                  showFavoritesOnly: controller.showFavoritesOnly.value,
                  favoritesCount: controller.favorites.length,
                  onCategorySelected: (cat) {
                    controller.setCategory(cat);
                  },
                  onFavoritesToggle: (fav) {
                    controller.setFavoritesOnly(fav);
                  },
                  onMoveUp: _focusPlayerFromCategory,
                  onFocusCategory: (node) =>
                      _lastFocusedCategoryNode = node,
                ),
              ),

              // 4. Fixed Category Header with Channel Count
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: 2.0,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        favoritesOnly ? 'Favorite Channels' : selectedCat,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7.0,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.15),
                        borderRadius: AppRadius.pill,
                        border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Text(
                        '${filtered.length}',
                        style: const TextStyle(
                          color: AppColors.primary,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 2.0),

              // 5. Scrollable Channel List / Grid Below Pinned Section
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () async => controller.refresh(),
                  child: _buildChannelListView(
                    filtered,
                    isList,
                    isTV,
                    crossAxisCount,
                    query,
                    favoritesOnly,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    });

    if (!_isPiPSupported || _floating == null || isTV || isDesktop) {
      return mainScaffold;
    }

    return PiPSwitcher(
      floating: _floating!,
      childWhenEnabled: Scaffold(
        backgroundColor: Colors.black,
        body: Obx(() {
          final playerCtrl = controller.inlinePlayerController;
          if (playerCtrl == null) return const SizedBox.shrink();
          playerCtrl.playbackController.engine.engineKindRx.value;
          final adapter = playerCtrl.playbackController.engine.adapter;
          return ColoredBox(
            color: Colors.black,
            child: SizedBox.expand(
              child: KeepScreenOn(child: adapter.buildPlayerWidget()),
            ),
          );
        }),
      ),
      childWhenDisabled: mainScaffold,
    );
  }

  Widget _buildChannelListView(
    List<MediaItem> filtered,
    bool isList,
    bool isTV,
    int crossAxisCount,
    String query,
    bool favoritesOnly,
  ) {
    if (filtered.isEmpty) {
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: EmptyLibrary(
              title: query.isNotEmpty
                  ? 'No Matching Channels'
                  : (favoritesOnly
                        ? 'No Favorite Channels'
                        : 'No Channels in This Category'),
              description: query.isNotEmpty
                  ? 'No channels matched "$query". Try a different search keyword or clear the search.'
                  : (favoritesOnly
                        ? 'You haven\'t added any channels to your favorites yet. Tap the heart on any channel to favorite it.'
                        : 'No channels were found in this category. Try selecting another category or resetting filters.'),
              actionLabel: 'Reset Filters',
              onAction: _clearFilters,
            ),
          ),
        ),
      );
    }

    if (isList) {
      return ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: 2.0,
        ),
        itemCount: filtered.length,
        itemBuilder: (context, index) {
          final item = filtered[index];
          return Obx(() {
            final isPlaying =
                controller.activePlayingChannel.value?.id == item.id;
            return LiveTvChannelCard(
              channel: item,
              isList: true,
              isPlaying: isPlaying,
              regionId: 'live_channels',
              itemId: item.id,
              itemIndex: index,
              onTap: isPlaying
                  ? controller.expandToFullscreen
                  : () => controller.openChannel(item),
              onFavorite: () => controller.toggleFavorite(item),
            );
          });
        },
      );
    }

    return GridView.builder(
      controller: _scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(AppSpacing.md),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,
        crossAxisSpacing: AppSpacing.sm,
        mainAxisSpacing: AppSpacing.sm,
        childAspectRatio: isTV ? 1.1 : 1.0,
      ),
      itemCount: filtered.length,
      itemBuilder: (context, index) {
        final item = filtered[index];
        return Obx(() {
          final isPlaying =
              controller.activePlayingChannel.value?.id == item.id;
          return LiveTvChannelCard(
            channel: item,
            isList: false,
            isPlaying: isPlaying,
            regionId: 'live_channels',
            itemId: item.id,
            itemIndex: index,
            onTap: isPlaying
                ? controller.expandToFullscreen
                : () => controller.openChannel(item),
            onFavorite: () => controller.toggleFavorite(item),
          );
        });
      },
    );
  }

  Widget _buildTopAppBar(BuildContext context, bool isList) {
    return Container(
      padding: EdgeInsets.only(
        top: MediaQuery.of(context).padding.top + 2.0,
        bottom: 2.0,
        left: AppSpacing.md,
        right: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 0.95),
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.1),
            width: 1.0,
          ),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 325;
          final isUltraCompact = constraints.maxWidth < 240;

          return Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Live TV',
                      style: AppTypography.getDisplay(color: AppColors.primary)
                          .copyWith(
                            fontWeight: FontWeight.bold,
                            fontSize: isCompact ? 17.0 : 19.0,
                            shadows: [
                              BoxShadow(
                                color: AppColors.primary.withValues(alpha: 0.4),
                                blurRadius: 8.0,
                              ),
                            ],
                          ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (!isUltraCompact)
                      Text(
                        '${controller.channels.length} Channels',
                        style: TextStyle(
                          fontSize: 10.0,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 4.0),

              // Provider Switcher Button (Compact Initial Avatar)
              ProviderSelectorButton(
                focusNode: _providerButtonFocusNode,
                onMoveDown: _focusPlayerFromCategory,
                selectedProviderId: controller.selectedProvider.value,
                onSelectProvider: (providerId) =>
                    controller.setProvider(providerId),
                sheetTitle: 'Live TV Provider',
                isCompact: true,
              ),

              if (!isCompact) ...[
                // View Mode Toggle (Grid vs List)
                TvFocusable(
                  onTap: () {
                    controller.setView(isList ? 'grid' : 'list');
                  },
                  scale: 1.15,
                  borderRadius: BorderRadius.circular(24),
                  child: IconButton(
                    padding: const EdgeInsets.all(6.0),
                    constraints: const BoxConstraints(),
                    icon: Icon(
                      isList
                          ? Icons.grid_view_rounded
                          : Icons.view_agenda_rounded,
                      size: 18.0,
                    ),
                    color: isList
                        ? AppColors.primary
                        : Theme.of(context).colorScheme.onSurface,
                    tooltip: isList
                        ? 'Switch to Grid View'
                        : 'Switch to List View',
                    onPressed: null,
                  ),
                ),

                // Sort Menu
                _buildSortMenu(),

                // Multi-View (2-4 Concurrent Screens)
                _buildMultiViewButton(),
              ],

              // TV Guide / EPG Timeline Switcher
              TvFocusable(
                onTap: () {
                  controller.stopInlinePlayer();
                  Get.toNamed(AppRoutes.tvGuide);
                },
                scale: 1.15,
                borderRadius: BorderRadius.circular(24),
                child: IconButton(
                  padding: const EdgeInsets.all(6.0),
                  constraints: const BoxConstraints(),
                  icon: Icon(
                    Icons.calendar_view_week_rounded,
                    size: 18.0,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  tooltip: 'EPG TV Guide',
                  onPressed: null,
                ),
              ),

              // Search Guide
              TvFocusable(
                onTap: () {
                  Get.toNamed(AppRoutes.guideSearch);
                },
                scale: 1.15,
                borderRadius: BorderRadius.circular(24),
                child: IconButton(
                  padding: const EdgeInsets.all(6.0),
                  constraints: const BoxConstraints(),
                  icon: Icon(
                    Icons.search_rounded,
                    size: 18.0,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  tooltip: 'Search Channels',
                  onPressed: null,
                ),
              ),

              if (isCompact) ...[
                // Overflow Menu for compact widths
                _buildMoreMenu(isList),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildSortMenu() {
    return Builder(
      builder: (context) {
        final colorScheme = Theme.of(context).colorScheme;
        return TvFocusable(
          onTap: () => _sortPopupKey.currentState?.showButtonMenu(),
          scale: 1.15,
          borderRadius: BorderRadius.circular(24),
          child: PopupMenuButton<String>(
            key: _sortPopupKey,
            padding: const EdgeInsets.all(6.0),
            constraints: const BoxConstraints(),
            icon: Icon(Icons.sort_rounded, size: 18.0, color: colorScheme.onSurface),
            tooltip: 'Sort Channels',
            color: colorScheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: AppRadius.medium,
              side: BorderSide(color: colorScheme.outline.withValues(alpha: 0.15)),
            ),
            initialValue: controller.selectedSort.value,
            onSelected: (val) => controller.setSort(val),
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'alphabetical',
                child: Text('A - Z (Alphabetical)'),
              ),
              const PopupMenuItem(
                value: 'recentlyAdded',
                child: Text('Recently Added'),
              ),
              const PopupMenuItem(
                value: 'provider',
                child: Text('By Source / Provider'),
              ),
              const PopupMenuItem(value: 'country', child: Text('By Country')),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMultiViewButton() {
    return Builder(
      builder: (context) {
        final colorScheme = Theme.of(context).colorScheme;
        return TvFocusable(
          onTap: () async {
            final activeChannel =
                controller.activePlayingChannel.value ??
                controller.featuredChannel.value;
            await showMultiViewLayoutDialog(
              context,
              onSelect: (mode) {
                controller.stopInlinePlayer();
                Get.toNamed(
                  AppRoutes.multiView,
                  arguments: {
                    'layoutMode': mode,
                    'channel': activeChannel,
                  },
                );
              },
            );
          },
          scale: 1.15,
          borderRadius: BorderRadius.circular(24),
          child: IconButton(
            padding: const EdgeInsets.all(6.0),
            constraints: const BoxConstraints(),
            icon: Icon(Icons.grid_view_rounded, size: 18.0, color: colorScheme.onSurface),
            tooltip: 'Multi-View (Multi-Screen)',
            onPressed: null,
          ),
        );
      },
    );
  }

  Widget _buildMoreMenu(bool isList) {
    return Builder(
      builder: (context) {
        final colorScheme = Theme.of(context).colorScheme;
        return TvFocusable(
          onTap: () => _morePopupKey.currentState?.showButtonMenu(),
          scale: 1.15,
          borderRadius: BorderRadius.circular(24),
          child: PopupMenuButton<String>(
            key: _morePopupKey,
            padding: const EdgeInsets.all(6.0),
            constraints: const BoxConstraints(),
            icon: Icon(
              Icons.more_vert_rounded,
              size: 18.0,
              color: colorScheme.onSurface,
            ),
            tooltip: 'More Options',
            color: colorScheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: AppRadius.medium,
              side: BorderSide(color: colorScheme.outline.withValues(alpha: 0.15)),
            ),
            onSelected: (val) async {
              if (val == 'toggle_view') {
                controller.setView(isList ? 'grid' : 'list');
              } else if (val == 'multi_view') {
                final activeChannel =
                    controller.activePlayingChannel.value ??
                    controller.featuredChannel.value;
                await showMultiViewLayoutDialog(
                  context,
                  onSelect: (mode) {
                    controller.stopInlinePlayer();
                    Get.toNamed(
                      AppRoutes.multiView,
                      arguments: {
                        'layoutMode': mode,
                        'channel': activeChannel,
                      },
                    );
                  },
                );
              } else if (val.startsWith('sort_')) {
                controller.setSort(val.replaceFirst('sort_', ''));
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'toggle_view',
                child: Row(
                  children: [
                    Icon(
                      isList ? Icons.grid_view_rounded : Icons.view_agenda_rounded,
                      size: 18,
                      color: colorScheme.primary,
                    ),
                    AppSpacing.widthSM,
                    Text(isList ? 'Switch to Grid View' : 'Switch to List View'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'multi_view',
                child: Row(
                  children: [
                    Icon(
                      Icons.grid_view_rounded,
                      size: 18,
                      color: colorScheme.primary,
                    ),
                    AppSpacing.widthSM,
                    const Text('Multi-View'),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              PopupMenuItem(
                enabled: false,
                child: Text(
                  'SORT BY',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              PopupMenuItem(
                value: 'sort_alphabetical',
                child: Row(
                  children: [
                    Icon(
                      controller.selectedSort.value == 'alphabetical'
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                      size: 16,
                      color: controller.selectedSort.value == 'alphabetical'
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                    AppSpacing.widthSM,
                    const Text('A - Z (Alphabetical)'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'sort_recentlyAdded',
                child: Row(
                  children: [
                    Icon(
                      controller.selectedSort.value == 'recentlyAdded'
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                      size: 16,
                      color: controller.selectedSort.value == 'recentlyAdded'
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                    AppSpacing.widthSM,
                    const Text('Recently Added'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'sort_provider',
                child: Row(
                  children: [
                    Icon(
                      controller.selectedSort.value == 'provider'
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                      size: 16,
                      color: controller.selectedSort.value == 'provider'
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                    AppSpacing.widthSM,
                    const Text('By Provider'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'sort_country',
                child: Row(
                  children: [
                    Icon(
                      controller.selectedSort.value == 'country'
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                      size: 16,
                      color: controller.selectedSort.value == 'country'
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                    AppSpacing.widthSM,
                    const Text('By Country'),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _clearFilters() {
    controller.setSearchQuery('');
    controller.setCategory('All Channels');
    controller.setProvider('');
    controller.setLanguage('');
    controller.setCountry('');
    controller.setResolution('');
    controller.setFavoritesOnly(false);
    controller.setRecentlyAdded(false);
  }
}
