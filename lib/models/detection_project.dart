import 'package:cloud_firestore/cloud_firestore.dart';

class DetectionProject {
  const DetectionProject({
    required this.id,
    required this.name,
    required this.totalDetections,
    required this.detectionCounts,
    required this.durationMs,
    required this.analysisSeconds,
    required this.accelerator,
    this.createdAt,
  });

  final String id;
  final String name;
  final int totalDetections;
  final Map<String, int> detectionCounts;
  final int durationMs;
  final int analysisSeconds;
  final String accelerator;
  final DateTime? createdAt;

  factory DetectionProject.fromDocument(
    QueryDocumentSnapshot<Map<String, dynamic>> document,
  ) {
    final data = document.data();
    final rawCounts = data['detectionCounts'];
    final counts = <String, int>{};
    if (rawCounts is Map) {
      for (final entry in rawCounts.entries) {
        if (entry.value is num) {
          counts[entry.key.toString()] = (entry.value as num).toInt();
        }
      }
    }

    final timestamp = data['createdAt'];
    return DetectionProject(
      id: document.id,
      name: data['name'] as String? ?? 'Project tanpa nama',
      totalDetections: (data['totalDetections'] as num?)?.toInt() ?? 0,
      detectionCounts: counts,
      durationMs: (data['durationMs'] as num?)?.toInt() ?? 0,
      analysisSeconds: (data['analysisSeconds'] as num?)?.toInt() ?? 0,
      accelerator: data['accelerator'] as String? ?? '-',
      createdAt: timestamp is Timestamp ? timestamp.toDate() : null,
    );
  }
}
