import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import '../../core/services/screen_awake_service.dart';

/// Keeps the device screen on while this widget is mounted.
///
/// Wraps any subtree (typically a `PlayerAdapter.buildPlayerWidget()` result)
/// in an owner-keyed claim on the shared [ScreenAwakeService] wake lock.
class KeepScreenOn extends StatefulWidget {
  final Widget child;

  const KeepScreenOn({super.key, required this.child});

  @override
  State<KeepScreenOn> createState() => _KeepScreenOnState();
}

class _KeepScreenOnState extends State<KeepScreenOn> {
  late final String _wakeLockOwner = 'KeepScreenOn#${identityHashCode(this)}';

  @override
  void initState() {
    super.initState();
    _ensureAcquired();
  }

  Future<void> _ensureAcquired() async {
    if (!Get.isRegistered<ScreenAwakeService>()) return;
    await Get.find<ScreenAwakeService>()
        .setEnabled(true, owner: _wakeLockOwner);
    if (!mounted && Get.isRegistered<ScreenAwakeService>()) {
      await Get.find<ScreenAwakeService>()
          .setEnabled(false, owner: _wakeLockOwner);
    }
  }

  @override
  void dispose() {
    if (Get.isRegistered<ScreenAwakeService>()) {
      unawaited(
        Get.find<ScreenAwakeService>()
            .setEnabled(false, owner: _wakeLockOwner),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
