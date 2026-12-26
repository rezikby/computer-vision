import 'dart:typed_data';

import 'package:cctv/services/yolo_postprocess.dart';
import 'package:cctv/services/yolo_preprocess.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final plan = LetterboxPlan.fit(
    sourceWidth: 1920,
    sourceHeight: 1080,
    inputWidth: 640,
    inputHeight: 640,
  );

  test(
    'converts center boxes through letterbox and maps class ID to label',
    () {
      final processor = YoloPostProcessor(labels: ['other', 'motor']);
      final detections = processor.decode(
        output: Float32List.fromList([320, 320, 120, 120, 0.1, 0.9]),
        candidateCount: 1,
        channelFirst: false,
        plan: plan,
      );

      expect(detections, hasLength(1));
      expect(detections.single.label, 'motor');
      expect(detections.single.box.x, closeTo(0.40625, 1e-6));
      expect(detections.single.box.y, closeTo(1 / 3, 1e-6));
      expect(detections.single.box.width, closeTo(0.1875, 1e-6));
      expect(detections.single.box.height, closeTo(1 / 3, 1e-6));
    },
  );

  test('NMS suppresses overlapping detections of the same class', () {
    final processor = YoloPostProcessor(labels: ['motor']);
    final detections = processor.decode(
      output: Float32List.fromList([
        320,
        320,
        120,
        120,
        0.9,
        320,
        320,
        120,
        120,
        0.8,
      ]),
      candidateCount: 2,
      channelFirst: false,
      plan: plan,
    );

    expect(detections, hasLength(1));
  });

  test('class-aware NMS keeps overlapping detections of different classes', () {
    final processor = YoloPostProcessor(labels: ['motor', 'car']);
    final detections = processor.decode(
      output: Float32List.fromList([
        320,
        320,
        120,
        120,
        0.9,
        0.1,
        320,
        320,
        120,
        120,
        0.1,
        0.8,
      ]),
      candidateCount: 2,
      channelFirst: false,
      plan: plan,
    );

    expect(detections.map((detection) => detection.label), ['motor', 'car']);
  });

  test('drops a candidate below the confidence threshold', () {
    final processor = YoloPostProcessor(labels: ['tiang']);
    final detections = processor.decode(
      output: Float32List.fromList([320, 320, 120, 120, 0.3]),
      candidateCount: 1,
      channelFirst: false,
      plan: plan,
    );

    expect(detections, isEmpty);
  });

  test('requires at least 78% confidence for a person detection', () {
    final processor = YoloPostProcessor(labels: ['orang']);
    final detections = processor.decode(
      output: Float32List.fromList([320, 320, 120, 400, 0.77]),
      candidateCount: 1,
      channelFirst: false,
      plan: plan,
    );

    expect(detections, isEmpty);
  });

  test('keeps a high-confidence person with a plausible shape', () {
    final processor = YoloPostProcessor(labels: ['orang']);
    final detections = processor.decode(
      output: Float32List.fromList([320, 320, 120, 400, 0.85]),
      candidateCount: 1,
      channelFirst: false,
      plan: plan,
    );

    expect(detections, hasLength(1));
  });

  test('ignores candidates that have no positive class score', () {
    final processor = YoloPostProcessor(labels: ['orang']);
    final detections = processor.decode(
      output: Float32List.fromList([320, 320, 120, 400, 0]),
      candidateCount: 1,
      channelFirst: false,
      plan: plan,
    );

    expect(detections, isEmpty);
  });

  test('drops a person candidate with an implausible wide shape', () {
    final processor = YoloPostProcessor(labels: ['orang']);
    final detections = processor.decode(
      output: Float32List.fromList([320, 320, 500, 100, 0.95]),
      candidateCount: 1,
      channelFirst: false,
      plan: plan,
    );

    expect(detections, isEmpty);
  });
}
