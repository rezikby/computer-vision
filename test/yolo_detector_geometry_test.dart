import 'package:cctv/models/bounding_box.dart';
import 'package:cctv/services/yolo_detector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('drops detections cut by an internal tile edge', () {
    final isCut = YoloDetector.isDetectionCutAtTileBoundary(
      box: const BoundingBox(x: 0.005, y: 0.2, width: 0.4, height: 0.3),
      regionX: 400,
      regionY: 0,
      regionWidth: 600,
      regionHeight: 500,
      sourceWidth: 1000,
      sourceHeight: 800,
    );

    expect(isCut, isTrue);
  });

  test('keeps detections touching the real outer frame edge', () {
    final isCut = YoloDetector.isDetectionCutAtTileBoundary(
      box: const BoundingBox(x: 0, y: 0.2, width: 0.4, height: 0.3),
      regionX: 0,
      regionY: 0,
      regionWidth: 600,
      regionHeight: 500,
      sourceWidth: 1000,
      sourceHeight: 800,
    );

    expect(isCut, isFalse);
  });
}
