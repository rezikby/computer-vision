import 'dart:async';
import 'dart:isolate';

import 'package:flutter/services.dart';

import '../models/bounding_box.dart';
import '../models/detection_result.dart';
import 'yolo_detector.dart';

/// Menjalankan [YoloDetector] di isolate terpisah supaya UI tidak membeku
/// saat model bekerja. Permintaan diproses satu per satu, berurutan.
class DetectorWorker {
  DetectorWorker._(
    this._isolate,
    this._commands,
    this._responses,
    this.inputSize,
    this.accelerator,
  );

  final Isolate _isolate;
  final SendPort _commands;
  final ReceivePort _responses;

  /// Sisi terpanjang input model (mis. 640).
  final int inputSize;

  /// 'GPU' atau 'CPU' (yang benar-benar dipakai di dalam isolate).
  final String accelerator;

  final Map<int, Completer<List<DetectionResult>>> _pending = {};
  int _nextId = 0;
  bool _closed = false;

  /// Skor tertinggi per kelas yang pernah dilihat model (untuk diagnosis).
  Map<String, double> classMaxScores = const {};

  static Future<DetectorWorker> start({
    double confidenceThreshold = 0.5,
    double iouThreshold = 0.45,
    double crossClassIou = 1.0,
    double minBoxFraction = 0.008,
    int threads = 2,
    bool useGpu = false,
  }) async {
    final token = RootIsolateToken.instance;
    if (token == null) {
      throw StateError('RootIsolateToken tidak tersedia');
    }

    DetectorWorker? worker;
    final ready = Completer<_Ready>();
    final responses = ReceivePort();
    responses.listen((message) {
      if (message is _Ready) {
        if (!ready.isCompleted) ready.complete(message);
      } else if (message is _Failed) {
        if (!ready.isCompleted) {
          ready.completeError(StateError(message.message));
        }
      } else if (message is _DetectResponse) {
        worker?._handle(message);
      }
    });

    final isolate = await Isolate.spawn(
      _entry,
      _InitMessage(
        token: token,
        reply: responses.sendPort,
        confidenceThreshold: confidenceThreshold,
        iouThreshold: iouThreshold,
        crossClassIou: crossClassIou,
        minBoxFraction: minBoxFraction,
        threads: threads,
        useGpu: useGpu,
      ),
    );

    try {
      final info = await ready.future.timeout(const Duration(seconds: 90));
      worker = DetectorWorker._(
        isolate,
        info.commands,
        responses,
        info.inputSize,
        info.accelerator,
      );
      return worker;
    } catch (_) {
      isolate.kill(priority: Isolate.immediate);
      responses.close();
      rethrow;
    }
  }

  /// Menganalisis satu frame (JPEG/PNG). Hasil: koordinat ternormalisasi 0..1.
  Future<List<DetectionResult>> detect(Uint8List encodedFrame) {
    if (_closed) return Future.value(const []);
    final id = _nextId++;
    final completer = Completer<List<DetectionResult>>();
    _pending[id] = completer;
    _commands.send(
      _DetectRequest(id, TransferableTypedData.fromList([encodedFrame])),
    );
    return completer.future;
  }

  void _handle(_DetectResponse response) {
    final completer = _pending.remove(response.id);
    if (completer == null) return;
    if (response.error != null) {
      completer.completeError(StateError(response.error!));
      return;
    }
    if (response.scores != null) classMaxScores = response.scores!;
    completer.complete([
      for (final row in response.rows!)
        DetectionResult(
          label: row[0] as String,
          confidence: row[1] as double,
          box: BoundingBox(
            x: row[2] as double,
            y: row[3] as double,
            width: row[4] as double,
            height: row[5] as double,
          ),
        ),
    ]);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _commands.send('close');
    for (final completer in _pending.values) {
      if (!completer.isCompleted) completer.complete(const []);
    }
    _pending.clear();
    // Beri waktu isolate menutup interpreter sebelum dihentikan paksa.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    _isolate.kill(priority: Isolate.immediate);
    _responses.close();
  }
}

// Pesan antar isolate

class _InitMessage {
  const _InitMessage({
    required this.token,
    required this.reply,
    required this.confidenceThreshold,
    required this.iouThreshold,
    required this.crossClassIou,
    required this.minBoxFraction,
    required this.threads,
    required this.useGpu,
  });

  final RootIsolateToken token;
  final SendPort reply;
  final double confidenceThreshold;
  final double iouThreshold;
  final double crossClassIou;
  final double minBoxFraction;
  final int threads;
  final bool useGpu;
}

class _Ready {
  const _Ready(this.commands, this.inputSize, this.accelerator);

  final SendPort commands;
  final int inputSize;
  final String accelerator;
}

class _Failed {
  const _Failed(this.message);

  final String message;
}

class _DetectRequest {
  const _DetectRequest(this.id, this.data);

  final int id;
  final TransferableTypedData data;
}

class _DetectResponse {
  const _DetectResponse(this.id, {this.rows, this.scores, this.error});

  final int id;
  final List<List<Object>>? rows;
  final Map<String, double>? scores;
  final String? error;
}

// ---------------------------------------------------------------------------
// Kode yang berjalan di dalam isolate
// ---------------------------------------------------------------------------

Future<void> _entry(_InitMessage init) async {
  BackgroundIsolateBinaryMessenger.ensureInitialized(init.token);

  final detector = YoloDetector(
    confidenceThreshold: init.confidenceThreshold,
    iouThreshold: init.iouThreshold,
    crossClassIou: init.crossClassIou,
    minBoxFraction: init.minBoxFraction,
    threads: init.threads,
    useGpu: init.useGpu,
  );
  try {
    await detector.initialize();
  } catch (error) {
    init.reply.send(_Failed('$error'));
    return;
  }

  final commands = ReceivePort();
  init.reply.send(
    _Ready(commands.sendPort, detector.inputSize, detector.accelerator),
  );

  await for (final message in commands) {
    if (message is _DetectRequest) {
      try {
        final bytes = message.data.materialize().asUint8List();
        final results = detector.detect(bytes);
        init.reply.send(
          _DetectResponse(
            message.id,
            rows: [
              for (final d in results)
                <Object>[
                  d.label,
                  d.confidence,
                  d.box.x,
                  d.box.y,
                  d.box.width,
                  d.box.height,
                ],
            ],
            scores: detector.classMaxScores,
          ),
        );
      } catch (error) {
        init.reply.send(_DetectResponse(message.id, error: '$error'));
      }
    } else if (message == 'close') {
      detector.dispose();
      commands.close();
      break;
    }
  }
}
