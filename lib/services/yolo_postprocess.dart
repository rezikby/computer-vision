// TODO Implement this library.import 'dart:math' as math;
import 'dart:math' as math;
import 'dart:typed_data';

import '../models/bounding_box.dart';
import '../models/detection_result.dart';
import 'yolo_preprocess.dart';

class _Candidate {
  _Candidate(this.classId, this.score, this.x, this.y, this.width, this.height);

  final int classId;
  final double score;

  /// Koordinat ternormalisasi (0..1) terhadap frame sumber.
  final double x;
  final double y;
  final double width;
  final double height;

  double get right => x + width;
  double get bottom => y + height;
}

/// Mengubah output mentah YOLOv8/v11 (`[1, 4 + kelas, kandidat]` atau
/// `[1, kandidat, 4 + kelas]`) menjadi daftar deteksi pada koordinat frame.
class YoloPostProcessor {
  YoloPostProcessor({
    required this.labels,
    this.confidenceThreshold = 0.5,
    this.iouThreshold = 0.45,
    this.crossClassIou = 1.0,
    this.minBoxFraction = 0.008,
    this.maxDetections = 100,
    Map<String, double>? perClassConfidenceThreshold,
    this.personMinAspect = 0.55,
    this.personMaxAspect = 6.0,
    this.personMinHeight = 0.12,
  }) : perClassConfidenceThreshold = Map<String, double>.unmodifiable(
         perClassConfidenceThreshold ??
             const {
               'orang': 0.78,
               'tiang': 0.8,
               'tiang pemandu': 0.8,
               'pagar': 0.75,
               'pembatas jalan': 0.75,
               'rintangan pendek': 0.75,
               'rintangan tinggi': 0.75,
               'tongkat': 0.8,
             },
       ),
       _classMax = Float32List(labels.length);

  final List<String> labels;

  /// Skor minimum sebuah deteksi.
  final double confidenceThreshold;

  /// Dua kotak dengan kelas yang sama dianggap duplikat jika IoU di atas ini.
  final double iouThreshold;

  /// Dua kotak dengan kelas berbeda dianggap objek yang sama (kelas ragu-ragu,
  /// mis. mobil/truk) jika IoU di atas ini. Isi 1.0 untuk mematikan.
  final double crossClassIou;

  /// Kotak yang lebarnya atau tingginya kurang dari sekian bagian frame dibuang
  /// (biasanya noise).
  final double minBoxFraction;

  final int maxDetections;
  final Map<String, double> perClassConfidenceThreshold;
  final double personMinAspect;
  final double personMaxAspect;
  final double personMinHeight;

  static const int _maxCandidates = 300;

  final Float32List _classMax;
  bool _pixelCoordinates = false;
  Float32List _bestScore = Float32List(0);
  Int32List _bestClass = Int32List(0);

  /// Skor tertinggi per kelas yang pernah terlihat (termasuk di bawah ambang).
  Map<String, double> get classMaxScores => {
    for (var i = 0; i < labels.length; i++) labels[i]: _classMax[i],
  };

  /// True jika model terdeteksi memakai koordinat piksel (bukan 0..1).
  bool get usesPixelCoordinates => _pixelCoordinates;

  List<DetectionResult> decode({
    required Float32List output,
    required int candidateCount,
    required bool channelFirst,
    required LetterboxPlan plan,
  }) {
    final classes = labels.length;
    final channels = classes + 4;
    if (output.length < channels * candidateCount) {
      throw StateError(
        'Output model terlalu pendek: ${output.length} < '
        '${channels * candidateCount}',
      );
    }

    if (_bestScore.length != candidateCount) {
      _bestScore = Float32List(candidateCount);
      _bestClass = Int32List(candidateCount);
    }
    final best = _bestScore;
    final bestClass = _bestClass;
    best.fillRange(0, candidateCount, 0);
    bestClass.fillRange(0, candidateCount, -1);

    // Skor kelas terbaik tiap kandidat. Untuk tata letak [kanal, kandidat]
    // dibaca kelas demi kelas agar akses memori berurutan (jauh lebih cepat).
    if (channelFirst) {
      for (var c = 0; c < classes; c++) {
        final base = (4 + c) * candidateCount;
        var classMax = _classMax[c];
        for (var i = 0; i < candidateCount; i++) {
          final s = output[base + i];
          if (s > best[i]) {
            best[i] = s;
            bestClass[i] = c;
          }
          if (s > classMax) classMax = s;
        }
        _classMax[c] = classMax;
      }
    } else {
      for (var i = 0; i < candidateCount; i++) {
        final base = i * channels + 4;
        for (var c = 0; c < classes; c++) {
          final s = output[base + c];
          if (s > best[i]) {
            best[i] = s;
            bestClass[i] = c;
          }
          if (s > _classMax[c]) _classMax[c] = s;
        }
      }
    }

    double coord(int k, int i) => channelFirst
        ? output[k * candidateCount + i]
        : output[i * channels + k];

    // Pilih kandidat yang lolos ambang, sambil menentukan apakah koordinat
    // model ternormalisasi (0..1) atau dalam piksel.
    final selected = <int>[];
    var maxSize = 0.0;
    for (var i = 0; i < candidateCount; i++) {
      if (bestClass[i] < 0) continue;
      final label = labels[bestClass[i]];
      final threshold =
          perClassConfidenceThreshold[label] ?? confidenceThreshold;
      if (best[i] < threshold) continue;
      selected.add(i);
      final w = coord(2, i);
      final h = coord(3, i);
      if (w > maxSize) maxSize = w;
      if (h > maxSize) maxSize = h;
    }
    if (maxSize > 2.0) _pixelCoordinates = true;
    final mulX = _pixelCoordinates ? 1.0 : plan.inputWidth.toDouble();
    final mulY = _pixelCoordinates ? 1.0 : plan.inputHeight.toDouble();

    final sw = plan.sourceWidth.toDouble();
    final sh = plan.sourceHeight.toDouble();
    final scaleX = plan.scaleX;
    final scaleY = plan.scaleY;
    final candidates = <_Candidate>[];
    for (final i in selected) {
      final cx = coord(0, i) * mulX;
      final cy = coord(1, i) * mulY;
      final w = coord(2, i) * mulX;
      final h = coord(3, i) * mulY;

      // Balikkan letterbox: dari koordinat input model ke koordinat frame.
      final left = ((cx - w / 2 - plan.padLeft) / scaleX).clamp(0.0, sw);
      final top = ((cy - h / 2 - plan.padTop) / scaleY).clamp(0.0, sh);
      final right = ((cx + w / 2 - plan.padLeft) / scaleX).clamp(0.0, sw);
      final bottom = ((cy + h / 2 - plan.padTop) / scaleY).clamp(0.0, sh);
      final bw = (right - left) / sw;
      final bh = (bottom - top) / sh;
      if (bw < minBoxFraction || bh < minBoxFraction) continue;
      if (labels[bestClass[i]] == 'orang') {
        final aspect = bh / bw;
        if (bh < personMinHeight ||
            aspect < personMinAspect ||
            aspect > personMaxAspect) {
          continue;
        }
      }

      candidates.add(
        _Candidate(bestClass[i], best[i], left / sw, top / sh, bw, bh),
      );
    }

    candidates.sort((a, b) => b.score.compareTo(a.score));
    if (candidates.length > _maxCandidates) {
      candidates.removeRange(_maxCandidates, candidates.length);
    }

    final kept = <_Candidate>[];
    for (final candidate in candidates) {
      var suppressed = false;
      for (final other in kept) {
        final overlap = _iou(other, candidate);
        if (overlap > crossClassIou ||
            (other.classId == candidate.classId && overlap > iouThreshold)) {
          suppressed = true;
          break;
        }
      }
      if (suppressed) continue;
      kept.add(candidate);
      if (kept.length >= maxDetections) break;
    }

    return [
      for (final c in kept)
        DetectionResult(
          label: labels[c.classId],
          confidence: c.score,
          box: BoundingBox(x: c.x, y: c.y, width: c.width, height: c.height),
        ),
    ];
  }

  static double _iou(_Candidate a, _Candidate b) {
    final w = math.min(a.right, b.right) - math.max(a.x, b.x);
    final h = math.min(a.bottom, b.bottom) - math.max(a.y, b.y);
    if (w <= 0 || h <= 0) return 0;
    final inter = w * h;
    final union = a.width * a.height + b.width * b.height - inter;
    return union <= 0 ? 0 : inter / union;
  }
}
