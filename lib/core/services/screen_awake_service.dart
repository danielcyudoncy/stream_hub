import 'dart:async';

import 'package:wakelock_plus/wakelock_plus.dart';

import '../logging/logging_service.dart';

/// Controls the OS screen-awake (wakelock) state.
///
/// Keeps the device screen on while a video is being watched so the system
/// screen timeout does not interrupt playback. Delegates to [WakelockPlus],
/// which handles Android, iOS, macOS, Windows, Linux and web.
///
/// Supports both explicit counting claims ([acquire]/[release]) and idempotent
/// keyed claims ([setEnabled] with an `owner`), and serializes platform calls so
/// overlapping transitions cannot leave the OS wake lock in the wrong state.
class ScreenAwakeService {
  ScreenAwakeService({LoggingService? logger}) : _logger = logger;

  final LoggingService? _logger;

  int _anonymousRefCount = 0;
  final Set<String> _keyedOwners = <String>{};
  Future<void> _syncChain = Future<void>.value();
  bool _wakelockActive = false;
  bool _lastAcquireFailed = false;

  int get _totalClaims => _anonymousRefCount + _keyedOwners.length;

  /// Whether the wake lock is currently held at the OS level.
  bool get isActive => _wakelockActive;

  /// The most recent attempt to engage the wake lock failed. Resets on the
  /// next successful acquire or release.
  bool get lastAcquireFailed => _lastAcquireFailed;

  /// Synchronizes the platform wake lock with [_totalClaims] sequentially so
  /// concurrent acquire/release transitions cannot reorder on the MethodChannel.
  Future<bool> _syncPlatform({String? owner}) {
    final completer = Completer<bool>();
    _syncChain = _syncChain.catchError((_) {}).then((_) async {
      final wantActive = _totalClaims > 0;
      if (wantActive == _wakelockActive) {
        if (wantActive) _lastAcquireFailed = false;
        if (!completer.isCompleted) completer.complete(_wakelockActive);
        return;
      }
      if (wantActive) {
        final ok = await _enablePlatformWakelock(owner: owner);
        _wakelockActive = ok;
        _lastAcquireFailed = !ok;
        if (!completer.isCompleted) completer.complete(ok);
      } else {
        await _disablePlatformWakelock(owner: owner);
        _wakelockActive = false;
        _lastAcquireFailed = false;
        if (!completer.isCompleted) completer.complete(false);
      }
    });
    return completer.future;
  }

  /// Increments the counting reference count and engages the OS wake lock if
  /// not already active. Returns `true` when the wake lock is active after
  /// synchronization completes.
  Future<bool> acquire({String? owner}) {
    _anonymousRefCount++;
    return _syncPlatform(owner: owner);
  }

  /// Decrements the counting reference count and, when total claims reach
  /// zero, releases the OS wake lock.
  Future<void> release({String? owner}) {
    if (_anonymousRefCount <= 0) {
      _logger?.warning(
        'release() called with no outstanding acquire() (owner=$owner)',
        tag: 'ScreenAwake',
      );
      _anonymousRefCount = 0;
      return _syncPlatform(owner: owner).then((_) {});
    }
    _anonymousRefCount--;
    return _syncPlatform(owner: owner).then((_) {});
  }

  /// Idempotently sets whether [owner] holds an active screen-awake claim.
  ///
  /// Repeated calls with the same [owner] and state are no-ops, preventing
  /// state-machine churn (e.g. multiple stopped/error/idle events from one
  /// player) from dragging down another active player's wake lock.
  Future<bool> setEnabled(bool enabled, {String? owner}) {
    if (owner == null || owner.isEmpty) {
      return enabled
          ? acquire(owner: owner)
          : release(owner: owner).then((_) => _wakelockActive);
    }
    if (enabled) {
      _keyedOwners.add(owner);
    } else {
      _keyedOwners.remove(owner);
    }
    return _syncPlatform(owner: owner);
  }

  /// Prevents the screen from timing out while the player is active.
  Future<bool> keepScreenOn({String? owner}) => acquire(owner: owner);

  /// Restores default screen timeout behavior.
  Future<void> allowScreenOff({String? owner}) => release(owner: owner);

  Future<bool> _enablePlatformWakelock({String? owner}) async {
    try {
      await WakelockPlus.enable();
      _logger?.debug(
        'Screen wake lock enabled (owner=$owner)',
        tag: 'ScreenAwake',
      );
      return true;
    } catch (error, stack) {
      _logger?.error(
        'Failed to enable screen wake lock (owner=$owner)',
        tag: 'ScreenAwake',
        error: error,
        stackTrace: stack,
      );
      return false;
    }
  }

  Future<void> _disablePlatformWakelock({String? owner}) async {
    try {
      await WakelockPlus.disable();
      _logger?.debug(
        'Screen wake lock disabled (owner=$owner)',
        tag: 'ScreenAwake',
      );
    } catch (error, stack) {
      _logger?.error(
        'Failed to disable screen wake lock (owner=$owner)',
        tag: 'ScreenAwake',
        error: error,
        stackTrace: stack,
      );
    }
  }
}
