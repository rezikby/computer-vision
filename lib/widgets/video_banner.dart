import 'package:flutter/material.dart';

/// Pita teks di bagian atas video (ringkasan atau pesan kesalahan).
class VideoBanner extends StatelessWidget {
  const VideoBanner(this.text, {super.key, this.alpha = 0.7});

  final String text;
  final double alpha;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 12,
      left: 12,
      right: 12,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: alpha),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Text(text, style: const TextStyle(color: Colors.white)),
        ),
      ),
    );
  }
}
