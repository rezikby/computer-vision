import 'package:cctv/models/bounding_box.dart';
import 'package:cctv/models/detection_result.dart';
import 'package:cctv/services/offline_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps an object detected in only one sampled frame', () {
    final tracks = OfflineTracker.build([
      FrameDetections(0, [
        const DetectionResult(
          label: 'motor',
          confidence: 0.3,
          box: BoundingBox(x: 0.2, y: 0.2, width: 0.3, height: 0.3),
        ),
      ]),
    ], minPoints: 1);

    expect(tracks, hasLength(1));
    expect(tracks.single.label, 'motor');
  });

  test('filters a high-confidence person seen in only one sample', () {
    final tracks = OfflineTracker.build([
      FrameDetections(0, [
        const DetectionResult(
          label: 'orang',
          confidence: 0.95,
          box: BoundingBox(x: 0.2, y: 0.1, width: 0.2, height: 0.7),
        ),
      ]),
    ]);

    expect(tracks, isEmpty);
  });

  test('keeps a person only after at least three consistent detections', () {
    const box = BoundingBox(x: 0.2, y: 0.1, width: 0.2, height: 0.7);
    final tracks = OfflineTracker.build([
      const FrameDetections(0, [
        DetectionResult(label: 'orang', confidence: 0.8, box: box),
      ]),
      const FrameDetections(400, [
        DetectionResult(label: 'orang', confidence: 0.82, box: box),
      ]),
      const FrameDetections(800, [
        DetectionResult(label: 'orang', confidence: 0.84, box: box),
      ]),
    ]);

    expect(tracks, hasLength(1));
    expect(tracks.single.label, 'orang');
    expect(tracks.single.countForLabel('orang'), 3);
  });

  test('rejects a person track with fewer than three observations', () {
    const box = BoundingBox(x: 0.2, y: 0.1, width: 0.2, height: 0.7);
    final tracks = OfflineTracker.build([
      const FrameDetections(0, [
        DetectionResult(label: 'orang', confidence: 0.9, box: box),
      ]),
      const FrameDetections(400, [
        DetectionResult(label: 'orang', confidence: 0.9, box: box),
      ]),
    ]);

    expect(tracks, isEmpty);
  });

  test('filters repeated low-confidence person detections', () {
    const box = BoundingBox(x: 0.2, y: 0.1, width: 0.2, height: 0.7);
    final tracks = OfflineTracker.build([
      const FrameDetections(0, [
        DetectionResult(label: 'orang', confidence: 0.55, box: box),
      ]),
      const FrameDetections(400, [
        DetectionResult(label: 'orang', confidence: 0.58, box: box),
      ]),
    ]);

    expect(tracks, isEmpty);
  });

  test('requires stronger confidence for a single non-person detection', () {
    final tracks = OfflineTracker.build([
      FrameDetections(0, [
        const DetectionResult(
          label: 'tiang',
          confidence: 0.6,
          box: BoundingBox(x: 0.2, y: 0.1, width: 0.1, height: 0.8),
        ),
      ]),
    ]);

    expect(tracks, isEmpty);
  });

  test('prefers the label with stronger accumulated confidence', () {
    final box = BoundingBox(x: 0.2, y: 0.2, width: 0.3, height: 0.3);
    final tracks = OfflineTracker.build([
      FrameDetections(0, [
        DetectionResult(label: 'motor', confidence: 0.9, box: box),
      ]),
      FrameDetections(333, [
        DetectionResult(label: 'car', confidence: 0.4, box: box),
      ]),
      FrameDetections(666, [
        DetectionResult(label: 'car', confidence: 0.4, box: box),
      ]),
    ], minPoints: 1);

    expect(tracks, hasLength(1));
    expect(tracks.single.label, 'motor');
    expect(tracks.single.confidence, 0.9);
  });

  test('smooths box jitter when duplicate frames make timestamps uneven', () {
    final track = TrackedObject(1);
    for (final (timeMs, x) in [(0, 0.1), (333, 0.5), (999, 0.7)]) {
      track.add(
        timeMs,
        DetectionResult(
          label: 'bus',
          confidence: 0.8,
          box: BoundingBox(x: x, y: 0.2, width: 0.2, height: 0.2),
        ),
        0,
        0,
      );
    }

    track.smooth();

    expect(track.points[1].box.x, closeTo(0.4, 1e-10));
    expect(track.boxAt(111, 0)!.x, closeTo(0.2074074, 1e-6));
  });
}
