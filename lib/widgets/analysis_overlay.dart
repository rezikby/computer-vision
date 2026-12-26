import 'package:flutter/material.dart';

import '../services/video_analyzer.dart';

/// Lapisan progres yang menutupi video selama dianalisis.
class AnalysisOverlay extends StatelessWidget {
  const AnalysisOverlay({
    super.key,
    required this.progress,
    required this.onSkip,
  });

  final AnalysisProgress? progress;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final fraction = progress?.fraction;
    final percent = fraction == null ? '' : ' ${(fraction * 100).round()}%';
    final eta = progress?.etaSeconds;
    final lines = <String>[
      if (eta != null) 'Sisa sekitar $eta detik',
      'Video diputar otomatis setelah analisis selesai.',
    ];
    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.85),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Menganalisis video$percent',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 16),
                  LinearProgressIndicator(
                    value: fraction,
                    color: Colors.red,
                    backgroundColor: Colors.white24,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    lines.join('\n'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: onSkip,
                    child: const Text('Lewati dan putar sekarang'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
