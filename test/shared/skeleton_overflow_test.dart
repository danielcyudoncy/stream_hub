import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_hub/modules/home/widgets/home_skeleton_loader.dart';
import 'package:stream_hub/modules/live_tv/widgets/live_tv_skeleton.dart';

void main() {
  for (final size in const [
    Size(320, 640),
    Size(360, 800),
    Size(390, 844),
  ]) {
    testWidgets('LiveTvSkeleton does not overflow at ${size.width}x${size.height}',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: LiveTvSkeleton(),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('HomeSkeletonLoader does not overflow at ${size.width}x${size.height}',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: HomeSkeletonLoader(),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }
}
