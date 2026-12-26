/// Memperkirakan posisi video saat ini.
///
/// Pemutar hanya melaporkan posisi tiap ~250 ms, sedangkan kotak deteksi
/// digambar ~30 kali per detik. Di antara dua laporan, posisi diperkirakan
/// dari waktu yang berlalu; tiap laporan baru meluruskan perkiraan itu.
class PlaybackClock {
  PlaybackClock({DateTime Function()? now}) : _now = now ?? DateTime.now {
    _anchorWall = _now();
  }

  final DateTime Function() _now;
  int _anchorMs = 0;
  late DateTime _anchorWall;
  bool _running = false;

  /// Durasi video (ms); 0 jika belum diketahui. Posisi tidak melewati ini.
  int durationMs = 0;

  /// Selisih laporan dan perkiraan yang masih dianggap wajar (ms).
  static const int toleranceMs = 120;

  bool get isRunning => _running;

  /// Posisi video saat ini (ms).
  int positionMs() {
    if (!_running) return _anchorMs;
    final elapsed = _now().difference(_anchorWall).inMilliseconds;
    final estimate = _anchorMs + elapsed;
    if (durationMs > 0 && estimate > durationMs) return durationMs;
    return estimate < 0 ? 0 : estimate;
  }

  /// Panggil setiap kali pemutar melaporkan posisi/status.
  void sync({required int reportedMs, required bool running}) {
    if (running && !_running) {
      // Baru mulai/dilanjutkan: hitung waktu dari sekarang, bukan dari jeda.
      _anchorMs = reportedMs;
      _anchorWall = _now();
    } else if (!running) {
      _anchorMs = reportedMs;
      _anchorWall = _now();
    } else if ((reportedMs - positionMs()).abs() > toleranceMs) {
      _anchorMs = reportedMs;
      _anchorWall = _now();
    }
    _running = running;
  }

  /// Panggil saat kita sendiri memindahkan posisi (seek/ulang).
  void seek(int ms) {
    _anchorMs = ms;
    _anchorWall = _now();
  }
}