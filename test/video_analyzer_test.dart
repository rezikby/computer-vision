import 'dart:typed_data';

import 'package:cctv/services/video_analyzer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'limits samples for long videos and processes one frame at a time',
    () async {
      final requestedTimes = <int>[];
      var maxBatchSize = 0;
      final analyzer = VideoAnalyzer(
        durationMs: 10000,
        config: const AnalyzerConfig(
          minFps: 5,
          maxFps: 5,
          initialFps: 5,
          minBudgetSec: 1,
          maxBudgetSec: 1,
          batchSize: 1,
          maxFrames: 3,
        ),
        fetch: (times) async {
          requestedTimes.addAll(times);
          if (times.length > maxBatchSize) maxBatchSize = times.length;
          return [
            Uint8List.fromList([times.single ~/ 1000]),
          ];
        },
        detect: (_) async => const [],
      );

      final result = await analyzer.run();

      expect(requestedTimes, hasLength(3));
      expect(result.frames, hasLength(3));
      expect(requestedTimes, [0, 3334, 6668]);
      expect(maxBatchSize, 1);
    },
  );
}
