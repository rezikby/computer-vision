import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/detection_result.dart';

class DetectionPainter extends StatelessWidget {
  const DetectionPainter({super.key, required this.detections});

  final List<DetectionResult> detections;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DetectionPainter(detections),
      size: Size.infinite,
    );
  }
}

class _DetectionPainter extends CustomPainter {
  _DetectionPainter(this.detections);

  final List<DetectionResult> detections;

  static const _palette = [
    Color(0xff00e676),
    Color(0xffffca28),
    Color(0xff40c4ff),
    Color(0xffff5252),
    Color(0xffe040fb),
    Color(0xffff9100),
    Color(0xff69f0ae),
    Color(0xff18ffff),
    Color(0xffffff00),
    Color(0xffff4081),
  ];

  /// Warna tetap per label supaya mobil, motor, dan orang mudah dibedakan.
  static Color _colorFor(String label) {
    var hash = 0;
    for (final unit in label.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return _palette[hash % _palette.length];
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final manyObjects = detections.length > 15;

    for (var index = 0; index < detections.length; index++) {
      final detection = detections[index];
      final box = detection.box.clippedToUnitFrame();
      if (box == null) continue;

      final color = _colorFor(detection.label);
      final boxPaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = manyObjects ? 1.5 : 2;

      final rect = Rect.fromLTRB(
        box.x * size.width,
        box.y * size.height,
        box.right * size.width,
        box.bottom * size.height,
      );
      canvas.drawRect(rect, boxPaint);

      final objectNumber = detection.trackId ?? index + 1;
      final text = TextPainter(
        text: TextSpan(
          text:
              '#$objectNumber ${detection.label} '
              '${(detection.confidence * 100).round()}%',
          style: TextStyle(
            color: Colors.white,
            fontSize: manyObjects ? 11 : 13,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.min(size.width, 240));

      const horizontalPadding = 4.0;
      const verticalPadding = 3.0;
      final labelWidth = text.width + horizontalPadding * 2;
      final labelHeight = text.height + verticalPadding * 2;
      final maxLeft = math.max(0.0, size.width - labelWidth);
      final maxTop = math.max(0.0, size.height - labelHeight);
      final labelLeft = rect.left.clamp(0.0, maxLeft).toDouble();
      final labelTop = (rect.top - labelHeight).clamp(0.0, maxTop).toDouble();
      final labelRect = Rect.fromLTWH(
        labelLeft,
        labelTop,
        labelWidth,
        labelHeight,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(labelRect, const Radius.circular(3)),
        Paint()..color = const Color(0xe6000000),
      );
      text.paint(
        canvas,
        Offset(labelLeft + horizontalPadding, labelTop + verticalPadding),
      );
    }
  }

  @override
  bool shouldRepaint(_DetectionPainter oldDelegate) =>
      oldDelegate.detections != detections;
}
