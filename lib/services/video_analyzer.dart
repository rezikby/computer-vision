import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/detection_result.dart';
import 'offline_tracker.dart';

/// Mengambil beberapa frame sekaligus pada waktu [timesMs] (milidetik video).
/// Elemen null = frame gagal diambil.
typedef FrameFetcher = Future<List<Uint8List?>> Function(List<int> timesMs);

/// Menjalankan model pada satu frame (JPEG/PNG).
typedef FrameDetector = Future<List<DetectionResult>> Function(Uint8List frame);

class AnalyzerConfig {
  const AnalyzerConfig({
    this.minFps = 2,
    this.maxFps = 5,
    this.initialFps = 3,
    this.budgetRatio = 0.6,
    this.minBudgetSec = 6,
    this.maxBudgetSec = 45,
    this.batchSize = 1,
    this.maxFrames = 300,
  }) : assert(batchSize > 0),
       assert(maxFrames > 0);

  /// Batas bawah dan atas jumlah frame yang dianalisis per detik video.
  final double minFps;
  final double maxFps;

  /// Kecepatan awal sebelum kecepatan perangkat diketahui.
  final double initialFps;

  /// Target lama analisis sebagai bagian dari durasi video (0.6 = 60%),
  /// dibatasi antara [minBudgetSec] dan [maxBudgetSec] detik. Jika perangkat
  /// lambat, jumlah frame per detik diturunkan otomatis (sampai [minFps]).
  final double budgetRatio;
  final double minBudgetSec;
  final double maxBudgetSec;

  /// Jumlah frame yang diambil sekali jalan.
  final int batchSize;

  /// Batas maksimum sampel agar video panjang tidak menghabiskan banyak RAM.
  final int maxFrames;
}

class AnalysisProgress {
  const AnalysisProgress({
    required this.coveredMs,
    required this.durationMs,
    required this.frames,
    required this.etaSeconds,
  });

  final int coveredMs;
  final int durationMs;
  final int frames;

  /// Perkiraan sisa waktu analisis, null jika belum cukup data.
  final int? etaSeconds;

  double get fraction =>
      durationMs <= 0 ? 0 : (coveredMs / durationMs).clamp(0.0, 1.0).toDouble();
}

class AnalysisResult {
  const AnalysisResult({
    required this.frames,
    required this.cancelled,
    required this.duplicates,
    required this.elapsed,
    this.error,
  });

  final List<FrameDetections> frames;
  final bool cancelled;

  /// Jumlah frame kembar yang dilewati.
  final int duplicates;
  final Duration elapsed;

  /// Terisi jika tidak ada satu frame pun yang berhasil dianalisis.
  final String? error;
}

/// Menganalisis video satu kali dari awal sampai akhir dengan jumlah sampel
/// yang menyesuaikan kecepatan perangkat dan batas memori.
class VideoAnalyzer {
  VideoAnalyzer({
    required this.durationMs,
    required this.fetch,
    required this.detect,
    this.config = const AnalyzerConfig(),
    this.onProgress,
  });

  final int durationMs;
  final FrameFetcher fetch;
  final FrameDetector detect;
  final AnalyzerConfig config;
  final void Function(AnalysisProgress progress)? onProgress;

  bool _cancelled = false;

  /// Hentikan analisis; hasil yang sudah ada tetap dikembalikan.
  void cancel() => _cancelled = true;

  double get _budgetSec => (durationMs / 1000 * config.budgetRatio)
      .clamp(config.minBudgetSec, config.maxBudgetSec)
      .toDouble();

  int _stepFor(double fps) => (1000 / fps).round().clamp(1, 1 << 30);

  int get _minimumSampleStepMs => (durationMs / config.maxFrames).ceil();

  Future<AnalysisResult> run() async {
    final clock = Stopwatch()..start();
    final frames = <FrameDetections>[];
    if (durationMs <= 0) {
      return AnalysisResult(
        frames: frames,
        cancelled: false,
        duplicates: 0,
        elapsed: clock.elapsed,
        error: 'Durasi video tidak diketahui',
      );
    }

    var nextMs = 0;
    var stepMs = _stepFor(config.initialFps);
    var requested = 0;
    var duplicates = 0;
    var detectFailures = 0;
    String? fetchError;
    String? detectError;
    Uint8List? previous;

    List<int> takeBatch() {
      final times = <int>[];
      while (times.length < config.batchSize && nextMs < durationMs) {
        times.add(nextMs);
        nextMs += stepMs < _minimumSampleStepMs ? _minimumSampleStepMs : stepMs;
      }
      return times;
    }

    Future<List<Uint8List?>> fetchSafe(List<int> times) async {
      try {
        final result = await fetch(times);
        return [
          for (var i = 0; i < times.length; i++)
            i < result.length ? result[i] : null,
        ];
      } catch (error, stackTrace) {
        if (fetchError == null) {
          fetchError = '$error';
          debugPrint(
            'Gagal mengambil frame pada ${times.first} ms: '
            '$error\n$stackTrace',
          );
        }
        return List<Uint8List?>.filled(times.length, null);
      }
    }

    Future<List<DetectionResult>?> detectSafe(Uint8List bytes) async {
      try {
        return await detect(bytes);
      } catch (error) {
        detectError ??= '$error';
        detectFailures++;
        return null;
      }
    }

    var times = takeBatch();
    while (times.isNotEmpty) {
      if (_cancelled) break;
      final batchTimes = times;
      final bytesList = await fetchSafe(batchTimes);
      for (var i = 0; i < batchTimes.length; i++) {
        final bytes = bytesList[i];
        if (bytes == null || bytes.isEmpty) continue;
        if (previous != null && _sameBytes(previous, bytes)) {
          duplicates++;
          continue;
        }
        previous = bytes;
        final detections = await detectSafe(bytes);
        if (detections != null) {
          frames.add(FrameDetections(batchTimes[i], detections));
        }
      }

      requested += batchTimes.length;
      _report(clock, frames.length, batchTimes.last);
      if (_cancelled) break;
      stepMs = _adaptStep(clock, requested, nextMs, stepMs);
      times = takeBatch();
    }

    String? error;
    if (frames.isEmpty && !_cancelled) {
      error = detectFailures > 0
          ? 'Deteksi gagal: $detectError'
          : fetchError != null
          ? 'Gagal mengambil frame: $fetchError'
          : 'Tidak ada frame yang bisa dibaca dari video ini';
    }
    return AnalysisResult(
      frames: frames,
      cancelled: _cancelled,
      duplicates: duplicates,
      elapsed: clock.elapsed,
      error: error,
    );
  }

  /// Menyesuaikan jarak antar frame agar total analisis masuk anggaran waktu.
  int _adaptStep(Stopwatch clock, int requested, int nextMs, int currentStep) {
    if (requested < config.batchSize) return currentStep;
    final remainingVideoSec = (durationMs - nextMs) / 1000;
    if (remainingVideoSec <= 0) return currentStep;

    final elapsedSec = clock.elapsedMilliseconds / 1000;
    final perFrameSec = elapsedSec / requested;
    final remainingBudget = _budgetSec - elapsedSec;
    final fps = remainingBudget <= 0 || perFrameSec <= 0
        ? config.minFps
        : remainingBudget / (perFrameSec * remainingVideoSec);
    return _stepFor(fps.clamp(config.minFps, config.maxFps).toDouble());
  }

  void _report(Stopwatch clock, int frameCount, int coveredMs) {
    final callback = onProgress;
    if (callback == null) return;
    final fraction = (coveredMs / durationMs).clamp(0.0, 1.0);
    final elapsedSec = clock.elapsedMilliseconds / 1000;
    final eta = fraction >= 0.05
        ? (elapsedSec * (1 - fraction) / fraction).ceil()
        : null;
    callback(
      AnalysisProgress(
        coveredMs: coveredMs,
        durationMs: durationMs,
        frames: frameCount,
        etaSeconds: eta,
      ),
    );
  }

  static bool _sameBytes(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
