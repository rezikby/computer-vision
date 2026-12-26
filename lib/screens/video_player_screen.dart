import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_thumbnail_gen/video_thumbnail_gen.dart';
import 'package:vlc_player/vlc_player.dart';

import '../services/detection_project_service.dart';
import '../models/detection_result.dart';
import '../services/detector_engine.dart';
import '../services/offline_tracker.dart';
import '../services/playback_clock.dart';
import '../services/video_analyzer.dart';
import '../services/video_thumbnail_frames.dart';
import '../widgets/analysis_overlay.dart';
import '../widgets/detection_painter.dart';
import '../widgets/save_project_dialog.dart';
import '../widgets/video_banner.dart';

enum _Phase { analyzing, ready, failed }

class VideoPlayerScreen extends StatefulWidget {
  const VideoPlayerScreen({
    super.key,
    required this.controller,
    required this.title,
    required this.filePath,
  });

  final VlcPlayerController controller;
  final String title;

  /// Lokasi file video. Video dianalisis satu kali di awal, lalu diputar
  /// dengan kotak yang mengikuti objek secara mulus.
  final String filePath;

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  // ---- Pengaturan analisis ----
  static const AnalyzerConfig _analyzerConfig = AnalyzerConfig(
    minFps: 2,
    maxFps: 5,
    initialFps: 3,
    budgetRatio: 0.6,
    minBudgetSec: 6,
    maxBudgetSec: 45,
    batchSize: 1,
    maxFrames: 300,
  );
  static const int _jpegQuality = 90;

  // ---- Pengaturan tampilan ----
  static const Duration _overlayTick = Duration(milliseconds: 33);

  /// Geser waktu kotak terhadap video (ms). Jika kotak terlihat TERTINGGAL di
  /// belakang objek yang bergerak, isi angka positif (mis. 60). Jika kotak
  /// terlihat MENDAHULUI objek, isi angka negatif.
  static const int _syncOffsetMs = 0;

  final DetectorEngine _engine = DetectorEngine();
  late final Future<String?> _detectorError;
  Object? _lastPlayerView;

  VideoAnalyzer? _analyzer;
  _Phase _phase = _Phase.analyzing;
  AnalysisProgress? _progress;
  String? _error;
  String _summary = '';

  double? _displayAspect;
  List<TrackedObject> _tracks = const [];
  int _toleranceMs = 500;
  int _durationMs = 0;
  int _analysisSeconds = 0;
  bool _isSavingProject = false;
  bool _projectSaved = false;

  bool _playbackStarted = false;
  DateTime _lastPauseRequest = DateTime.fromMillisecondsSinceEpoch(0);
  bool _showPlaybackButton = false;
  Timer? _controlsTimer;

  final PlaybackClock _clock = PlaybackClock();
  Timer? _overlayTimer;
  final ValueNotifier<List<DetectionResult>> _overlay =
      ValueNotifier<List<DetectionResult>>(const []);
  int _lastOverlayMs = -1;

  /// VLC sering melaporkan "buffering" padahal video tetap berjalan.
  bool get _isRunning {
    final value = widget.controller.value;
    return value.state == VlcPlaybackState.playing ||
        value.state == VlcPlaybackState.buffering ||
        value.isPlaying;
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onPlayerChanged);
    _detectorError = _engine.initialize();
    unawaited(_analyze());
  }

  // ===========================================================================
  // Analisis video (sekali jalan di awal)
  // ===========================================================================

  Future<void> _analyze() async {
    final path = widget.filePath;
    try {
      // Durasi dan ukuran tampilan diambil langsung dari file, tanpa
      // menunggu pemutar siap.
      var durationMs = 0;
      try {
        // Dibaca secara dinamis: jika paket mengubah nama field, bagian ini
        // gagal dengan aman dan durasi diambil dari pemutar.
        final dynamic meta = await VideoThumbnail.getVideoMetadata(video: path);
        durationMs = (meta?.durationMs as num?)?.toInt() ?? 0;
        final width = (meta?.width as num?)?.toDouble() ?? 0;
        final height = (meta?.height as num?)?.toDouble() ?? 0;
        if (width > 0 && height > 0) {
          final aspect = width / height;
          if (mounted) setState(() => _displayAspect = aspect);
          await _applyOrientation(aspect);
        }
      } catch (error) {
        debugPrint('Metadata video gagal: $error');
      }
      if (!mounted) return;
      if (durationMs <= 0) durationMs = await _waitForPlayerDuration();
      _durationMs = durationMs;

      final detectorError = await _detectorError;
      if (!mounted) return;
      if (detectorError != null) {
        await _finish(error: detectorError);
        return;
      }

      final size = _engine.inputSize;
      final analyzer = VideoAnalyzer(
        durationMs: durationMs,
        config: _analyzerConfig,
        fetch: (times) => VideoThumbnailFrames.fetch(
          video: path,
          timesMs: times,
          maxHeight: size,
          maxWidth: size,
          quality: _jpegQuality,
        ),
        detect: _engine.detect,
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
      );
      _analyzer = analyzer;
      final result = await analyzer.run();
      if (!mounted) return;

      if (result.error != null) {
        await _finish(error: result.error);
        return;
      }

      final averageSampleGapMs = result.frames.length < 2
          ? 1000
          : (result.frames.last.timeMs - result.frames.first.timeMs) ~/
                (result.frames.length - 1);
      final tracks = OfflineTracker.build(
        result.frames,
        maxGapMs: (averageSampleGapMs * 2).clamp(1000, 10000),
      );
      debugPrint(
        'Analisis selesai: ${result.frames.length} frame, '
        '${tracks.length} objek, ${result.duplicates} frame kembar dilewati, '
        '${result.elapsed.inMilliseconds} ms ($_engine.accelerator)',
      );
      _tracks = tracks;
      _toleranceMs = _averageGapMs(result.frames);
      _analysisSeconds = result.elapsed.inSeconds;
      _summary = _summarize(tracks, result);
      await _finish();
    } catch (error, stackTrace) {
      debugPrint('Analisis video gagal: $error\n$stackTrace');
      if (mounted) await _finish(error: 'Analisis video gagal: $error');
    }
  }

  /// Menutup tahap analisis dan memutar video (dengan atau tanpa kotak).
  Future<void> _finish({String? error}) async {
    if (!mounted) return;
    setState(() {
      _error = error;
      _phase = error == null ? _Phase.ready : _Phase.failed;
    });
    await _beginPlayback();
  }

  int _averageGapMs(List<FrameDetections> frames) {
    if (frames.length < 2) return 500;
    final gap =
        (frames.last.timeMs - frames.first.timeMs) ~/ (frames.length - 1);
    return gap.clamp(200, 1000);
  }

  String _summarize(List<TrackedObject> tracks, AnalysisResult result) {
    final seconds = (result.elapsed.inMilliseconds / 1000).round();
    final info = 'analisis $seconds dtk · $_engine.accelerator';
    if (tracks.isEmpty) return 'Tidak ada objek terdeteksi · $info';
    final top = _countByLabel(tracks).entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final parts = top.take(4).map((e) => '${e.key} ${e.value}').join(', ');
    return '${tracks.length} objek: $parts · $info';
  }

  Map<String, int> _countByLabel(List<TrackedObject> tracks) {
    final counts = <String, int>{};
    for (final track in tracks) {
      counts[track.label] = (counts[track.label] ?? 0) + 1;
    }
    return counts;
  }

  Future<void> _applyOrientation(double aspect) {
    return SystemChrome.setPreferredOrientations(
      aspect < 1
          ? const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]
          : const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ],
    );
  }

  Future<int> _waitForPlayerDuration() async {
    for (var i = 0; i < 50 && mounted; i++) {
      final ms = widget.controller.value.duration.inMilliseconds;
      if (ms > 0) return ms;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return widget.controller.value.duration.inMilliseconds;
  }

  Future<void> _saveProject() async {
    final name = await showSaveProjectDialog(context, widget.title);
    if (name == null || !mounted) return;

    setState(() => _isSavingProject = true);
    try {
      await DetectionProjectService().saveProject(
        name: name,
        durationMs: _durationMs,
        analysisSeconds: _analysisSeconds,
        accelerator: _engine.accelerator,
        detectionCounts: _countByLabel(_tracks),
      );
      if (!mounted) return;
      setState(() => _projectSaved = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Data project tersimpan di Firebase.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menyimpan project: $error')),
      );
    } finally {
      if (mounted) setState(() => _isSavingProject = false);
    }
  }

  Future<void> _beginPlayback() async {
    if (!mounted || _playbackStarted) return;
    _playbackStarted = true;
    await _waitForPlayerDuration(); // pastikan pemutar sudah siap
    if (!mounted) return;
    _clock.durationMs = widget.controller.value.duration.inMilliseconds;
    await widget.controller.seekTo(Duration.zero);
    _clock.seek(0);
    await widget.controller.play();
    _overlayTimer?.cancel();
    _overlayTimer = Timer.periodic(_overlayTick, (_) => _updateOverlay());
  }

  // ===========================================================================
  // Sinkronisasi kotak dengan video
  // ===========================================================================

  void _onPlayerChanged() {
    if (!mounted) return;
    final player = widget.controller.value;
    if (player.hasError && _error == null) {
      _error = 'Gagal memutar video: ${player.errorDescription}';
    }

    // Selama analisis, video tidak boleh jalan.
    if (!_playbackStarted && player.isPlaying) {
      final now = DateTime.now();
      if (now.difference(_lastPauseRequest).inMilliseconds > 700) {
        _lastPauseRequest = now;
        unawaited(widget.controller.pause());
      }
    }

    if (_playbackStarted) {
      _clock.durationMs = player.duration.inMilliseconds;
      _clock.sync(
        reportedMs: player.position.inMilliseconds,
        running: _isRunning,
      );
    }

    // Bangun ulang layar hanya jika ada yang tampak berubah.
    final view = (
      player.state,
      player.isPlaying,
      player.isSeekable,
      player.position.inMilliseconds ~/ 250,
      player.duration,
      player.videoSize,
      _error,
    );
    if (view == _lastPlayerView) return;
    _lastPlayerView = view;
    setState(() {});
  }

  void _updateOverlay() {
    if (!mounted || _phase != _Phase.ready) return;
    final posMs = _clock.positionMs() + _syncOffsetMs;
    if (posMs == _lastOverlayMs) return;
    _lastOverlayMs = posMs;

    final boxes = <DetectionResult>[];
    for (final track in _tracks) {
      final box = track.boxAt(posMs, _toleranceMs);
      if (box == null) continue;
      boxes.add(
        DetectionResult(
          label: track.label,
          confidence: track.confidence,
          box: box,
          trackId: track.id,
        ),
      );
    }
    // Jangan gambar ulang jika sebelum dan sesudahnya sama-sama kosong.
    if (boxes.isEmpty && _overlay.value.isEmpty) return;
    _overlay.value = boxes;
  }

  // ===========================================================================
  // Kontrol pemutar
  // ===========================================================================

  bool get _isAnalyzing => _phase == _Phase.analyzing;

  void _onVideoTap() {
    if (_isAnalyzing) return;
    final player = widget.controller.value;
    if (player.state == VlcPlaybackState.ended) return;

    if (_showPlaybackButton && player.isPlaying) {
      _controlsTimer?.cancel();
      setState(() => _showPlaybackButton = false);
      return;
    }

    setState(() => _showPlaybackButton = true);
    if (player.isPlaying) {
      _hidePlaybackButtonLater();
    } else {
      _controlsTimer?.cancel();
    }
  }

  void _hidePlaybackButtonLater() {
    _controlsTimer?.cancel();
    _controlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && widget.controller.value.isPlaying) {
        setState(() => _showPlaybackButton = false);
      }
    });
  }

  Future<void> _togglePlayback() async {
    if (widget.controller.value.isPlaying) {
      _controlsTimer?.cancel();
      await widget.controller.pause();
      if (mounted) setState(() => _showPlaybackButton = true);
    } else {
      await widget.controller.play();
      if (mounted) {
        setState(() => _showPlaybackButton = true);
        _hidePlaybackButtonLater();
      }
    }
  }

  Future<void> _replay() async {
    _controlsTimer?.cancel();
    setState(() => _showPlaybackButton = false);
    await widget.controller.seekTo(Duration.zero);
    _clock.seek(0);
    await widget.controller.play();
  }

  Future<void> _seek(double value) async {
    final duration = widget.controller.value.duration;
    if (duration <= Duration.zero) return;
    final target = (duration.inMilliseconds * value).round();
    _clock.seek(target);
    await widget.controller.seekTo(Duration(milliseconds: target));
  }

  @override
  void dispose() {
    _analyzer?.cancel();
    _controlsTimer?.cancel();
    _overlayTimer?.cancel();
    widget.controller.removeListener(_onPlayerChanged);
    _overlay.dispose();
    _engine.dispose();
    widget.controller.dispose();
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    super.dispose();
  }

  // ===========================================================================
  // Tampilan
  // ===========================================================================

  @override
  Widget build(BuildContext context) {
    final player = widget.controller.value;
    final videoSize = player.videoSize;
    final vlcAspect =
        videoSize != null && videoSize.width > 0 && videoSize.height > 0
        ? videoSize.width / videoSize.height
        : null;
    // Rasio dari metadata file dipakai lebih dulu: itu sama dengan frame yang
    // dianalisis, sehingga kotak pasti sejajar dengan video.
    final aspectRatio = _displayAspect ?? vlcAspect ?? 16 / 9;
    final progress = player.duration > Duration.zero
        ? (player.position.inMilliseconds / player.duration.inMilliseconds)
              .clamp(0.0, 1.0)
        : 0.0;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title, overflow: TextOverflow.ellipsis),
        actions: [
          if (_phase == _Phase.ready)
            IconButton(
              tooltip: _projectSaved ? 'Project tersimpan' : 'Simpan project',
              onPressed: _projectSaved || _isSavingProject
                  ? null
                  : _saveProject,
              icon: _isSavingProject
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Icon(_projectSaved ? Icons.cloud_done : Icons.cloud_upload),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: AspectRatio(
            aspectRatio: aspectRatio,
            child: ClipRect(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _onVideoTap,
                    child: VlcPlayer(
                      controller: widget.controller,
                      fit: VlcVideoFit.contain,
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ValueListenableBuilder<List<DetectionResult>>(
                        valueListenable: _overlay,
                        builder: (context, boxes, _) =>
                            DetectionPainter(detections: boxes),
                      ),
                    ),
                  ),
                  if (player.state == VlcPlaybackState.ended)
                    IconButton(
                      tooltip: 'Putar ulang',
                      iconSize: 64,
                      color: Colors.white,
                      icon: const Icon(Icons.replay_circle_filled),
                      onPressed: _replay,
                    )
                  else if (_showPlaybackButton && !_isAnalyzing)
                    IconButton(
                      tooltip: player.isPlaying ? 'Jeda' : 'Putar',
                      iconSize: 64,
                      color: Colors.white,
                      icon: Icon(
                        player.isPlaying
                            ? Icons.pause_circle_filled
                            : Icons.play_circle_filled,
                      ),
                      onPressed: _togglePlayback,
                    ),
                  if (_phase == _Phase.ready && _summary.isNotEmpty)
                    VideoBanner(_summary),
                  if (_error != null) VideoBanner(_error!, alpha: 0.85),
                  if (player.isSeekable &&
                      player.duration > Duration.zero &&
                      !_isAnalyzing)
                    Positioned(
                      left: 8,
                      right: 8,
                      bottom: 0,
                      child: Slider(
                        value: progress,
                        onChanged: (value) => _seek(value),
                        activeColor: Colors.red,
                        inactiveColor: Colors.white54,
                      ),
                    ),
                  if (_isAnalyzing)
                    AnalysisOverlay(
                      progress: _progress,
                      onSkip: () => _analyzer?.cancel(),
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
