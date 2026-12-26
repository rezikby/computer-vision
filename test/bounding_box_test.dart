import 'package:cctv/models/bounding_box.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('drops a box wholly outside the normalized video frame', () {
    const box = BoundingBox(x: 1.1, y: 0.2, width: 0.2, height: 0.3);

    expect(box.clippedToUnitFrame(), isNull);
  });

  test('clips a partly out-of-frame box to the visible video area', () {
    const box = BoundingBox(x: -0.125, y: 0.25, width: 0.375, height: 0.25);
    final clipped = box.clippedToUnitFrame();

    expect(clipped, isNotNull);
    expect(clipped!.x, 0);
    expect(clipped.y, 0.25);
    expect(clipped.width, 0.25);
    expect(clipped.height, 0.25);
  });
}
