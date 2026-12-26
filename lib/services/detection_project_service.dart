import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/detection_project.dart';

class DetectionProjectService {
  DetectionProjectService({FirebaseFirestore? firestore, FirebaseAuth? auth})
    : _firestore = firestore ?? FirebaseFirestore.instance,
      _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  Future<String> _userId() async {
    final currentUser = _auth.currentUser;
    if (currentUser != null) return currentUser.uid;

    final credential = await _auth.signInAnonymously();
    final user = credential.user;
    if (user == null) {
      throw StateError('Firebase tidak mengembalikan pengguna anonim.');
    }
    return user.uid;
  }

  CollectionReference<Map<String, dynamic>> _projects(String userId) =>
      _firestore.collection('users').doc(userId).collection('projects');

  Stream<List<DetectionProject>> watchProjects() async* {
    final userId = await _userId();
    yield* _projects(userId)
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map(
          (snapshot) => snapshot.docs
              .map(DetectionProject.fromDocument)
              .toList(growable: false),
        );
  }

  Future<void> saveProject({
    required String name,
    required int durationMs,
    required int analysisSeconds,
    required String accelerator,
    required Map<String, int> detectionCounts,
  }) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw ArgumentError.value(
        name,
        'name',
        'Nama project tidak boleh kosong.',
      );
    }

    final userId = await _userId();
    final document = _projects(userId).doc();
    final totalDetections = detectionCounts.values.fold<int>(
      0,
      (total, detections) => total + detections,
    );
    await document.set({
      'name': trimmedName,
      'totalDetections': totalDetections,
      'detectionCounts': detectionCounts,
      'durationMs': durationMs,
      'analysisSeconds': analysisSeconds,
      'accelerator': accelerator,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> renameProject(String projectId, String name) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw ArgumentError.value(
        name,
        'name',
        'Nama project tidak boleh kosong.',
      );
    }
    final userId = await _userId();
    await _projects(userId).doc(projectId).update({
      'name': trimmedName,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> deleteProject(DetectionProject project) async {
    final userId = await _userId();
    await _projects(userId).doc(project.id).delete();
  }
}
