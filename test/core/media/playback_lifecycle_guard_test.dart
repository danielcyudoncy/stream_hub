import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_hub/core/media/player/playback_lifecycle_guard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('stream_hub/playback_lifecycle');

  tearDown(() {
    PlaybackLifecycleGuard.debugSupportedOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('PlaybackLifecycleGuard Tests', () {
    test('registers and unregisters native MediaKit handle via MethodChannel',
        () async {
      PlaybackLifecycleGuard.debugSupportedOverride = true;
      final recordedCalls = <MethodCall>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        recordedCalls.add(call);
        return null;
      });

      await PlaybackLifecycleGuard.registerMediaKitHandle(123456);
      await PlaybackLifecycleGuard.unregisterMediaKitHandle(123456);
      // Zero handle should be ignored.
      await PlaybackLifecycleGuard.registerMediaKitHandle(0);

      expect(recordedCalls.length, 2);
      expect(recordedCalls[0].method, 'registerMediaKitHandle');
      expect(recordedCalls[0].arguments, <String, Object>{'handle': 123456});
      expect(recordedCalls[1].method, 'unregisterMediaKitHandle');
      expect(recordedCalls[1].arguments, <String, Object>{'handle': 123456});
    });

    test('cleanupOrphanedPlayers stops all drained non-zero handles', () async {
      PlaybackLifecycleGuard.debugSupportedOverride = true;
      final stoppedHandles = <int>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'drainOrphanedMediaKitHandles') {
          return <int>[111, 0, 222];
        }
        return null;
      });

      final count = await PlaybackLifecycleGuard.cleanupOrphanedPlayers(
        stopHandle: stoppedHandles.add,
      );

      expect(count, 2);
      expect(stoppedHandles, <int>[111, 222]);
    });

    test('cleanupOrphanedPlayers is a safe no-op when unsupported or unmocked',
        () async {
      PlaybackLifecycleGuard.debugSupportedOverride = false;
      expect(await PlaybackLifecycleGuard.cleanupOrphanedPlayers(), 0);

      PlaybackLifecycleGuard.debugSupportedOverride = true;
      expect(await PlaybackLifecycleGuard.cleanupOrphanedPlayers(), 0);
    });
  });
}
