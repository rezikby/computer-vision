import 'package:flutter/services.dart';
import 'package:video_thumbnail_gen/video_thumbnail_gen.dart';

class VideoThumbnailFrames {
  static const MethodChannel _channel = MethodChannel(
    'plugins.itsxhadi.com/video_thumbnail_gen',
  );

  static Future<List<Uint8List?>> fetch({
    required String video,
    required List<int> timesMs,
    required int maxHeight,
    required int maxWidth,
    required int quality,
  }) async {
    try {
      // video_thumbnail_gen 0.6.3's Android handler requires this unused field.
      final raw = await _channel
          .invokeListMethod<Object?>('dataList', <String, Object?>{
            'video': video,
            'headers': null,
            'timesMs': timesMs,
            'format': ImageFormat.JPEG.index,
            'maxh': maxHeight,
            'maxw': maxWidth,
            'timeMs': 0,
            'quality': quality,
          });
      return (raw ?? const <Object?>[])
          .map((frame) => frame is Uint8List ? frame : null)
          .toList();
    } on PlatformException catch (error) {
      throw ThumbnailException(
        code: _errorCode(error.code),
        message: error.message ?? error.toString(),
      );
    }
  }

  static ThumbnailErrorCode _errorCode(String code) => switch (code) {
    'FILE_NOT_FOUND' => ThumbnailErrorCode.fileNotFound,
    'UNSUPPORTED_FORMAT' => ThumbnailErrorCode.unsupportedFormat,
    'CORRUPTED_VIDEO' => ThumbnailErrorCode.corruptedVideo,
    'IO_ERROR' => ThumbnailErrorCode.ioError,
    _ => ThumbnailErrorCode.unknown,
  };
}
