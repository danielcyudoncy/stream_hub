import 'dart:async';
import 'dart:io';
import 'package:floating/floating.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:stream_hub/core/iptv/models/player_negotiation.dart';
import 'package:stream_hub/core/media/enums/playback_state.dart';
import 'package:stream_hub/core/media/player/pip_floating_capable.dart';
import 'package:stream_hub/core/theme/app_colors.dart';
import 'package:stream_hub/core/theme/app_radius.dart';
import 'package:stream_hub/core/theme/app_spacing.dart';
import 'package:stream_hub/core/theme/app_typography.dart';
import 'package:stream_hub/core/utils/responsive_helper.dart';
import 'package:stream_hub/data/models/free_tv_channel.dart';
import 'package:stream_hub/modules/free_live_tv/controllers/free_live_tv_controller.dart';
import 'package:stream_hub/modules/free_live_tv/widgets/free_tv_category_bar.dart';
import 'package:stream_hub/modules/free_live_tv/widgets/free_tv_channel_card.dart';
import 'package:stream_hub/modules/free_live_tv/widgets/free_tv_embedded_player.dart';
import 'package:stream_hub/modules/free_live_tv/widgets/free_tv_skeleton.dart';
import 'package:stream_hub/modules/free_live_tv/widgets/free_tv_slot_counter_bar.dart';
import 'package:stream_hub/shared/widgets/app_scaffold.dart';
import 'package:stream_hub/shared/widgets/empty_library.dart';
import 'package:stream_hub/shared/widgets/error_view.dart';
import 'package:stream_hub/shared/widgets/keep_screen_on.dart';
import 'package:stream_hub/shared/widgets/tv_focusable.dart';

class FreeLiveTvPage extends StatefulWidget {
  const FreeLiveTvPage({super.key});

  @override
  State<FreeLiveTvPage> createState() => _FreeLiveTvPageState();
}

class _FreeLiveTvPageState extends State<FreeLiveTvPage> {
  FreeLiveTvController get controller => Get.find<FreeLiveTvController>();

  Floating? _floating;
  StreamSubscription<PlaybackState>? _stateSub;
  StreamSubscription<PlaybackEngineKind>? _engineKindSub;
  Worker? _activeChannelWorker;
  Worker? _scrollWorker;
  final ScrollController _scrollController = ScrollController();

  static bool get _isPiPSupported => Platform.isAndroid;

  final GlobalKey<PopupMenuButtonState<String>> _sortPopupKey =
      GlobalKey<PopupMenuButtonState<String>>();
  final GlobalKey<PopupMenuButtonState<String>> _countryPopupKey =
      GlobalKey<PopupMenuButtonState<String>>();
  final GlobalKey<PopupMenuButtonState<String>> _tvCountryPopupKey =
      GlobalKey<PopupMenuButtonState<String>>();
  final GlobalKey<FreeTvEmbeddedPlayerState> _embeddedPlayerKey =
      GlobalKey<FreeTvEmbeddedPlayerState>();
  final FocusNode _refreshFocusNode = FocusNode(debugLabel: 'FreeTv_Refresh');
  final FocusNode _watchChannelFocusNode =
      FocusNode(debugLabel: 'FreeTv_WatchChannel');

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
      final index =
          controller.filteredChannels.indexWhere((c) => c.id == channelId);
      if (index < 0) return;

      final isTV = ResponsiveHelper.isTV(context);
      final isDesktop = ResponsiveHelper.isDesktop(context);
      final isTablet = ResponsiveHelper.isTablet(context);
      final crossAxisCount =
          isTV ? 5 : (isDesktop ? 4 : (isTablet ? 3 : 2));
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
    _scrollWorker?.dispose();
    _scrollController.dispose();
    _disableAutoPiP();
    _stateSub?.cancel();
    _engineKindSub?.cancel();
    _activeChannelWorker?.dispose();
    if (Get.isRegistered<FreeLiveTvController>()) {
      Get.find<FreeLiveTvController>().stopInlinePlayer();
    }
    _refreshFocusNode.dispose();
    _watchChannelFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isTV = ResponsiveHelper.isTV(context);
    final isDesktop = ResponsiveHelper.isDesktop(context);
    final isTablet = ResponsiveHelper.isTablet(context);
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    final crossAxisCount =
        isTV ? 5 : (isDesktop ? 4 : (isTablet ? 3 : 2));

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

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!controller.isLoading.value) {
        controller.handleNavigationArguments();
      }
    });

    final mainScaffold = Obx(() {
      final isList = controller.selectedView.value == 'list';

      if (controller.isLoading.value) {
        return AppScaffold(
          title: 'Free Live TV',
          showAppBar: false,
          resizeToAvoidBottomInset: false,
          body: Column(
            children: [
              _buildTopAppBar(context, isList),
              const Expanded(child: FreeTvSkeleton()),
            ],
          ),
        );
      }

      final filtered = controller.filteredChannels;
      final query = controller.searchQuery.value;
      final favoritesOnly = controller.showFavoritesOnly.value;
      final selectedCat = controller.selectedCategory.value;
      final selectedCountry = controller.selectedCountry.value;

      // Fullscreen Intentional Mode
      if (controller.isFullscreenMode.value) {
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            controller.exitFullscreen();
          },
          child: AppScaffold(
            title: 'Free Live TV',
            showAppBar: false,
            showNavigation: false,
            body: Container(
              color: Colors.black,
              width: double.infinity,
              height: double.infinity,
              child: FreeTvEmbeddedPlayer(
                key: const ValueKey('free_live_tv_player_fullscreen'),
                controller: controller,
                isFullscreen: true,
              ),
            ),
          ),
        );
      }

      // TV / Large-Screen View: Mirrors the Live TV Guide design with a
      // prominent 16:9 mini-player on the right of a top showcase.
      final isLargeScreen =
          isTV || (isDesktop && MediaQuery.sizeOf(context).width >= 1024);
      if (isLargeScreen) {
        return _buildTVLayout(
          context,
          filtered,
          isList,
          crossAxisCount,
          favoritesOnly,
          selectedCountry,
          selectedCat,
          query,
        );
      }

      // Landscape 2-Pane Side-by-Side View
      if (isLandscape && !isLargeScreen) {
        return AppScaffold(
          title: 'Free Live TV',
          showAppBar: false,
          resizeToAvoidBottomInset: false,
          body: LayoutBuilder(
            builder: (context, constraints) {
              return Row(
                children: [
                  // Left Pane: Embedded Player + Category Bar
                  SizedBox(
                    width: constraints.maxWidth * 0.44,
                    child: Column(
                      children: [
                        _buildTopAppBar(context, isList),
                    Expanded(
                      child: FreeTvEmbeddedPlayer(
                        key: const ValueKey('free_live_tv_player_landscape'),
                        controller: controller,
                        isFullscreen: false,
                        autofocus: false,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 2.0, bottom: 2.0),
                      child: FreeTvCategoryBar(
                        categories: controller.categories,
                        portalCategories: controller.portalCategories,
                        selectedCategory: controller.selectedCategory.value,
                        countries: controller.countries,
                        selectedCountry: controller.selectedCountry.value,
                        regions: controller.regions,
                        selectedRegion: controller.selectedRegion.value,
                        showFavoritesOnly: controller.showFavoritesOnly.value,
                        favoritesCount: controller.favorites.length,
                        showWorkingOnly: controller.showWorkingOnly.value,
                        workingCount: controller.workingCount.value,
                        isCheckingWorking:
                            controller.isCheckingWorking.value,
                        onCategorySelected: controller.setCategory,
                        onCountrySelected: controller.setCountry,
                        onRegionSelected: controller.setRegion,
                        onFavoritesToggle: controller.setFavoritesOnly,
                        onWorkingToggle: controller.setWorkingOnly,
                      ),
                    ),
                  ],
                ),
              ),

              // Divider
              Container(
                width: 1.0,
                color: Colors.white.withValues(alpha: 0.08),
              ),

              // Right Pane: Channel Grid / List
              Expanded(
                child: Column(
                  children: [
                    FreeTvSlotCounterBar(
                      slotService: controller.slotService,
                      allChannels: controller.channels,
                      onChannelSelected: (ch) =>
                          controller.onChannelTapped(context, ch),
                    ),
                    _buildHeaderSummaryRow(
                      favoritesOnly,
                      selectedCountry,
                      selectedCat,
                      filtered.length,
                    ),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: controller.refresh,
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
    );
  }

      // Default Portrait View: Sticky Player + Category Bar + Scrollable Channels
      return AppScaffold(
        title: 'Free Live TV',
        showAppBar: false,
        resizeToAvoidBottomInset: false,
        body: Column(
          children: [
            // 1. Top App Bar
            _buildTopAppBar(context, isList),

            // 2. Embedded Player / Hero
            FreeTvEmbeddedPlayer(
              key: const ValueKey('free_live_tv_player_portrait'),
              controller: controller,
              isFullscreen: false,
              autofocus: false,
            ),

            // 3. 10 Free Channel Pass Counter
            FreeTvSlotCounterBar(
              slotService: controller.slotService,
              allChannels: controller.channels,
              onChannelSelected: (ch) =>
                  controller.onChannelTapped(context, ch),
            ),

            // 4. Category & Country Bar
            Padding(
              padding: const EdgeInsets.only(top: 2.0, bottom: 2.0),
              child: FreeTvCategoryBar(
                categories: controller.categories,
                portalCategories: controller.portalCategories,
                selectedCategory: controller.selectedCategory.value,
                countries: controller.countries,
                selectedCountry: controller.selectedCountry.value,
                regions: controller.regions,
                selectedRegion: controller.selectedRegion.value,
                showFavoritesOnly: controller.showFavoritesOnly.value,
                favoritesCount: controller.favorites.length,
                showWorkingOnly: controller.showWorkingOnly.value,
                workingCount: controller.workingCount.value,
                isCheckingWorking: controller.isCheckingWorking.value,
                onCategorySelected: controller.setCategory,
                onCountrySelected: controller.setCountry,
                onRegionSelected: controller.setRegion,
                onFavoritesToggle: controller.setFavoritesOnly,
                onWorkingToggle: controller.setWorkingOnly,
              ),
            ),

          // 4. Header Summary Row
          _buildHeaderSummaryRow(
              favoritesOnly,
              selectedCountry,
              selectedCat,
              filtered.length,
            ),

            const SizedBox(height: 2.0),

            // 5. Channel List / Grid
            Expanded(
              child: RefreshIndicator(
                onRefresh: controller.refresh,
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

  Widget _buildTVLayout(
    BuildContext context,
    List<FreeTvChannel> filtered,
    bool isList,
    int crossAxisCount,
    bool favoritesOnly,
    String selectedCountry,
    String selectedCat,
    String query,
  ) {
    return AppScaffold(
      title: 'Free Live TV',
      showAppBar: false,
      body: FocusTraversalGroup(
        policy: ReadingOrderTraversalPolicy(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Pinned Top Showcase: Merged Header/Channel Card + 16:9 Mini-Player
            //    Always visible so selecting any channel gives immediate video feedback.
            Container(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: Colors.white.withValues(alpha: 0.06),
                    width: 1.0,
                  ),
                ),
              ),
              child: _buildTopShowcase(context),
            ),

            // 2. Scrollable region below the pinned showcase (VIP bar -> categories -> grid)
            Expanded(
              child: RefreshIndicator(
                onRefresh: controller.refresh,
                child: CustomScrollView(
                  controller: _scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    // Compact 10 Free Channel Pass / VIP Counter Strip
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(
                          left: AppSpacing.xl,
                          right: AppSpacing.xl,
                          top: AppSpacing.xxs,
                        ),
                        child: FreeTvSlotCounterBar(
                          slotService: controller.slotService,
                          allChannels: controller.channels,
                          compact: true,
                          onChannelSelected: (ch) =>
                              controller.onChannelTapped(context, ch),
                        ),
                      ),
                    ),

                    // 3. Full-Width Category Rail (no duplicate vertical padding)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xl,
                        ),
                        child: FreeTvCategoryBar(
                          categories: controller.categories,
                          portalCategories: controller.portalCategories,
                          selectedCategory: controller.selectedCategory.value,
                          countries: controller.countries,
                          selectedCountry: controller.selectedCountry.value,
                          regions: controller.regions,
                          selectedRegion: controller.selectedRegion.value,
                          showFavoritesOnly: controller.showFavoritesOnly.value,
                          favoritesCount: controller.favorites.length,
                          showWorkingOnly: controller.showWorkingOnly.value,
                          workingCount: controller.workingCount.value,
                          isCheckingWorking:
                              controller.isCheckingWorking.value,
                          onCategorySelected: controller.setCategory,
                          onCountrySelected: controller.setCountry,
                          onRegionSelected: controller.setRegion,
                          onFavoritesToggle: controller.setFavoritesOnly,
                          onWorkingToggle: controller.setWorkingOnly,
                        ),
                      ),
                    ),

                    // 4. Header Summary Row ("All Categories" + count)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xl,
                        ),
                        child: _buildHeaderSummaryRow(
                          favoritesOnly,
                          selectedCountry,
                          selectedCat,
                          filtered.length,
                        ),
                      ),
                    ),

                    const SliverToBoxAdapter(
                      child: SizedBox(height: 2.0),
                    ),

                    // 5. Channel Catalog Grid / List
                    _buildChannelSliver(
                      filtered,
                      isList,
                      true,
                      crossAxisCount,
                      query,
                      favoritesOnly,
                    ),
                  ],
                ),
              ),
            ),

            // 6. TV Remote D-Pad Navigation Legend Bar
            _buildRemoteLegendBar(),
          ],
        ),
      ),
    );
  }

  Widget _buildTopShowcase(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.sm,
        AppSpacing.xl,
        AppSpacing.xs,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final playerWidth =
              (constraints.maxWidth * 0.42).clamp(280.0, 440.0);
          final playerHeight = playerWidth * (9.0 / 16.0);
          final isCompactShowcase = playerHeight < 215.0;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Left Pane: Header + Active Channel Information Showcase
              Expanded(
                child: SizedBox(
                  height: playerHeight,
                  child: _buildShowcaseInfo(
                    context,
                    isCompact: isCompactShowcase,
                  ),
                ),
              ),

              AppSpacing.widthLG,

              // Right Pane: Prominent 16:9 Live Mini-Player
              Container(
                width: playerWidth,
                height: playerHeight,
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.35),
                    width: 2.0,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primary.withValues(alpha: 0.2),
                      blurRadius: 20,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: FreeTvEmbeddedPlayer(
                    key: _embeddedPlayerKey,
                    controller: controller,
                    isFullscreen: false,
                    autofocus: false,
                    onMoveLeft: () => _refreshFocusNode.requestFocus(),
                    onMoveDown: () {
                      FocusScope.of(context)
                          .focusInDirection(TraversalDirection.down);
                    },
                    onMoveUp: () => _refreshFocusNode.requestFocus(),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildShowcaseInfo(BuildContext context, {bool isCompact = true}) {
    final titleFontSize = isCompact ? 18.0 : 24.0;
    final badgeFontSize = isCompact ? 9.5 : 11.0;
    final actionIconSize = isCompact ? 18.0 : 22.0;
    final viewIconSize = isCompact ? 14.0 : 16.0;
    final viewFontSize = isCompact ? 11.0 : 12.5;
    final actionPad = isCompact ? 6.0 : 7.0;

    return Obx(() {
      final active = controller.activePlayingChannel.value ??
          controller.featuredChannel.value ??
          (controller.filteredChannels.isNotEmpty
              ? controller.filteredChannels.first
              : null);
      final isList = controller.selectedView.value == 'list';
      final featured = controller.featuredChannel.value;

      return Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: Theme.of(context)
              .colorScheme
              .surfaceContainerHighest
              .withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: Theme.of(context)
                .colorScheme
                .outline
                .withValues(alpha: 0.12),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 1. Compact Header Strip: Title, "FREE" Badge, View Toggle, Country, Search, Refresh
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Free Live TV',
                          style: AppTypography.getDisplay(
                            color: AppColors.primary,
                          ).copyWith(
                            fontWeight: FontWeight.bold,
                            fontSize: titleFontSize,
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
                        const SizedBox(width: 8),
                        Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: isCompact ? 7 : 9,
                            vertical: isCompact ? 2 : 3,
                          ),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest
                                .withValues(alpha: 0.8),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: Theme.of(context)
                                  .colorScheme
                                  .outline
                                  .withValues(alpha: 0.12),
                            ),
                          ),
                          child: Text(
                            'FREE',
                            style: AppTypography.getLabel(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ).copyWith(fontSize: badgeFontSize),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TvFocusable(
                        onTap: () =>
                            controller.setView(isList ? 'grid' : 'list'),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: isCompact ? 9 : 12,
                            vertical: isCompact ? 4 : 6,
                          ),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest
                                .withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Theme.of(context)
                                  .colorScheme
                                  .outline
                                  .withValues(alpha: 0.15),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                isList
                                    ? Icons.grid_view_rounded
                                    : Icons.view_agenda_rounded,
                                size: viewIconSize,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                isList ? 'Grid View' : 'List View',
                                style: TextStyle(
                                  color:
                                      Theme.of(context).colorScheme.onSurface,
                                  fontSize: viewFontSize,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      SizedBox(width: isCompact ? 2 : 6),
                      _buildCountryFilterMenu(
                        context,
                        _tvCountryPopupKey,
                        iconColor:
                            Theme.of(context).colorScheme.onSurfaceVariant,
                        iconSize: actionIconSize,
                      ),
                      TvFocusable(
                        onTap: () => _showSearchDialog(context),
                        scale: 1.15,
                        borderRadius: BorderRadius.circular(24),
                        child: IconButton(
                          padding: EdgeInsets.all(actionPad),
                          constraints: const BoxConstraints(),
                          icon: Icon(Icons.search, size: actionIconSize),
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          onPressed: null,
                        ),
                      ),
                      TvFocusable(
                        focusNode: _refreshFocusNode,
                        onKeyEvent: (node, event) {
                          if (event is KeyDownEvent &&
                              event.logicalKey ==
                                  LogicalKeyboardKey.arrowRight) {
                            final playerState = _embeddedPlayerKey.currentState;
                            if (playerState != null) {
                              playerState.focusPlayer();
                              return KeyEventResult.handled;
                            }
                          }
                          return KeyEventResult.ignored;
                        },
                        onTap: controller.refresh,
                        scale: 1.15,
                        borderRadius: BorderRadius.circular(24),
                        child: IconButton(
                          padding: EdgeInsets.all(actionPad),
                          constraints: const BoxConstraints(),
                          icon: Icon(Icons.refresh, size: actionIconSize),
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          onPressed: null,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),

            Padding(
              padding: EdgeInsets.symmetric(vertical: isCompact ? 8 : 10),
              child: Divider(
                height: 1,
                thickness: 1,
                color: Theme.of(context)
                    .colorScheme
                    .outline
                    .withValues(alpha: 0.10),
              ),
            ),

            // 2. Active Playing / Focused Channel Showcase Body
            Expanded(
              child: active != null
                  ? _buildChannelShowcase(active, isCompact: isCompact)
                  : _buildFreeShowcase(featured),
            ),
          ],
        ),
      );
    });
  }

  Widget _buildChannelShowcase(FreeTvChannel channel, {bool isCompact = true}) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final logoBoxSize = isCompact ? 48.0 : 68.0;
    final logoImgSize = isCompact ? 34.0 : 48.0;
    final nameFontSize = isCompact ? 19.0 : 24.0;
    final subtitleFontSize = isCompact ? 12.5 : 14.5;
    final metaIconSize = isCompact ? 14.0 : 16.0;
    final metaFontSize = isCompact ? 12.0 : 13.5;
    final categoryName = channel.categories.isNotEmpty
        ? channel.categories.first
        : 'Free TV';
    final subtitle = channel.country.isNotEmpty
        ? '$categoryName • ${channel.country}'
        : categoryName;
    final streamCount = channel.resolvedStreamUrls.length;
    final metaText = channel.network != null && channel.network!.isNotEmpty
        ? channel.network!
        : (channel.country.isNotEmpty
            ? '${channel.country} • Public Free Stream'
            : 'Public Free Stream');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Top: Channel Identity Row
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: logoBoxSize,
              height: logoBoxSize,
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainer,
                borderRadius: BorderRadius.circular(isCompact ? 10 : 12),
                border: Border.all(
                  color: colorScheme.outline.withValues(alpha: 0.16),
                ),
              ),
              child: Center(
                child: (channel.logo != null && channel.logo!.isNotEmpty)
                    ? Image.network(
                        channel.logo!,
                        width: logoImgSize,
                        height: logoImgSize,
                        errorBuilder: (_, _, _) =>
                            Icon(Icons.tv, color: colorScheme.onSurface),
                      )
                    : Text(
                        channel.name.isNotEmpty
                            ? channel.name.substring(0, 1).toUpperCase()
                            : 'TV',
                        style: AppTypography.getTitle(
                          color: colorScheme.primary,
                        ),
                      ),
              ),
            ),
            SizedBox(width: isCompact ? AppSpacing.sm : AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          channel.name,
                          style: AppTypography.getHeadline(
                            color: colorScheme.onSurface,
                          ).copyWith(
                            fontWeight: FontWeight.bold,
                            fontSize: nameFontSize,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: isCompact ? 6 : 8,
                          vertical: isCompact ? 2 : 3,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer.withValues(
                            alpha: 0.4,
                          ),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: colorScheme.primary.withValues(alpha: 0.5),
                          ),
                        ),
                        child: Text(
                          channel.qualityTier == FreeTvQualityTier.recommended
                              ? 'RECOMMENDED'
                              : 'HD',
                          style: TextStyle(
                            color: colorScheme.primary,
                            fontSize: isCompact ? 9.5 : 11.0,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: isCompact ? 3 : 4),
                  Text(
                    subtitle,
                    style: AppTypography.getLabel(
                      color: colorScheme.onSurfaceVariant,
                    ).copyWith(fontSize: subtitleFontSize),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),

        const Spacer(),

        // Middle: Balanced Source / Stream Metadata Row
        Row(
          children: [
            Icon(
              Icons.public_rounded,
              size: metaIconSize,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                metaText,
                style: AppTypography.getBody(
                  color: colorScheme.onSurfaceVariant,
                ).copyWith(fontSize: metaFontSize),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (streamCount > 1)
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: isCompact ? 8 : 10,
                  vertical: isCompact ? 2 : 3,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.7,
                  ),
                  borderRadius: AppRadius.pill,
                  border: Border.all(
                    color: colorScheme.outline.withValues(alpha: 0.14),
                  ),
                ),
                child: Text(
                  '$streamCount streams',
                  style: TextStyle(
                    color: colorScheme.onSurfaceVariant,
                    fontSize: isCompact ? 10.5 : 12.0,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),

        const Spacer(),

        // Bottom: Status Pill & Primary Action
        Row(
          children: [
            if (channel.isWorking == true)
              _showcaseChip(
                Icons.check_circle_rounded,
                'WORKING',
                Colors.greenAccent,
              ),
            if (channel.isWorking == false)
              _showcaseChip(
                Icons.cancel_rounded,
                'OFFLINE',
                AppColors.error,
              ),
            const Spacer(),
            TvFocusable(
              focusNode: _watchChannelFocusNode,
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.arrowRight) {
                  final playerState = _embeddedPlayerKey.currentState;
                  if (playerState != null) {
                    playerState.focusPlayer();
                    return KeyEventResult.handled;
                  }
                }
                return KeyEventResult.ignored;
              },
              onTap: () {
                if (controller.activePlayingChannel.value?.id == channel.id) {
                  controller.enterFullscreen();
                } else {
                  controller.onChannelTapped(context, channel);
                }
              },
              borderRadius: AppRadius.pill,
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: isCompact ? AppSpacing.md : 18,
                  vertical: isCompact ? 6 : 8,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: AppRadius.pill,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.play_arrow_rounded,
                      size: isCompact ? 17 : 19,
                      color: Colors.black,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'Watch Channel',
                      style: TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.bold,
                        fontSize: isCompact ? 12.5 : 13.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _showcaseChip(IconData icon, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: AppRadius.pill,
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 9.5,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFreeShowcase(FreeTvChannel? featured) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            const Icon(Icons.tv_rounded, color: AppColors.primary, size: 28),
            AppSpacing.widthMD,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Free Live TV',
                    style: AppTypography.getTitle(
                      color: Theme.of(context).colorScheme.onSurface,
                    ).copyWith(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Thousands of free global channels. No provider required.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 11.5,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
        if (featured != null) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  featured.name,
                  style: AppTypography.getHeadline(
                    color: Theme.of(context).colorScheme.onSurface,
                  ).copyWith(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 12),
              TvFocusable(
                onKeyEvent: (node, event) {
                  if (event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.arrowRight) {
                    final playerState = _embeddedPlayerKey.currentState;
                    if (playerState != null) {
                      playerState.focusPlayer();
                      return KeyEventResult.handled;
                    }
                  }
                  return KeyEventResult.ignored;
                },
                onTap: () => controller.onChannelTapped(context, featured),
                borderRadius: AppRadius.pill,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primary,
                    borderRadius: AppRadius.pill,
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.play_arrow_rounded, size: 16, color: Colors.black),
                      SizedBox(width: 4),
                      Text(
                        'Watch Featured',
                        style: TextStyle(
                          color: Colors.black,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildRemoteLegendBar() {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xl,
        vertical: 8,
      ),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _legendItem(Icons.play_circle_fill, 'OK: Play Fullscreen'),
            AppSpacing.widthLG,
            _legendItem(Icons.star_rounded, 'STAR: Favorite Channel'),
            AppSpacing.widthLG,
            _legendItem(Icons.swap_horiz, '◄ / ►: Categories & Filters'),
            AppSpacing.widthLG,
            _legendItem(Icons.grid_view_rounded, 'View: Toggle Grid / List'),
          ],
        ),
      ),
    );
  }

  Widget _legendItem(IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: AppColors.primary),
        const SizedBox(width: 5),
        Text(
          text,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  Widget _buildHeaderSummaryRow(
    bool favoritesOnly,
    String selectedCountry,
    String selectedCat,
    int count,
  ) {
    String title = selectedCat;
    if (favoritesOnly) {
      title = 'Favorite Channels';
    } else if (selectedCountry != 'All Countries') {
      title = '$selectedCountry • $selectedCat';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: 2.0,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: Colors.white,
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
              '$count',
              style: const TextStyle(
                color: AppColors.primary,
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChannelSliver(
    List<FreeTvChannel> filtered,
    bool isList,
    bool isTV,
    int crossAxisCount,
    String query,
    bool favoritesOnly,
  ) {
    if (filtered.isEmpty) {
      final hasLoadError = controller.errorMessage.value.isNotEmpty;
      if (hasLoadError && !query.isNotEmpty && !favoritesOnly) {
        return SliverFillRemaining(
          hasScrollBody: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 320),
            child: ErrorView(
              title: 'Unable to load Free Live TV',
              message: controller.errorMessage.value,
              onRetry: controller.refresh,
            ),
          ),
        );
      }

      return SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: EmptyLibrary(
              title: query.isNotEmpty
                  ? 'No Matching Free Channels'
                  : (favoritesOnly
                      ? 'No Favorite Channels'
                      : 'No Channels Found'),
              description: query.isNotEmpty
                  ? 'No free channels matched "$query". Try searching for another channel or category.'
                  : (favoritesOnly
                      ? 'You haven\'t added any free channels to your favorites yet. Tap the star to favorite any channel.'
                      : 'No channels match the selected country or category filter. Tap below to reset.'),
              actionLabel: 'Reset Filters',
              onAction: controller.clearFilters,
            ),
          ),
        ),
      );
    }

    if (isList) {
      return SliverPadding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xl + AppSpacing.md,
          vertical: 2.0,
        ),
        sliver: SliverList.builder(
          itemCount: filtered.length,
          itemBuilder: (context, index) {
            final item = filtered[index];
            return Obx(() {
              final isPlaying =
                  controller.activePlayingChannel.value?.id == item.id;
              return FreeTvChannelCard(
                channel: item,
                isList: true,
                isPlaying: isPlaying,
                slotService: controller.slotService,
                onTap: isPlaying
                    ? controller.enterFullscreen
                    : () => controller.onChannelTapped(context, item),
                onFavorite: () => controller.toggleFavorite(item),
              );
            });
          },
        ),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl + AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.xl + AppSpacing.md,
        AppSpacing.md,
      ),
      sliver: SliverGrid.builder(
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
            return FreeTvChannelCard(
              channel: item,
              isList: false,
              isPlaying: isPlaying,
              slotService: controller.slotService,
              onTap: isPlaying
                  ? controller.enterFullscreen
                  : () => controller.onChannelTapped(context, item),
              onFavorite: () => controller.toggleFavorite(item),
            );
          });
        },
      ),
    );
  }

  Widget _buildChannelListView(
    List<FreeTvChannel> filtered,
    bool isList,
    bool isTV,
    int crossAxisCount,
    String query,
    bool favoritesOnly,
  ) {
    if (filtered.isEmpty) {
      final hasLoadError = controller.errorMessage.value.isNotEmpty;
      if (hasLoadError && !query.isNotEmpty && !favoritesOnly) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 320),
            child: ErrorView(
              title: 'Unable to load Free Live TV',
              message: controller.errorMessage.value,
              onRetry: controller.refresh,
            ),
          ),
        );
      }

      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: EmptyLibrary(
              title: query.isNotEmpty
                  ? 'No Matching Free Channels'
                  : (favoritesOnly
                      ? 'No Favorite Channels'
                      : 'No Channels Found'),
              description: query.isNotEmpty
                  ? 'No free channels matched "$query". Try searching for another channel or category.'
                  : (favoritesOnly
                      ? 'You haven\'t added any free channels to your favorites yet. Tap the star to favorite any channel.'
                      : 'No channels match the selected country or category filter. Tap below to reset.'),
              actionLabel: 'Reset Filters',
              onAction: controller.clearFilters,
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
            return FreeTvChannelCard(
              channel: item,
              isList: true,
              isPlaying: isPlaying,
              slotService: controller.slotService,
              onTap: isPlaying
                  ? controller.enterFullscreen
                  : () => controller.onChannelTapped(context, item),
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
          return FreeTvChannelCard(
            channel: item,
            isList: false,
            isPlaying: isPlaying,
            slotService: controller.slotService,
            onTap: isPlaying
                ? controller.enterFullscreen
                : () => controller.onChannelTapped(context, item),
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
        color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.1),
            width: 1.0,
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Free Live TV',
                  style: AppTypography.getDisplay(
                    color: Theme.of(context).colorScheme.primary,
                  ).copyWith(
                    fontWeight: FontWeight.bold,
                    fontSize: 19.0,
                    shadows: [
                      BoxShadow(
                        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.4),
                        blurRadius: 8.0,
                      )
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  controller.isLoading.value
                      ? 'Loading channels...'
                      : '${controller.channels.length} Public Free Channels',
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

          // Country Filter Menu
          _buildCountryFilterMenu(context, _countryPopupKey),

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
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.onSurface,
              tooltip: isList ? 'Switch to Grid View' : 'Switch to List View',
              onPressed: null,
            ),
          ),

          // Sort Menu
          TvFocusable(
            onTap: () => _sortPopupKey.currentState?.showButtonMenu(),
            scale: 1.15,
            borderRadius: BorderRadius.circular(24),
            child: PopupMenuButton<String>(
              key: _sortPopupKey,
              padding: const EdgeInsets.all(6.0),
              constraints: const BoxConstraints(),
              icon: Icon(
                Icons.sort_rounded,
                size: 18.0,
                color: Theme.of(context).colorScheme.onSurface,
              ),
              tooltip: 'Sort Channels',
              color: Theme.of(context).colorScheme.surface,
              shape: RoundedRectangleBorder(
                borderRadius: AppRadius.medium,
                side: BorderSide(
                  color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.15),
                ),
              ),
              initialValue: controller.selectedSort.value,
              onSelected: controller.setSort,
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'alphabetical',
                  child: Text('A - Z (Alphabetical)'),
                ),
                const PopupMenuItem(
                  value: 'country',
                  child: Text('By Country'),
                ),
                const PopupMenuItem(
                  value: 'category',
                  child: Text('By Category'),
                ),
              ],
            ),
          ),

          // Search Button (Opens in-place search dialog / field)
          TvFocusable(
            onTap: () => _showSearchDialog(context),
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
              tooltip: 'Search Free Channels',
              onPressed: null,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCountryFilterMenu(
    BuildContext context,
    GlobalKey<PopupMenuButtonState<String>> key, {
    Color? iconColor,
    double iconSize = 18.0,
  }) {
    final isFiltered = controller.selectedCountry.value != 'All Countries';
    return TvFocusable(
      onTap: () => key.currentState?.showButtonMenu(),
      scale: 1.15,
      borderRadius: BorderRadius.circular(24),
      child: PopupMenuButton<String>(
        key: key,
        padding: const EdgeInsets.all(6.0),
        constraints: const BoxConstraints(maxHeight: 400),
        icon: Icon(
          Icons.public_rounded,
          size: iconSize,
          color: isFiltered
              ? Theme.of(context).colorScheme.primary
              : (iconColor ?? Theme.of(context).colorScheme.onSurface),
        ),
        tooltip: 'Filter by Country',
        color: Theme.of(context).colorScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.medium,
          side: BorderSide(
            color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.15),
          ),
        ),
        initialValue: controller.selectedCountry.value,
        onSelected: controller.setCountry,
        itemBuilder: (context) => controller.countries.map(
          (country) {
            final flag = controller.countryFlag(country);
            final label = flag.isNotEmpty ? '$flag  $country' : country;
            final isSelected = country == controller.selectedCountry.value;
            return PopupMenuItem(
              value: country,
              child: Text(
                label,
                style: TextStyle(
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  color: isSelected
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.onSurface,
                ),
              ),
            );
          },
        ).toList(),
      ),
    );
  }

  void _showSearchDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Theme.of(context).colorScheme.surface,
        title: const Text('Search Free Channels'),
        content: TextField(
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'e.g. News, Sports, Nigeria, BBC...',
            prefixIcon: Icon(Icons.search_rounded),
          ),
          onChanged: controller.setSearchQuery,
        ),
        actions: [
          TextButton(
            onPressed: () {
              controller.setSearchQuery('');
              Navigator.of(context).pop();
            },
            child: const Text('Clear'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}
