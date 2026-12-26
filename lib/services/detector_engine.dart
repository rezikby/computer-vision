import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/detection_result.dart';
import 'detector_worker.dart';
import 'yolo_detector.dart';

/// Menyiapkan model deteksi: di isolate terpisah, atau di thread utama
/// sebagai cadangan.
class DetectorEngine {
  static const double _confidenceThreshold = 0.65;
  static const double _iouThreshold = 0.45;
  static const double _crossClassIou = 1.0;

  /// Coba GPU (Android). Dipakai hanya jika hasilnya terbukti sama dengan CPU
  /// dan lebih cepat; selain itu otomatis CPU.
  static const bool _useGpu = false;

  DetectorWorker? _worker;
  YoloDetector? _mainDetector;
  bool _disposed = false;
  int inputSize = 640;

  String get accelerator =>
      _worker?.accelerator ?? _mainDetector?.accelerator ?? 'CPU';

  /// Mengembalikan pesan kesalahan, atau null jika model siap.
  Future<String?> initialize() async {
    try {
      try {
        final worker = await DetectorWorker.start(
          confidenceThreshold: _confidenceThreshold,
          iouThreshold: _iouThreshold,
          crossClassIou: _crossClassIou,
          useGpu: _useGpu,
        );
        _worker = worker;
        inputSize = worker.inputSize;
        debugPrint('Deteksi di isolate terpisah (${worker.accelerator})');
      } catch (error) {
        debugPrint('Isolate gagal ($error); memakai thread utama');
        final detector = YoloDetector(
          confidenceThreshold: _confidenceThreshold,
          iouThreshold: _iouThreshold,
          crossClassIou: _crossClassIou,
          useGpu: _useGpu,
        );
        await detector.initialize();
        _mainDetector = detector;
        inputSize = detector.inputSize;
      }
      // Layar sudah ditutup saat model masih dimuat.
      if (_disposed) _release();
      return null;
    } catch (error, stackTrace) {
      debugPrint('Gagal memuat model deteksi: $error\n$stackTrace');
      return 'Gagal memuat model deteksi: $error';
    }
  }

  Future<List<DetectionResult>> detect(Uint8List bytes) async {
    final worker = _worker;
    if (worker != null) return worker.detect(bytes);
    final detector = _mainDetector;
    if (detector == null) throw StateError('Model deteksi belum siap');
    return detector.detect(bytes);
  }

  void dispose() {
    _disposed = true;
    _release();
  }

  void _release() {
    unawaited(_worker?.close());
    _mainDetector?.dispose();
    _worker = null;
    _mainDetector = null;
  }
}
