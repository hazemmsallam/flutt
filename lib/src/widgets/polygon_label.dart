import 'dart:ui';

/// Pick a wide interior span, even when the bounding centre is outside a
/// concave outline. Sample a fixed number of rows to bound 3D repaint cost.
Offset polygonLabelPoint(List<Offset> points) {
  final bounds = (Path()..addPolygon(points, true)).getBounds();
  var best = bounds.center;
  var widest = 0.0;
  var firstY = 0.0;
  var lastY = 0.0;
  for (var row = 0; row < 17; row++) {
    final y = bounds.top + bounds.height * (row + 0.5) / 17;
    final xs = <double>[];
    var a = points.last;
    for (final b in points) {
      if ((a.dy > y) != (b.dy > y)) {
        xs.add(a.dx + (y - a.dy) * (b.dx - a.dx) / (b.dy - a.dy));
      }
      a = b;
    }
    xs.sort();
    for (var i = 1; i < xs.length; i += 2) {
      final width = xs[i] - xs[i - 1];
      final x = (xs[i] + xs[i - 1]) / 2;
      if (width > widest) {
        widest = width;
        firstY = lastY = y;
        best = Offset(x, y);
      } else if (width == widest &&
          x == best.dx &&
          y - lastY < bounds.height / 16) {
        // Centre the label vertically in a continuous band of equal width.
        lastY = y;
        best = Offset(x, (firstY + lastY) / 2);
      }
    }
  }
  return best;
}
