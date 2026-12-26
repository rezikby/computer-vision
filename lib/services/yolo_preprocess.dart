import 'dart:math' as math;
import 'dart:typed_data';

/// Rencana letterbox: bagaimana frame sumber ditempatkan ke dalam input model
/// tanpa merusak rasio aspek (sisanya diisi abu-abu).
class LetterboxPlan {
  const LetterboxPlan({
    required this.sourceWidth,
    required this.sourceHeight,
    required this.inputWidth,
    required this.inputHeight,
    required this.resizedWidth,
    required this.resizedHeight,
    required this.padLeft,
    required this.padTop,
  });

  factory LetterboxPlan.fit({
    required int sourceWidth,
    required int sourceHeight,
    required int inputWidth,
    required int inputHeight,
  }) {
    final scale =
        math.min(inputWidth / sourceWidth, inputHeight / sourceHeight);
    final resizedWidth = math.max(1, (sourceWidth * scale).round());
    final resizedHeight = math.max(1, (sourceHeight * scale).round());
    return LetterboxPlan(
      sourceWidth: sourceWidth,
      sourceHeight: sourceHeight,
      inputWidth: inputWidth,
      inputHeight: inputHeight,
      resizedWidth: resizedWidth,
      resizedHeight: resizedHeight,
      padLeft: (inputWidth - resizedWidth) ~/ 2,
      padTop: (inputHeight - resizedHeight) ~/ 2,
    );
  }

  final int sourceWidth;
  final int sourceHeight;
  final int inputWidth;
  final int inputHeight;
  final int resizedWidth;
  final int resizedHeight;
  final int padLeft;
  final int padTop;

  /// Skala sebenarnya (setelah pembulatan) dari sumber ke gambar yang diperkecil.
  double get scaleX => resizedWidth / sourceWidth;
  double get scaleY => resizedHeight / sourceHeight;

  /// True jika gambar sumber harus di-resize agar sesuai rencana.
  bool get needsResize =>
      resizedWidth != sourceWidth || resizedHeight != sourceHeight;
}

class YoloPreprocessor {
  const YoloPreprocessor._();

  /// Nilai abu-abu standar YOLO untuk area letterbox.
  static const double padValue = 114;

  /// Menulis piksel RGB ([rgb], 3 byte per piksel, ukuran
  /// `resizedWidth x resizedHeight`) ke tensor float32 berukuran input model,
  /// dinormalisasi 0..1, dengan letterbox. Hanya satu kali lewat data.
  static Float32List toFloatTensor({
    required Uint8List rgb,
    required LetterboxPlan plan,
    required bool channelFirst,
  }) {
    _checkLength(rgb, plan);
    final width = plan.inputWidth;
    final plane = width * plan.inputHeight;
    final out = Float32List(plane * 3);
    const k = 1 / 255;
    out.fillRange(0, out.length, padValue * k);

    final rw = plan.resizedWidth;
    for (var y = 0; y < plan.resizedHeight; y++) {
      var s = y * rw * 3;
      final row = (plan.padTop + y) * width + plan.padLeft;
      if (channelFirst) {
        for (var x = 0; x < rw; x++) {
          final d = row + x;
          out[d] = rgb[s] * k;
          out[plane + d] = rgb[s + 1] * k;
          out[2 * plane + d] = rgb[s + 2] * k;
          s += 3;
        }
      } else {
        for (var x = 0; x < rw; x++) {
          final d = (row + x) * 3;
          out[d] = rgb[s] * k;
          out[d + 1] = rgb[s + 1] * k;
          out[d + 2] = rgb[s + 2] * k;
          s += 3;
        }
      }
    }
    return out;
  }

  /// Sama seperti [toFloatTensor] tetapi untuk model terkuantisasi.
  /// [lut] memetakan nilai piksel 0..255 ke byte yang diminta model.
  static Uint8List toQuantizedTensor({
    required Uint8List rgb,
    required LetterboxPlan plan,
    required bool channelFirst,
    required Uint8List lut,
  }) {
    _checkLength(rgb, plan);
    final width = plan.inputWidth;
    final plane = width * plan.inputHeight;
    final out = Uint8List(plane * 3);
    out.fillRange(0, out.length, lut[padValue.round()]);

    final rw = plan.resizedWidth;
    for (var y = 0; y < plan.resizedHeight; y++) {
      var s = y * rw * 3;
      final row = (plan.padTop + y) * width + plan.padLeft;
      if (channelFirst) {
        for (var x = 0; x < rw; x++) {
          final d = row + x;
          out[d] = lut[rgb[s]];
          out[plane + d] = lut[rgb[s + 1]];
          out[2 * plane + d] = lut[rgb[s + 2]];
          s += 3;
        }
      } else {
        for (var x = 0; x < rw; x++) {
          final d = (row + x) * 3;
          out[d] = lut[rgb[s]];
          out[d + 1] = lut[rgb[s + 1]];
          out[d + 2] = lut[rgb[s + 2]];
          s += 3;
        }
      }
    }
    return out;
  }

  static void _checkLength(Uint8List rgb, LetterboxPlan plan) {
    final expected = plan.resizedWidth * plan.resizedHeight * 3;
    if (rgb.length != expected) {
      throw StateError(
        'Ukuran data piksel tidak sesuai: ${rgb.length} (seharusnya $expected)',
      );
    }
  }
}