import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef _MallocNative = Pointer<Uint8> Function(IntPtr size);
typedef _MallocDart = Pointer<Uint8> Function(int size);
typedef _FreeNative = Void Function(Pointer<Uint8> ptr);
typedef _FreeDart = void Function(Pointer<Uint8> ptr);
typedef _MpvCommandStringNative = Int32 Function(
  Pointer<Void> ctx,
  Pointer<Uint8> args,
);
typedef _MpvCommandStringDart = int Function(
  Pointer<Void> ctx,
  Pointer<Uint8> args,
);

/// Tracks native MediaKit (`libmpv`) handles in the host process so any player
/// left running across a Flutter hot restart is stopped immediately when the
/// new Dart isolate boots.
class PlaybackLifecycleGuard {
  static const MethodChannel _channel =
      MethodChannel('stream_hub/playback_lifecycle');

  @visibleForTesting
  static bool? debugSupportedOverride;

  static bool get _isSupported => debugSupportedOverride ?? Platform.isAndroid;

  /// Registers a live native `mpv_handle` address with the host process.
  static Future<void> registerMediaKitHandle(int handle) async {
    if (!_isSupported || handle == 0) return;
    try {
      await _channel.invokeMethod<void>(
        'registerMediaKitHandle',
        <String, Object>{'handle': handle},
      );
    } catch (_) {
      // Best-effort: host channel may be unavailable in tests or non-Android.
    }
  }

  /// Unregisters a disposed native `mpv_handle` address from the host process.
  static Future<void> unregisterMediaKitHandle(int handle) async {
    if (!_isSupported || handle == 0) return;
    try {
      await _channel.invokeMethod<void>(
        'unregisterMediaKitHandle',
        <String, Object>{'handle': handle},
      );
    } catch (_) {
      // Best-effort: host channel may be unavailable in tests or non-Android.
    }
  }

  /// Drains any orphaned `mpv_handle` addresses left over from a previous Dart
  /// isolate (hot restart) and halts their playback/audio output.
  static Future<int> cleanupOrphanedPlayers({
    void Function(int handle)? stopHandle,
  }) async {
    if (!_isSupported) return 0;

    List<dynamic>? rawHandles;
    try {
      rawHandles = await _channel
          .invokeMethod<List<dynamic>>('drainOrphanedMediaKitHandles');
    } catch (_) {
      return 0;
    }

    if (rawHandles == null || rawHandles.isEmpty) return 0;

    final stopFn = stopHandle ?? stopOrphanedMediaKitHandle;
    var stoppedCount = 0;
    for (final entry in rawHandles) {
      if (entry is int && entry != 0) {
        stopFn(entry);
        stoppedCount++;
      }
    }
    return stoppedCount;
  }

  /// Stops an orphaned `mpv_handle` without freeing the struct itself, so any
  /// residual libmpv event waiter cannot hit a use-after-free while audio and
  /// demuxing stop immediately.
  static void stopOrphanedMediaKitHandle(int handleAddress) {
    if (handleAddress == 0) return;
    try {
      final libmpv = DynamicLibrary.open('libmpv.so');
      final process = DynamicLibrary.process();
      final malloc = process.lookupFunction<_MallocNative, _MallocDart>(
        'malloc',
      );
      final free = process.lookupFunction<_FreeNative, _FreeDart>('free');
      final mpvCommandString = libmpv.lookupFunction<_MpvCommandStringNative,
          _MpvCommandStringDart>('mpv_command_string');

      final ctx = Pointer<Void>.fromAddress(handleAddress);
      const commands = <String>[
        'stop',
        'playlist-clear',
        'playlist-play-index none',
        'quit',
      ];
      for (final command in commands) {
        final bytes = utf8.encode(command);
        final ptr = malloc(bytes.length + 1);
        if (ptr == nullptr) continue;
        try {
          ptr.asTypedList(bytes.length + 1)
            ..setAll(0, bytes)
            ..[bytes.length] = 0;
          mpvCommandString(ctx, ptr);
        } finally {
          free(ptr);
        }
      }
    } catch (_) {
      // Best-effort cleanup; ignore if libmpv is unavailable.
    }
  }
}
