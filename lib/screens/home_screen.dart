import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:vlc_player/vlc_player.dart';

import 'project_history_screen.dart';
import 'video_player_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final ImagePicker _imagePicker = ImagePicker();
  bool _isRecording = false;
  CameraController? _cameraController;
  bool _isCameraInitialized = false;

  Future<void> _toggleRecord() async {
    if (_isRecording) {
      try {
        final video = await _cameraController!.stopVideoRecording();
        await _cameraController!.dispose();
        setState(() {
          _isRecording = false;
          _isCameraInitialized = false;
          _cameraController = null;
        });
        await _playVideo(
          _createFilePlayer(video.path),
          title: 'Rekaman',
          filePath: video.path,
        );
      } catch (error) {
        _showSnackBar('Gagal memutar rekaman: $error');
      }
      return;
    }

    final permissions = await [
      Permission.camera,
      Permission.microphone,
    ].request();
    if (permissions.values.any((status) => !status.isGranted)) {
      _showSnackBar('Izin kamera dan mikrofon diperlukan untuk merekam');
      return;
    }
    late final List<CameraDescription> cameras;
    try {
      cameras = await availableCameras();
    } catch (error) {
      _showSnackBar('Gagal mengakses kamera: $error');
      return;
    }
    if (cameras.isEmpty) {
      _showSnackBar('Kamera tidak tersedia di perangkat ini');
      return;
    }

    final controller = CameraController(
      cameras.first,
      ResolutionPreset.medium,
      enableAudio: true,
    );

    try {
      await controller.initialize();
      await controller.startVideoRecording();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _cameraController = controller;
        _isCameraInitialized = true;
        _isRecording = true;
      });
      _showSnackBar('Mulai merekam...');
    } catch (error) {
      await controller.dispose();
      _showSnackBar('Gagal memulai rekaman: $error');
    }
  }

  Future<void> _pickVideoFromGallery() async {
    try {
      final picked = await _imagePicker.pickVideo(source: ImageSource.gallery);
      if (picked != null) {
        await _playVideo(
          _createFilePlayer(picked.path),
          title: picked.name,
          filePath: picked.path,
        );
      }
    } catch (error) {
      _showSnackBar('Gagal memilih video: $error');
    }
  }

  Future<void> _pickVideoFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(type: FileType.video);
      if (result != null && result.files.single.path != null) {
        await _playVideo(
          _createFilePlayer(result.files.single.path!),
          title: result.files.single.name,
          filePath: result.files.single.path!,
        );
      }
    } catch (error) {
      _showSnackBar('Gagal memilih file video: $error');
    }
  }

  Future<void> _playVideo(
    VlcPlayerController controller, {
    required String title,
    required String filePath,
  }) async {
    try {
      if (!mounted) {
        controller.dispose();
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerScreen(
            controller: controller,
            title: title,
            filePath: filePath,
          ),
        ),
      );
    } catch (error) {
      controller.dispose();
      if (mounted) {
        _showSnackBar('Gagal memuat video: $error');
      }
    }
  }

  VlcPlayerController _createFilePlayer(String path) {
    return VlcPlayerController(
      mediaSource: VlcMediaSource(uri: Uri.file(path)),
      autoPlay: true,
      eventThrottleInterval: const Duration(milliseconds: 250),
    );
  }

  void _showUploadOptions() {
    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.video_library),
              title: const Text('Pilih Video dari Galeri'),
              onTap: () {
                Navigator.pop(context);
                _pickVideoFromGallery();
              },
            ),
            ListTile(
              leading: const Icon(Icons.folder_open),
              title: const Text('Pilih File Video'),
              onTap: () {
                Navigator.pop(context);
                _pickVideoFile();
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    _cameraController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: const Text('Computer Vision'),
        actions: [
          IconButton(
            tooltip: 'Riwayat project',
            icon: const Icon(Icons.history),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const ProjectHistoryScreen(),
              ),
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 24,
                  runSpacing: 12,
                  children: [
                    _buildActionButton(
                      icon: _isRecording ? Icons.stop : Icons.videocam,
                      label: _isRecording ? 'Stop' : 'Rekam',
                      color: _isRecording ? Colors.red : Colors.orange,
                      onPressed: _toggleRecord,
                    ),
                    _buildActionButton(
                      icon: Icons.video_call,
                      label: 'Upload',
                      color: Colors.green,
                      onPressed: _showUploadOptions,
                    ),
                  ],
                ),
                if (_isCameraInitialized && _cameraController != null) ...[
                  const SizedBox(height: 16),
                  Center(
                    child: AspectRatio(
                      aspectRatio: _cameraController!.value.aspectRatio,
                      child: ClipRect(child: CameraPreview(_cameraController!)),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ElevatedButton(
          onPressed: onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: color,
            foregroundColor: Colors.white,
            shape: const CircleBorder(),
            padding: const EdgeInsets.all(16),
          ),
          child: Icon(icon, size: 28),
        ),
        const SizedBox(height: 6),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    );
  }
}
