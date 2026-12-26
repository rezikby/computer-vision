import 'bounding_box.dart';

class DetectionResult {
  const DetectionResult({
    required this.label,
    required this.confidence,
    required this.box,
    this.trackId,
  });

  final String label;
  final double confidence;
  final BoundingBox box;

  /// ID jejak objek (hanya terisi pada mode video file).
  final int? trackId;
}