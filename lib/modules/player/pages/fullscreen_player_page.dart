import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:floating/floating.dart';
import 'package:stream_hub/core/media/enums/playback_speed.dart';
import 'package:stream_hub/core/media/enums/playback_state.dart';
import 'package:stream_hub/core/iptv/models/player_negotiation.dart';
import 'package:stream_hub/core/media/player/external_native_player_capable.dart';
import 'package:stream_hub/core/media/player/pip_floating_capable.dart';
import 'package:stream_hub/core/theme/app_icons.dart';
import 'package:stream_hub/core/theme/app_spacing.dart';
import 'package:stream_hub/core/theme/app_typography.dart';
import 'package:stream_hub/modules/player/controllers/player_controller.dart';
import 'package:stream_hub/modules/player/widgets/keyboard_shortcuts.dart';
import 'package:stream_hub/modules/player/widgets/player_controls.dart';
import 'package:stream_hub/modules/player/widgets/next_episode_overlay.dart';
import 'package:stream_hub/modules/player/widgets/skip_intro_button.dart';
import 'package:stream_hub/modules/player/widgets/player_touch_gesture_overlay.dart';
import 'package:stream_hub/shared/widgets/keep_screen_on.dart';
import 'package:stream_hub/shared/widgets/tv_focusable.dart';

class FullscreenPlayerPage extends StatefulWidget {
  const FullscreenPlayerPage({super.key});

  @override
  State<FullscreenPlayerPage> createState() => _FullscreenPlayerPageState();
}

class _FullscreenPlayerPageState extends State<FullscreenPlayerPage> {
  final PlayerController _controller = Get.find<PlayerController>();
  final GlobalKey<PlayerKeyboardShortcutsState> _shortcutsKey = GlobalKey();
  final GlobalKey _videoLayerKey = GlobalKey();
  Floating? _floating;
  StreamSubscription<PlaybackState>? _stateSub;
  StreamSubscription<PlaybackEngineKind>? _engineKindSub;
  bool _controlsVisible = true;
  Timer? _controlsTimer;

  /// PiP is only supported on Android via the `floating` package.
  static bool get _isPiPSupported => Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    if (_isPiPSupported) {
      _floating = Floating();
      _injectFloatingIntoAdapter();
    }
    _setupPlayer();
  }

  void _injectFloatingIntoAdapter() {
    final a = _controller.playbackController.engine.adapter;
    final f = _floating;
    if (a is PipFloatingCapable && f != null) {
      (a as PipFloatingCapable).setFloating(f);
    }
  }

  void _setupPlayer() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _stateSub = _controller.playbackController.engine.stateRx.listen((state) {
      if (state == PlaybackState.playing) {
        _autoHideControls();
        _enableAutoPiP();
      } else if (state == PlaybackState.stopped &&
          _controller.playbackController.engine.adapter
              is ExternalNativePlayerCapable) {
        _disableAutoPiP();
        _stateSub?.cancel();
        _stateSub = null;
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
          Get.back();
        }
      } else if (state == PlaybackState.paused ||
          state == PlaybackState.completed ||
          state == PlaybackState.error) {
        _disableAutoPiP();
      }
    });
    _engineKindSub = _controller.playbackController.engine.engineKindRx.stream
        .listen((_) {
      _injectFloatingIntoAdapter();
    });
    _autoHideControls();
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

  void _autoHideControls() {
    _controlsTimer?.cancel();
    _controlsTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _controlsVisible) {
        setState(() => _controlsVisible = false);
        _reclaimPlayerFocusAfterHide();
      }
    });
  }

  /// Returns focus to the player interaction root once the controls overlay
  /// has been removed from the tree. Without this, the focused control's node
  /// is disposed during auto-hide and primary focus falls to the route focus
  /// scope, which is outside the [PlayerKeyboardShortcuts] subtree — leaving
  /// ENTER/SPACE/media keys unanswered until the next D-pad press.
  void _reclaimPlayerFocusAfterHide() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _controlsVisible) return;
      _shortcutsKey.currentState?.reclaimFocus();
    });
  }

  @override
  void dispose() {
    _disableAutoPiP();
    _stateSub?.cancel();
    _engineKindSub?.cancel();
    _controlsTimer?.cancel();
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    super.dispose();
  }

  Widget _buildInteractivePlayer() {
    return PlayerKeyboardShortcuts(
      key: _shortcutsKey,
      onPlayPause: () {
        if (!_controlsVisible) {
          setState(() => _controlsVisible = true);
          _autoHideControls();
        } else {
          _controller.togglePlayPause();
        }
      },
      onStop: _handleBack,
      onSeekForward: () {
        final newPos = _controller.position + const Duration(seconds: 10);
        _controller.seek(newPos);
        if (!_controlsVisible) {
          setState(() => _controlsVisible = true);
          _autoHideControls();
        }
      },
      onSeekBackward: () {
        final newPos = _controller.position - const Duration(seconds: 10);
        _controller.seek(newPos);
        if (!_controlsVisible) {
          setState(() => _controlsVisible = true);
          _autoHideControls();
        }
      },
      onChannelUp: () => _controller.next(),
      onChannelDown: () => _controller.previous(),
      onReplay: () => _controller.replay(),
      onFullscreen: () => _handleBack(),
      onMute: () => _controller.setMuted(
        !_controller.playbackController.engine.adapter.isMuted,
      ),
      onSpeedChange: (_) {
        final speeds = PlaybackSpeed.values;
        final current = _controller.playbackController.engine.speedRx.value;
        final nextIndex = (speeds.indexOf(current) + 1) % speeds.length;
        _controller.setSpeed(speeds[nextIndex]);
      },
      onDpadPress: () {
        if (!_controlsVisible) {
          setState(() => _controlsVisible = true);
          _autoHideControls();
        }
      },
      child: PlayerTouchGestureOverlay(
        onTap: _toggleControls,
        // Volume is already adjusted via system volume inside
        // PlayerTouchGestureOverlay; don't double-scale software volume.
        controls: Stack(
          fit: StackFit.expand,
          children: [
            _buildStateOverlay(),
            _buildSkipIntroOverlay(),
            _buildNextEpisodeOverlay(),
            // Full-screen dimming scrim
            Positioned.fill(
              child: IgnorePointer(
                ignoring: true,
                child: AnimatedOpacity(
                  opacity: _controlsVisible ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeInOut,
                  child: const SizedBox.expand(
                    child: ColoredBox(
                      color: Colors.black45,
                    ),
                  ),
                ),
              ),
            ),
            // On-screen controls & top bar
            IgnorePointer(
              ignoring: !_controlsVisible,
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (_) {
                  if (_controlsVisible) {
                    _autoHideControls();
                  }
                },
                child: ExcludeFocus(
                  excluding: !_controlsVisible,
                  child: AnimatedOpacity(
                    opacity: _controlsVisible ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeInOut,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _buildControlsOverlay(context),
                        _buildTopBar(context),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        child: _buildVideoLayer(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isExternal =
        _controller.playbackController.engine.adapter
            is ExternalNativePlayerCapable;

    if (isExternal) {
      return PopScope(
        canPop: true,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) return;
          _stateSub?.cancel();
          _stateSub = null;
          _controlsTimer?.cancel();
        },
        child: const Scaffold(
          backgroundColor: Colors.black,
          body: SizedBox.shrink(),
        ),
      );
    }

    if (!_isPiPSupported) {
      return PopScope(
        canPop: true,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) return;
          _stateSub?.cancel();
          _stateSub = null;
          _controlsTimer?.cancel();
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: _buildInteractivePlayer(),
        ),
      );
    }

    return PiPSwitcher(
      floating: _floating!,
      childWhenEnabled: Scaffold(
        backgroundColor: Colors.black,
        body: _buildVideoLayer(),
      ),
      childWhenDisabled: PopScope(
        canPop: true,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) return;
          _stateSub?.cancel();
          _stateSub = null;
          _controlsTimer?.cancel();
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: _buildInteractivePlayer(),
        ),
      ),
    );
  }

  Widget _buildSkipIntroOverlay() {
    return Obx(() {
      if (_controller.showSkipIntroRx.value) {
        return SkipIntroButton(onSkip: _controller.skipIntro);
      }
      return const SizedBox.shrink();
    });
  }

  Widget _buildNextEpisodeOverlay() {
    return Obx(() {
      final show = _controller.showNextEpisodeOverlayRx.value;
      final nextEp = _controller.nextEpisodeRx.value;
      if (show && nextEp != null) {
        return NextEpisodeOverlay(
          nextEpisode: nextEp,
          onPlayNow: _controller.playNextEpisode,
          onCancel: _controller.cancelNextEpisodeCountdown,
        );
      }
      return const SizedBox.shrink();
    });
  }

  Widget _buildVideoLayer() {
    // Read the engine kind inside an Obx so a backend swap (MediaKit <-> VLC)
    // remounts the correct video surface instead of relying on a coincidental
    // state change rebuild. The widget that plays through an engine swap gets
    // replaced because Flutter matches the new adapter's keyed platform view.
    return Obx(() {
      _controller.playbackController.engine.engineKindRx.value;
      final adapter = _controller.playbackController.engine.adapter;
      return Positioned.fill(
        child: ColoredBox(
          color: Colors.black,
          child: KeepScreenOn(
            key: _videoLayerKey,
            child: adapter.buildPlayerWidget(),
          ),
        ),
      );
    });
  }

  Widget _buildStateOverlay() {
    return Obx(() {
      final state = _controller.playbackController.engine.stateRx.value;
      if (state == PlaybackState.loading || state == PlaybackState.buffering) {
        return Positioned.fill(
          child: IgnorePointer(
            child: Container(
              color: Colors.black54,
              child: Center(
                child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(color: Colors.white),
                  AppSpacing.heightMD,
                  Text(
                    state == PlaybackState.loading
                        ? 'Connecting...'
                        : 'Buffering...',
                    style: AppTypography.getBody(color: Colors.white70),
                  ),
                ],
              ),
            ),
            ),
          ),
        );
      }
      if (state == PlaybackState.error) {
        final errorMessage =
            _controller.playbackController.engine.errorMessageRx.value;
        return Positioned.fill(
          child: Container(
            color: Colors.black87,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(AppIcons.error, size: 48, color: Colors.red),
                  AppSpacing.heightMD,
                  Text(
                    'Playback Error',
                    style: AppTypography.getTitle(color: Colors.white),
                  ),
                  AppSpacing.heightSM,
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      errorMessage.isNotEmpty
                          ? errorMessage
                          : 'Unable to play this stream.',
                      style: AppTypography.getBody(color: Colors.white70),
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  AppSpacing.heightMD,
                  TvFocusable(
                    onTap: () => _controller.retry(),
                    scale: 1.08,
                    borderRadius: BorderRadius.circular(12),
                    child: ElevatedButton.icon(
                      onPressed: () => _controller.retry(),
                      icon: const Icon(AppIcons.refresh),
                      label: const Text('Retry'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }
      return const SizedBox.shrink();
    });
  }

  Widget _buildControlsOverlay(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildChannelInfo(),
            PlayerControls(
              controller: _controller,
              isFullscreen: true,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs,
          ),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: 0.75),
                Colors.transparent,
              ],
            ),
          ),
          child: Row(
            children: [
              TvFocusable(
                onTap: _handleBack,
                scale: 1.15,
                borderRadius: BorderRadius.circular(24),
                child: IconButton(
                  icon: const Icon(AppIcons.back, color: Colors.white),
                  onPressed: _handleBack,
                ),
              ),
              Expanded(
                child: Obx(() {
                  final title =
                      _controller.sessionRx.value?.metadata.title ?? 'Player';
                  return Text(
                    title,
                    style: AppTypography.getBody(
                      color: Colors.white,
                    ).copyWith(fontSize: 13, fontWeight: FontWeight.w600),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  );
                }),
              ),
              Obx(() {
                final isFav = _controller.isFavoriteRx.value;
                return TvFocusable(
                  onTap: _controller.toggleFavorite,
                  scale: 1.15,
                  borderRadius: BorderRadius.circular(24),
                  child: IconButton(
                    icon: Icon(
                      isFav ? Icons.favorite : Icons.favorite_border,
                      color: isFav ? Colors.red : Colors.white70,
                    ),
                    onPressed: _controller.toggleFavorite,
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChannelInfo() {
    return Obx(() {
      final item = _controller.sessionRx.value?.mediaItem;
      if (item == null) return const SizedBox.shrink();
      return Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.transparent,
              Colors.black.withValues(alpha: 0.5),
            ],
          ),
        ),
        child: Row(
          children: [
            if (item.poster != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Image.network(
                  item.poster!,
                  width: 32,
                  height: 32,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
              AppSpacing.widthSM,
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.title,
                    style: AppTypography.getLabel(color: Colors.white),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (item.subtitle != null)
                    Text(
                      item.subtitle!,
                      style: AppTypography.getCaption(color: Colors.white70),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    });
  }

  void _handleBack() {
    Get.back();
  }

  void _toggleControls() {
    setState(() {
      _controlsVisible = !_controlsVisible;
    });
    if (_controlsVisible) {
      _autoHideControls();
    } else {
      _controlsTimer?.cancel();
      _reclaimPlayerFocusAfterHide();
    }
  }
}
