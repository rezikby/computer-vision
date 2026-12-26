class BoundingBox {
  const BoundingBox({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final double x;
  final double y;
  final double width;
  final double height;

  double get right => x + width;
  double get bottom => y + height;

  BoundingBox? clippedToUnitFrame() {
    if (!x.isFinite || !y.isFinite || !right.isFinite || !bottom.isFinite) {
      return null;
    }

    final left = x.clamp(0.0, 1.0);
    final top = y.clamp(0.0, 1.0);
    final clippedRight = right.clamp(0.0, 1.0);
    final clippedBottom = bottom.clamp(0.0, 1.0);
    if (clippedRight <= left || clippedBottom <= top) return null;

    return BoundingBox(
      x: left,
      y: top,
      width: clippedRight - left,
      height: clippedBottom - top,
    );
  }
}
