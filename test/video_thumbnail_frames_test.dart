import 'package:cctv/services/video_thumbnail_frames.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.itsxhadi.com/video_thumbnail_gen');

  test('includes timeMs for Android batch thumbnail requests', () async {
    MethodCall? capturedCall;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      capturedCall = call;
      return <Object?>[];
    });

    try {
      await VideoThumbnailFrames.fetch(
        video: '/videos/sample.mp4',
        timesMs: [0, 500],
        maxHeight: 640,
        maxWidth: 640,
        quality: 90,
      );
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
    }

    expect(capturedCall?.method, 'dataList');
    expect(capturedCall?.arguments['timeMs'], 0);
  });
}
