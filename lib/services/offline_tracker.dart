import 'dart:math' as math;

import '../models/bounding_box.dart';
import '../models/detection_result.dart';

/// Hasil deteksi pada satu frame yang diproses (dalam milidetik video).
class FrameDetections {
  const FrameDetections(this.timeMs, this.detections);

  final int timeMs;
  final List<DetectionResult> detections;
}

class TrackPoint {
  const TrackPoint(this.timeMs, this.box, [this.camX = 0, this.camY = 0]);

  /// Akumulasi geseran kamera saat titik ini direkam.
  final double camX;
  final double camY;

  final int timeMs;
  final BoundingBox box;
}

/// Satu objek yang diikuti dari frame ke frame (punya ID tetap).
class TrackedObject {
  TrackedObject(this.id);

  static const int _maxSmoothingGapMs = 750;

  final int id;
  final List<TrackPoint> points = [];
  final Map<String, double> _labelScores = {};
  final Map<String, int> _labelCounts = {};

  /// Label dengan akumulasi confidence tertinggi mencegah pergantian label
  /// akibat prediksi lemah yang muncul sesekali.
  String get label {
    var best = '';
    var bestScore = -1.0;
    _labelScores.forEach((name, score) {
      if (score > bestScore) {
        best = name;
        bestScore = score;
      }
    });
    return best;
  }

  double get confidence {
    final count = _labelCounts[label] ?? 0;
    return count == 0 ? 0 : _labelScores[label]! / count;
  }

  int countForLabel(String name) => _labelCounts[name] ?? 0;

  void add(int timeMs, DetectionResult detection, double camX, double camY) {
    points.add(TrackPoint(timeMs, detection.box, camX, camY));
    _labelScores[detection.label] =
        (_labelScores[detection.label] ?? 0) + detection.confidence;
    _labelCounts[detection.label] = (_labelCounts[detection.label] ?? 0) + 1;
  }

  /// Perkiraan posisi: gerak objek ditambah geseran kamera.
  BoundingBox predictAt(int timeMs, double camX, double camY) {
    final last = points.last;
    var dx = camX - last.camX;
    var dy = camY - last.camY;
    if (points.length >= 2) {
      // Kecepatan dari beberapa titik terakhir supaya tidak mudah goyang.
      final prev = points[math.max(0, points.length - 4)];
      final dt = last.timeMs - prev.timeMs;
      if (dt > 0) {
        final k = (timeMs - last.timeMs) / dt;
        dx += (last.box.x - prev.box.x - (last.camX - prev.camX)) * k;
        dy += (last.box.y - prev.box.y - (last.camY - prev.camY)) * k;
      }
    }
    return BoundingBox(
      x: last.box.x + dx,
      y: last.box.y + dy,
      width: last.box.width,
      height: last.box.height,
    );
  }

  /// Haluskan getaran kotak dengan bobot waktu agar jeda frame yang tidak
  /// seragam (misalnya frame duplikat yang dilewati) tetap diperhitungkan.
  void smooth({int maxGapMs = _maxSmoothingGapMs}) {
    final raw = List<TrackPoint>.of(points);
    for (var i = 1; i < raw.length - 1; i++) {
      final a = raw[i - 1];
      final b = raw[i];
      final c = raw[i + 1];
      final leftSpan = b.timeMs - a.timeMs;
      final rightSpan = c.timeMs - b.timeMs;
      if (leftSpan <= 0 ||
          rightSpan <= 0 ||
          leftSpan > maxGapMs ||
          rightSpan > maxGapMs) {
        continue;
      }

      final totalSpan = leftSpan + rightSpan;
      double mix(double before, double current, double after) {
        final expected =
            before * rightSpan / totalSpan + after * leftSpan / totalSpan;
        return current * 0.5 + expected * 0.5;
      }

      points[i] = TrackPoint(
        b.timeMs,
        BoundingBox(
          x: mix(a.box.x, b.box.x, c.box.x),
          y: mix(a.box.y, b.box.y, c.box.y),
          width: mix(a.box.width, b.box.width, c.box.width),
          height: mix(a.box.height, b.box.height, c.box.height),
        ),
        b.camX,
        b.camY,
      );
    }
  }

  /// Posisi kotak pada [timeMs], diinterpolasi halus antar frame terdekat.
  /// Mengembalikan null jika objek tidak ada pada waktu itu.
  BoundingBox? boxAt(int timeMs, int toleranceMs) {
    if (points.isEmpty) return null;
    final first = points.first;
    final last = points.last;
    if (timeMs < first.timeMs - toleranceMs ||
        timeMs > last.timeMs + toleranceMs) {
      return null;
    }
    if (timeMs <= first.timeMs) return first.box;
    if (timeMs >= last.timeMs) return last.box;

    // Binary search: cari i dengan points[i].timeMs <= timeMs < points[i+1].
    var low = 0;
    var high = points.length - 1;
    while (high - low > 1) {
      final mid = (low + high) >> 1;
      if (points[mid].timeMs <= timeMs) {
        low = mid;
      } else {
        high = mid;
      }
    }
    final a = points[low];
    final b = points[high];
    final span = b.timeMs - a.timeMs;
    if (span <= 0) return a.box;
    final previous =
        low > 0 && a.timeMs - points[low - 1].timeMs <= _maxSmoothingGapMs
        ? points[low - 1]
        : null;
    final next =
        high + 1 < points.length &&
            points[high + 1].timeMs - b.timeMs <= _maxSmoothingGapMs
        ? points[high + 1]
        : null;
    final t = (timeMs - a.timeMs) / span;

    double interpolate(
      double startValue,
      double endValue,
      double? previousValue,
      double? nextValue,
    ) {
      if (span > _maxSmoothingGapMs) {
        return startValue + (endValue - startValue) * t;
      }

      final secant = (endValue - startValue) / span;
      if (secant == 0) return startValue;

      var startTangent = secant;
      if (previous != null && previousValue != null) {
        startTangent =
            (endValue - previousValue) / (b.timeMs - previous.timeMs);
      }
      var endTangent = secant;
      if (next != null && nextValue != null) {
        endTangent = (nextValue - startValue) / (next.timeMs - a.timeMs);
      }
      if (startTangent * secant <= 0) startTangent = 0;
      if (endTangent * secant <= 0) endTangent = 0;

      final startRatio = startTangent / secant;
      final endRatio = endTangent / secant;
      final ratioLength = math.sqrt(
        startRatio * startRatio + endRatio * endRatio,
      );
      if (ratioLength > 3) {
        final scale = 3 / ratioLength;
        startTangent *= scale;
        endTangent *= scale;
      }

      final t2 = t * t;
      final t3 = t2 * t;
      final value =
          (2 * t3 - 3 * t2 + 1) * startValue +
          (t3 - 2 * t2 + t) * span * startTangent +
          (-2 * t3 + 3 * t2) * endValue +
          (t3 - t2) * span * endTangent;
      return value
          .clamp(math.min(startValue, endValue), math.max(startValue, endValue))
          .toDouble();
    }

    return BoundingBox(
      x: interpolate(a.box.x, b.box.x, previous?.box.x, next?.box.x),
      y: interpolate(a.box.y, b.box.y, previous?.box.y, next?.box.y),
      width: interpolate(
        a.box.width,
        b.box.width,
        previous?.box.width,
        next?.box.width,
      ),
      height: interpolate(
        a.box.height,
        b.box.height,
        previous?.box.height,
        next?.box.height,
      ),
    );
  }
}

class _Pair {
  const _Pair(this.iou, this.trackIndex, this.detectionIndex);

  final double iou;
  final int trackIndex;
  final int detectionIndex;
}

class OfflineTracker {
  const OfflineTracker._();

  /// Pencocokan dua tahap (ide ByteTrack): deteksi yakin dulu, lalu deteksi
  /// lemah hanya untuk meneruskan jejak yang sudah ada.
  static List<TrackedObject> build(
    List<FrameDetections> frames, {
    double highScore = 0.3,
    double singleDetectionConfidence = 0.75,
    double minPersonConfidence = 0.75,
    int maxGapMs = 1000,
    int minPoints = 3,
  }) {
    final active = <TrackedObject>[];
    final all = <TrackedObject>[];
    var nextId = 1;
    var camX = 0.0, camY = 0.0;
    var previous = <DetectionResult>[];

    for (final frame in frames) {
      final detections = frame.detections;
      final shift = _cameraShift(previous, detections);
      camX += shift.x;
      camY += shift.y;
      previous = detections;
      active.removeWhere((a) => frame.timeMs - a.points.last.timeMs > maxGapMs);

      final usedTracks = <int>{};
      final usedDetections = <int>{};
      for (final strong in [true, false]) {
        final pairs = <_Pair>[];
        for (var t = 0; t < active.length; t++) {
          if (usedTracks.contains(t)) continue;
          final p = active[t].predictAt(frame.timeMs, camX, camY);
          for (var d = 0; d < detections.length; d++) {
            final det = detections[d];
            if ((det.confidence >= highScore) != strong) continue;
            final iou = _iou(p, det.box);
            final sameLabel = det.label == active[t].label;
            var score = iou >= (sameLabel ? 0.15 : 0.4) ? iou : 0.0;
            // Objek kecil/cepat bisa tidak tumpang tindih: pakai jarak pusat.
            if (score == 0 && strong && sameLabel) {
              final dx = p.x + p.width / 2 - det.box.x - det.box.width / 2;
              final dy = p.y + p.height / 2 - det.box.y - det.box.height / 2;
              final dist = math.sqrt(dx * dx + dy * dy);
              final limit = 0.6 * math.max(p.width, p.height);
              if (dist < limit) score = 0.1 * (1 - dist / limit);
            }
            if (score > 0) pairs.add(_Pair(score, t, d));
          }
        }
        pairs.sort((a, b) => b.iou.compareTo(a.iou));
        for (final pair in pairs) {
          if (usedTracks.contains(pair.trackIndex) ||
              usedDetections.contains(pair.detectionIndex)) {
            continue;
          }
          usedTracks.add(pair.trackIndex);
          usedDetections.add(pair.detectionIndex);
          active[pair.trackIndex].add(
            frame.timeMs,
            detections[pair.detectionIndex],
            camX,
            camY,
          );
        }
      }

      for (var d = 0; d < detections.length; d++) {
        if (usedDetections.contains(d) ||
            detections[d].confidence < highScore) {
          continue;
        }
        final track = TrackedObject(nextId++)
          ..add(frame.timeMs, detections[d], camX, camY);
        active.add(track);
        all.add(track);
      }
    }

    final result = all.where((track) {
      if (track.label == 'orang') {
        return track.countForLabel('orang') >= minPoints &&
            track.confidence >= minPersonConfidence;
      }
      return track.points.length >= minPoints ||
          track.confidence >= singleDetectionConfidence;
    }).toList();
    for (final track in result) {
      track.smooth();
    }
    return result;
  }

  /// Median geseran objek antar frame = perkiraan gerak kamera.
  static ({double x, double y}) _cameraShift(
    List<DetectionResult> before,
    List<DetectionResult> now,
  ) {
    final xs = <double>[], ys = <double>[];
    for (final a in before) {
      var best = 0.1 * 0.1;
      double? bx, by;
      for (final b in now) {
        if (a.label != b.label) continue;
        final dx = b.box.x + b.box.width / 2 - a.box.x - a.box.width / 2;
        final dy = b.box.y + b.box.height / 2 - a.box.y - a.box.height / 2;
        if (dx * dx + dy * dy < best) {
          best = dx * dx + dy * dy;
          bx = dx;
          by = dy;
        }
      }
      if (bx != null) {
        xs.add(bx);
        ys.add(by!);
      }
    }
    if (xs.length < 4) return (x: 0.0, y: 0.0);
    xs.sort();
    ys.sort();
    return (x: xs[xs.length ~/ 2], y: ys[ys.length ~/ 2]);
  }

  static double _iou(BoundingBox a, BoundingBox b) {
    final left = math.max(a.x, b.x);
    final top = math.max(a.y, b.y);
    final right = math.min(a.right, b.right);
    final bottom = math.min(a.bottom, b.bottom);
    final w = right - left;
    final h = bottom - top;
    if (w <= 0 || h <= 0) return 0;
    final inter = w * h;
    final union = a.width * a.height + b.width * b.height - inter;
    return union <= 0 ? 0 : inter / union;
  }
}
