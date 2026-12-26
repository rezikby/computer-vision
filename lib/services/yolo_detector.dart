import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

import '../models/detection_result.dart';
import 'yolo_postprocess.dart';
import 'yolo_preprocess.dart';

/// Satu interpreter TFLite beserta tensor input/output-nya.
class _Engine {
  _Engine({
    required this.name,
    required this.interpreter,
    required this.input,
    required this.output,
    this.delegate,
  });

  final String name;
  final Interpreter interpreter;
  final Tensor input;
  final Tensor output;
  Delegate? delegate;

  void close() {
    interpreter.close();
    delegate?.delete();
    delegate = null;
  }
}

/// Detektor objek YOLOv8/v11 berbasis TFLite.
///
/// - Frame dikirim dalam bentuk JPEG/PNG; hasilnya kotak dengan koordinat
///   ternormalisasi (0..1) terhadap frame tersebut.
/// - Di Android, GPU dipakai hanya jika terbukti menghasilkan keluaran yang
///   sama dengan CPU dan lebih cepat; selain itu otomatis memakai CPU.
class YoloDetector {
  YoloDetector({
    this.confidenceThreshold = 0.5,
    this.iouThreshold = 0.45,
    this.crossClassIou = 1.0,
    this.minBoxFraction = 0.008,
    this.threads = 2,
    this.useGpu = false,
    this.verbose = false,
  });

  /// Skor minimum sebuah deteksi.
  final double confidenceThreshold;

  /// Duplikat dengan kelas sama dibuang jika IoU di atas ini.
  final double iouThreshold;

  /// Duplikat dengan kelas berbeda (mis. mobil/truk) dibuang jika IoU di
  /// atas ini. Isi 1.0 untuk mematikan.
  final double crossClassIou;

  /// Kotak yang lebih kecil dari sekian bagian frame dibuang (noise).
  final double minBoxFraction;

  /// Jumlah thread CPU.
  final int threads;

  /// Coba GPU (Android) dan pakai hanya jika lolos pemeriksaan.
  final bool useGpu;

  /// true = cetak log untuk setiap frame (debugging).
  final bool verbose;

  late final YoloPostProcessor _post;
  late final int _inputWidth;
  late final int _inputHeight;
  late final bool _channelFirstInput;
  late final bool _channelFirstOutput;
  late final int _candidateCount;
  late final bool _inputIsFloat;
  Uint8List? _inputLut;

  _Engine? _engine;
  _Engine? _fallback;
  bool _isInitialized = false;
  bool _isDisposed = false;

  /// Sisi terpanjang input model (mis. 640). Hanya valid setelah initialize().
  int get inputSize => _inputWidth > _inputHeight ? _inputWidth : _inputHeight;

  /// 'GPU' atau 'CPU'.
  String get accelerator => _engine?.name ?? 'none';

  /// Skor tertinggi per kelas yang pernah dilihat (untuk diagnosis).
  Map<String, double> get classMaxScores =>
      _isInitialized ? _post.classMaxScores : const {};

  Future<void> initialize() async {
    final labels = (await rootBundle.loadString('assets/models/labels.txt'))
        .split('\n')
        .map((label) => label.trim())
        .where((label) => label.isNotEmpty)
        .toList(growable: false);

    final cpu = await _createEngine(gpu: false);
    if (_isDisposed) {
      cpu.close();
      return;
    }
    _readModelShapes(cpu, labels.length);
    _post = YoloPostProcessor(
      labels: labels,
      confidenceThreshold: confidenceThreshold,
      iouThreshold: iouThreshold,
      crossClassIou: crossClassIou,
      minBoxFraction: minBoxFraction,
    );

    var chosen = cpu;
    _Engine? fallback;
    if (useGpu && Platform.isAndroid) {
      _Engine? gpu;
      try {
        gpu = await _createEngine(gpu: true);
        final verdict = _compareEngines(cpu, gpu);
        debugPrint(
          'YOLO GPU vs CPU: ${verdict.gpuMs.toStringAsFixed(0)} ms vs '
          '${verdict.cpuMs.toStringAsFixed(0)} ms, selisih maks '
          '${verdict.maxDiff.toStringAsFixed(4)}, rata-rata '
          '${verdict.meanDiff.toStringAsFixed(5)} -> '
          '${verdict.useGpu ? 'pakai GPU' : 'pakai CPU'}',
        );
        if (verdict.useGpu) {
          chosen = gpu;
          fallback = cpu;
        } else {
          gpu.close();
        }
      } catch (error) {
        debugPrint('GPU tidak tersedia, memakai CPU: $error');
        gpu?.close();
      }
    }

    if (_isDisposed) {
      chosen.close();
      fallback?.close();
      return;
    }
    _engine = chosen;
    _fallback = fallback;
    _isInitialized = true;
    debugPrint(
      'YOLO siap: ${chosen.name}, input '
      '${_inputWidth}x$_inputHeight, ${labels.length} kelas',
    );
  }

  Future<_Engine> _createEngine({required bool gpu}) async {
    final options = InterpreterOptions()..threads = threads;
    Delegate? delegate;
    try {
      if (gpu) {
        final gpuOptions = GpuDelegateOptionsV2(isPrecisionLossAllowed: true);
        try {
          delegate = GpuDelegateV2(options: gpuOptions);
        } finally {
          gpuOptions.delete();
        }
        options.addDelegate(delegate);
      }
      final interpreter = await Interpreter.fromAsset(
        'assets/models/model.tflite',
        options: options,
      );
      interpreter.allocateTensors();
      final engine = _Engine(
        name: gpu ? 'GPU' : 'CPU',
        interpreter: interpreter,
        input: interpreter.getInputTensor(0),
        output: interpreter.getOutputTensor(0),
        delegate: delegate,
      );
      delegate = null; // sekarang dimiliki oleh engine
      return engine;
    } finally {
      options.delete();
      delegate?.delete();
    }
  }

  void _readModelShapes(_Engine engine, int labelCount) {
    final inputShape = engine.input.shape;
    final outputShape = engine.output.shape;
    debugPrint(
      'YOLO model: input=$inputShape ${engine.input.type}, '
      'output=$outputShape ${engine.output.type}, labels=$labelCount',
    );
    if (inputShape.length != 4 || inputShape[0] != 1) {
      throw StateError('Bentuk input model tidak didukung: $inputShape');
    }
    final channelFirst = inputShape[1] == 3;
    if (!channelFirst && inputShape[3] != 3) {
      throw StateError('Bentuk input model tidak didukung: $inputShape');
    }
    final channels = labelCount + 4;
    if (outputShape.length != 3 ||
        (outputShape[1] != channels && outputShape[2] != channels)) {
      throw StateError(
        'Bentuk output model ($outputShape) tidak cocok dengan jumlah label '
        '($labelCount; seharusnya $channels kanal)',
      );
    }

    _channelFirstInput = channelFirst;
    _inputHeight = channelFirst ? inputShape[2] : inputShape[1];
    _inputWidth = channelFirst ? inputShape[3] : inputShape[2];
    _channelFirstOutput = outputShape[1] == channels;
    _candidateCount = outputShape[_channelFirstOutput ? 2 : 1];

    final type = engine.input.type;
    _inputIsFloat = type == TensorType.float32;
    if (!_inputIsFloat) {
      if (type != TensorType.uint8 && type != TensorType.int8) {
        throw StateError('Tipe input model tidak didukung: $type');
      }
      final params = engine.input.params;
      final lut = Uint8List(256);
      for (var v = 0; v < 256; v++) {
        lut[v] = _quantize(v, type, params.scale, params.zeroPoint);
      }
      _inputLut = lut;
    }
  }

  static int _quantize(int value, TensorType type, double scale, int zero) {
    if (type == TensorType.int8) {
      if (scale <= 0) throw StateError('Skala kuantisasi input tidak valid');
      final q = (value / 255 / scale + zero).round().clamp(-128, 127);
      return q & 0xff;
    }
    if (scale > 0) {
      return (value / 255 / scale + zero).round().clamp(0, 255);
    }
    return value;
  }

  /// Membandingkan GPU dengan CPU pada input uji yang sama: GPU hanya dipakai
  /// jika keluarannya praktis identik DAN lebih cepat.
  ({double cpuMs, double gpuMs, double maxDiff, double meanDiff, bool useGpu})
  _compareEngines(_Engine cpu, _Engine gpu) {
    if (!_inputIsFloat ||
        cpu.output.type != TensorType.float32 ||
        gpu.output.type != TensorType.float32) {
      return (cpuMs: 0, gpuMs: 0, maxDiff: 0, meanDiff: 0, useGpu: false);
    }
    final noise = Float32List(_inputWidth * _inputHeight * 3);
    var seed = 12345;
    for (var i = 0; i < noise.length; i++) {
      seed = (seed * 1664525 + 1013904223) & 0xFFFFFFFF;
      noise[i] = ((seed >> 8) & 0xFFFF) / 65535.0;
    }
    final bytes = noise.buffer.asUint8List();

    var cpuOut = _run(cpu, bytes);
    var gpuOut = _run(gpu, bytes); // pemanasan
    const rounds = 3;
    var clock = Stopwatch()..start();
    for (var i = 0; i < rounds; i++) {
      cpuOut = _run(cpu, bytes);
    }
    final cpuMs = clock.elapsedMicroseconds / 1000 / rounds;
    clock = Stopwatch()..start();
    for (var i = 0; i < rounds; i++) {
      gpuOut = _run(gpu, bytes);
    }
    final gpuMs = clock.elapsedMicroseconds / 1000 / rounds;

    var maxDiff = 0.0;
    var sum = 0.0;
    final n = cpuOut.length < gpuOut.length ? cpuOut.length : gpuOut.length;
    for (var i = 0; i < n; i++) {
      final d = (cpuOut[i] - gpuOut[i]).abs();
      if (d.isNaN) {
        maxDiff = double.infinity;
        break;
      }
      if (d > maxDiff) maxDiff = d;
      sum += d;
    }
    final meanDiff = n == 0 ? double.infinity : sum / n;
    final ok = maxDiff < 0.1 && meanDiff < 0.005 && gpuMs < cpuMs * 0.85;
    return (
      cpuMs: cpuMs,
      gpuMs: gpuMs,
      maxDiff: maxDiff,
      meanDiff: meanDiff,
      useGpu: ok,
    );
  }

  /// Menjalankan model pada satu frame (JPEG/PNG).
  List<DetectionResult> detect(Uint8List encodedFrame) {
    if (!_isInitialized || _isDisposed) {
      throw StateError('Model deteksi belum siap');
    }
    final source = img.decodeImage(encodedFrame);
    if (source == null) {
      throw const FormatException('Frame video tidak dapat dibaca');
    }

    final plan = LetterboxPlan.fit(
      sourceWidth: source.width,
      sourceHeight: source.height,
      inputWidth: _inputWidth,
      inputHeight: _inputHeight,
    );
    // Frame dari pengambil thumbnail sudah sebesar input model, jadi biasanya
    // tidak perlu resize sama sekali.
    final resized = plan.needsResize
        ? img.copyResize(
            source,
            width: plan.resizedWidth,
            height: plan.resizedHeight,
            interpolation: img.Interpolation.linear,
          )
        : source;
    final rgb = resized.getBytes(order: img.ChannelOrder.rgb);

    final inputBytes = _inputIsFloat
        ? YoloPreprocessor.toFloatTensor(
            rgb: rgb,
            plan: plan,
            channelFirst: _channelFirstInput,
          ).buffer.asUint8List()
        : YoloPreprocessor.toQuantizedTensor(
            rgb: rgb,
            plan: plan,
            channelFirst: _channelFirstInput,
            lut: _inputLut!,
          );

    final output = _infer(inputBytes);
    final detections = _post.decode(
      output: output,
      candidateCount: _candidateCount,
      channelFirst: _channelFirstOutput,
      plan: plan,
    );
    if (verbose) {
      debugPrint(
        'YOLO ${source.width}x${source.height} -> ${detections.length} deteksi '
        '(${_engine?.name})',
      );
    }
    return detections;
  }

  Float32List _infer(Uint8List inputBytes) {
    final engine = _engine!;
    try {
      return _run(engine, inputBytes);
    } catch (error) {
      final fallback = _fallback;
      if (fallback == null) rethrow;
      debugPrint('Inferensi ${engine.name} gagal ($error); beralih ke CPU');
      _engine = fallback;
      _fallback = null;
      engine.close();
      return _run(fallback, inputBytes);
    }
  }

  Float32List _run(_Engine engine, Uint8List inputBytes) {
    engine.input.data = inputBytes;
    engine.interpreter.invoke();
    return _toFloats(engine.output.data, engine.output);
  }

  /// Membaca output float tanpa salinan; output terkuantisasi dikonversi.
  Float32List _toFloats(Uint8List raw, Tensor output) {
    final type = output.type;
    if (type == TensorType.float32) {
      if (raw.lengthInBytes % 4 != 0) {
        throw StateError('Panjang output float32 tidak valid');
      }
      if (raw.offsetInBytes % 4 == 0) {
        return Float32List.view(
          raw.buffer,
          raw.offsetInBytes,
          raw.lengthInBytes ~/ 4,
        );
      }
      return Uint8List.fromList(raw).buffer.asFloat32List();
    }
    final params = output.params;
    final scale = params.scale;
    final zero = params.zeroPoint;
    final out = Float32List(raw.length);
    if (type == TensorType.int8) {
      final ints = raw.buffer.asInt8List(raw.offsetInBytes, raw.lengthInBytes);
      for (var i = 0; i < ints.length; i++) {
        out[i] = scale > 0 ? (ints[i] - zero) * scale : ints[i].toDouble();
      }
      return out;
    }
    if (type == TensorType.uint8) {
      for (var i = 0; i < raw.length; i++) {
        out[i] = scale > 0 ? (raw[i] - zero) * scale : raw[i].toDouble();
      }
      return out;
    }
    throw StateError('Tipe output model tidak didukung: $type');
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _isInitialized = false;
    _engine?.close();
    _fallback?.close();
    _engine = null;
    _fallback = null;
  }
}
