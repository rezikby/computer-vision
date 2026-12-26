import 'package:flutter/material.dart';

import '../models/detection_project.dart';

class ProjectDetailScreen extends StatelessWidget {
  const ProjectDetailScreen({super.key, required this.project});

  final DetectionProject project;

  String _formatDuration(int milliseconds) {
    final seconds = milliseconds ~/ 1000;
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final remainingSeconds = seconds % 60;
    if (hours > 0) {
      return '${hours}j ${minutes}m ${remainingSeconds}d';
    }
    return '${minutes}m ${remainingSeconds}d';
  }

  @override
  Widget build(BuildContext context) {
    final counts = project.detectionCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Scaffold(
      appBar: AppBar(
        title: Text(project.name, overflow: TextOverflow.ellipsis),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Ringkasan deteksi',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  _DetailRow(
                    label: 'Total objek terdeteksi',
                    value: '${project.totalDetections}',
                    prominent: true,
                  ),
                  const Divider(),
                  _DetailRow(
                    label: 'Durasi video',
                    value: _formatDuration(project.durationMs),
                  ),
                  _DetailRow(
                    label: 'Waktu analisis',
                    value: '${project.analysisSeconds} detik',
                  ),
                  _DetailRow(label: 'Akselerator', value: project.accelerator),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Jumlah per objek',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          if (counts.isEmpty)
            const Card(
              child: ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('Tidak ada objek terdeteksi.'),
              ),
            )
          else
            ...counts.map(
              (entry) => Card(
                child: ListTile(
                  leading: const Icon(Icons.label_outline),
                  title: Text(entry.key),
                  trailing: Text(
                    '${entry.value}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.label,
    required this.value,
    this.prominent = false,
  });

  final String label;
  final String value;
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    final style = prominent
        ? Theme.of(
            context,
          ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)
        : Theme.of(context).textTheme.bodyMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label),
          Text(value, style: style),
        ],
      ),
    );
  }
}
