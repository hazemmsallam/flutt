import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/seat_map.dart';
import 'polygon_label.dart';

/// The venue seen as *sections* rather than seats — the first thing a customer meets
/// after picking an event.
///
/// Every section is drawn from the boundary polygon the admin drew, replayed in the same
/// layout-pixel space the seats use, so the customer sees the room exactly as it was laid
/// out. Tapping a section is resolved by point-in-polygon containment (the same ray-casting
/// rule the server uses to assign seats to sections), which means irregular, circular and
/// free-form shapes hit-test correctly without any per-shape code.
///
/// What a tap *means* depends on the section, and that decision belongs to the caller:
/// a seated section drills into its seats, a general-admission section asks for a quantity.
class SectionMapView extends StatelessWidget {
  const SectionMapView({
    super.key,
    required this.map,
    required this.onSectionTap,
    this.selectedSectionId,
  });

  final SeatMap map;
  final ValueChanged<VenueSection> onSectionTap;
  final int? selectedSectionId;

  @override
  Widget build(BuildContext context) {
    final drawable = map.sections.where((s) => s.hasBoundary).toList();

    if (drawable.isEmpty && map.stagePoints.isEmpty && map.tables.isEmpty) {
      return const _NoBoundaries();
    }

    final detailed =
        map.tables.any((t) => !t.isAccess) && map.stagePoints.isNotEmpty;
    final layout = LayoutBuilder(
      builder: (context, constraints) {
        // Fit the whole hall in view — this is an overview, so it should never need panning
        // to understand. Seats get the zoomable treatment once you're inside a section.
        final scale = math.min(
          constraints.maxWidth / map.layoutWidth,
          constraints.maxHeight / map.layoutHeight,
        );
        final w = map.layoutWidth * scale;
        final h = map.layoutHeight * scale;

        return Center(
          child: SizedBox(
            width: w,
            height: h,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (details) {
                final p = details.localPosition / scale;
                // Topmost first: later sections paint over earlier ones, so a tap in an
                // overlap should select what the customer actually sees.
                for (final s in drawable.reversed) {
                  if (sectionContains(s.points, p)) {
                    onSectionTap(s);
                    return;
                  }
                }
              },
              child: CustomPaint(
                painter: _SectionPainter(
                  sections: drawable,
                  map: map,
                  stagePoints: map.stagePoints,
                  scale: scale,
                  selectedId: selectedSectionId,
                  textDirection: Directionality.of(context),
                ),
                size: Size(w, h),
              ),
            ),
          ),
        );
      },
    );
    if (!detailed) return layout;
    return Column(children: [
      Expanded(child: layout),
      SizedBox(
        height: 40,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: drawable.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (context, i) {
            final s = drawable[i];
            return TextButton.icon(
              onPressed: () => onSectionTap(s),
              icon: Icon(Icons.circle, size: 11, color: _colorOf(s)),
              label: Text(
                  '${map.sectionLabel(s)} · ${s.available > 0 ? s.price?.toStringAsFixed(2) ?? s.available : "Sold out"}${s.available > 0 && s.price != null ? " JOD" : ""}',
                  style: const TextStyle(color: Colors.white, fontSize: 12)),
            );
          },
        ),
      ),
    ]);
  }
}

/// Ray-casting point-in-polygon, mirroring the server's SectionGeometry.contains so the
/// client and server never disagree about which section a point belongs to.
///
/// Public so it can be tested directly: this is the rule that decides what a tap selects,
/// and it has to hold for concave and many-sided (circle/curve) polygons, not just boxes.
bool sectionContains(List<Offset> polygon, Offset p) {
  if (polygon.length < 3) return false;
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final xi = polygon[i].dx, yi = polygon[i].dy;
    final xj = polygon[j].dx, yj = polygon[j].dy;
    final intersects = ((yi > p.dy) != (yj > p.dy)) &&
        (p.dx < (xj - xi) * (p.dy - yi) / (yj - yi) + xi);
    if (intersects) inside = !inside;
  }
  return inside;
}

class _SectionPainter extends CustomPainter {
  _SectionPainter({
    required this.sections,
    required this.map,
    required this.stagePoints,
    required this.scale,
    required this.selectedId,
    required this.textDirection,
  });

  final List<VenueSection> sections;
  final SeatMap map;
  final List<Offset> stagePoints;
  final double scale;
  final int? selectedId;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    final detailed =
        map.tables.any((t) => !t.isAccess) && stagePoints.isNotEmpty;
    if (stagePoints.isEmpty) _paintStage(canvas, size);

    for (final s in sections) {
      final path = _pathFor(s);
      final base = _colorOf(s);
      final soldOut = s.available <= 0;
      final selected = s.id == selectedId;

      canvas.drawPath(
        path,
        Paint()
          ..color = base.withOpacity(soldOut ? 0.10 : (selected ? 0.42 : 0.26)),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 3 : 1.6
          ..color = soldOut ? base.withOpacity(0.35) : base,
      );

      if (!detailed || s.isGeneralAdmission)
        _paintLabel(canvas, s, path, soldOut);
    }
    VenueFurniturePainter(map: map, scale: scale).paint(canvas, size);
  }

  void _paintStage(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(
        size.width * 0.2, 14 * scale, size.width * 0.6, 34 * scale);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(6 * scale)),
      Paint()..color = const Color(0xFFD9D9D9),
    );
    _text(
      canvas,
      'Stage',
      rect.center,
      TextStyle(
        color: Colors.black,
        fontSize: math.max(9, 12 * scale),
        fontWeight: FontWeight.w800,
        letterSpacing: 0,
      ),
    );
  }

  Path _pathFor(VenueSection s) {
    final path = Path()
      ..moveTo(s.points.first.dx * scale, s.points.first.dy * scale);
    for (final p in s.points.skip(1)) {
      path.lineTo(p.dx * scale, p.dy * scale);
    }
    return path..close();
  }

  /// Name, then the line that actually decides the tap: seats left, or tickets left.
  void _paintLabel(Canvas canvas, VenueSection s, Path path, bool soldOut) {
    final center = path.getBounds().center;
    final c =
        path.contains(center) ? center : polygonLabelPoint(s.points) * scale;
    const onDark = Colors.white;

    _text(
      canvas,
      map.sectionLabel(s),
      c.translate(0, -10),
      TextStyle(
        color: onDark,
        fontSize: math.max(10, 13 * scale),
        fontWeight: FontWeight.w800,
        shadows: const [Shadow(color: Color(0xCC0F1218), blurRadius: 3)],
      ),
    );

    final detail = soldOut
        ? 'Sold out'
        : s.isGeneralAdmission
            ? '${s.available} tickets'
            : '${s.available} seats';
    final price = s.price == null
        ? ''
        : ' · ${s.price!.toStringAsFixed(2)} ${s.currency ?? ''}';

    _text(
      canvas,
      '$detail$price',
      c.translate(0, 8),
      TextStyle(
        color: onDark.withOpacity(soldOut ? 0.7 : 0.92),
        fontSize: math.max(9, 11 * scale),
        fontWeight: FontWeight.w600,
        shadows: const [Shadow(color: Color(0xCC0F1218), blurRadius: 3)],
      ),
    );
  }

  void _text(Canvas canvas, String value, Offset center, TextStyle style) {
    final tp = TextPainter(
      text: TextSpan(text: value, style: style),
      textDirection: textDirection,
      textAlign: TextAlign.center,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 160);
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(_SectionPainter old) =>
      old.selectedId != selectedId ||
      old.map != map ||
      old.sections != sections ||
      old.scale != scale;
}

/// Non-interactive context shared by the hall, section picker and mini-map.
class VenueFurniturePainter extends CustomPainter {
  const VenueFurniturePainter({
    required this.map,
    required this.scale,
    this.origin = Offset.zero,
    this.focusedId,
    this.drawSeats = true,
  });

  final SeatMap map;
  final double scale;
  final Offset origin;
  final int? focusedId;
  final bool drawSeats;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    final points = map.stagePoints;
    if (points.length >= 3) {
      final path = Path()
        ..addPolygon(points.map((p) => p * scale).toList(), true);
      canvas.drawPath(path, Paint()..color = const Color(0xFFD9D9D9));
      canvas.save();
      canvas.clipPath(path);
      _label(canvas, 'Stage', polygonLabelPoint(points) * scale,
          math.min(13.0, path.getBounds().width / 5));
      canvas.restore();
    }
    final paint = Paint();
    if (drawSeats && map.tables.any((t) => !t.isAccess) && points.isNotEmpty) {
      final colors = {for (final s in map.sections) s.id: _colorOf(s)};
      for (final seat in map.seats) {
        if (focusedId != null && seat.sectionId == focusedId) continue;
        paint.color = focusedId != null
            ? const Color(0xFF555861)
            : seat.selectable
                ? colors[seat.sectionId] ?? Colors.white
                : const Color(0xFF80838A);
        canvas.drawCircle(
          Offset(seat.x + seat.w / 2, seat.y + seat.h / 2) * scale,
          math.min(seat.w, seat.h) * scale * .47,
          paint,
        );
      }
    }
    paint.color = const Color(0xFFE5E7EB);
    for (final t in map.tables) {
      final center = Offset(t.x + t.w / 2, t.y + t.d / 2) * scale;
      final rect = Rect.fromCenter(
          center: Offset.zero, width: t.w * scale, height: t.d * scale);
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(t.rotation * math.pi / 180);
      if (t.isAccess) {
        _access(canvas, t, rect);
        canvas.restore();
        continue;
      }
      if (t.shape == TableShape.circle) {
        canvas.drawOval(rect, paint);
      } else {
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                rect, Radius.circular(rect.shortestSide * .12)),
            paint);
      }
      canvas.restore();
      final label = t.label;
      if (label != null && label.isNotEmpty) {
        _label(
            canvas,
            label,
            center,
            math.min(rect.shortestSide * .75,
                rect.shortestSide * 1.5 / label.length));
      }
    }
    canvas.restore();
  }

  void _access(Canvas canvas, VenueTable item, Rect rect) {
    if (rect.isEmpty) return;
    if (item.isGateMarking) {
      final path = Path();
      if (item.objectType == 'GATE_RECESS') {
        path.moveTo(rect.left, rect.top);
        path.lineTo(rect.left, rect.bottom);
        path.lineTo(rect.right, rect.bottom);
        path.lineTo(rect.right, rect.top);
      } else {
        path.moveTo(rect.left, 0);
        path.lineTo(rect.right, 0);
      }
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 6.4 * scale
            ..strokeCap = StrokeCap.square
            ..color = const Color(0xffcccccc));
      return;
    }
    final text = item.label?.trim() ?? '';
    final gate = item.objectType == 'GATE';
    final hasLabel = !gate || text.isNotEmpty;
    final w = rect.width, h = rect.height;
    if (gate) {
      final side = math.min(w, h) * (hasLabel ? .58 : .83);
      canvas.save();
      canvas.translate(0, hasLabel ? -h * .19 : 0);
      canvas.scale(side);
      final icon = Path()
        ..moveTo(-.19, -.16)
        ..lineTo(-.19, -.45)
        ..lineTo(.4, -.45)
        ..lineTo(.4, .45)
        ..lineTo(-.19, .45)
        ..lineTo(-.19, .16)
        ..moveTo(-.5, 0)
        ..lineTo(.12, 0)
        ..moveTo(-.06, -.18)
        ..lineTo(.12, 0)
        ..lineTo(-.06, .18);
      canvas.drawPath(
          icon,
          Paint()
            ..color = const Color(0xffcbd5e1)
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round
            ..strokeWidth = .075);
      canvas.restore();
    }
    if (!hasLabel) return;
    final label = text.isEmpty ? 'Entrance' : text;
    final name = label
        .replaceFirst(RegExp(r'^Entrance\s+', caseSensitive: false), '')
        .toLowerCase();
    final matching = map.sections.where((s) =>
        s.name.toLowerCase() == name ||
        s.name.toLowerCase().startsWith('$name '));
    final color = matching.length != 1
        ? const Color(0xff98ddb2)
        : Color.lerp(sectionColor(matching.first), Colors.white, .32)!;
    final tp = TextPainter(
        text: TextSpan(
            text: label,
            style: TextStyle(
                fontFamily: "Roboto",
                color: color,
                fontSize: 40,
                fontWeight: FontWeight.w600)),
        maxLines: 1,
        textDirection: TextDirection.ltr)
      ..layout();
    final fit = math.min(w / tp.width, h * (gate ? .38 : .94) / tp.height);
    canvas.save();
    canvas.translate(0, gate ? h * .31 : 0);
    canvas.scale(fit);
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
    tp.dispose();
  }

  void _label(Canvas canvas, String text, Offset center, double size) {
    if (size < 3) return;
    final tp = TextPainter(
      text: TextSpan(
          text: text,
          style: TextStyle(
              fontSize: size,
              fontFamily: "Roboto",
              fontWeight: FontWeight.w800,
              color: Colors.black)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
    tp.dispose();
  }

  @override
  bool shouldRepaint(VenueFurniturePainter old) =>
      old.map != map ||
      old.scale != scale ||
      old.origin != origin ||
      old.focusedId != focusedId ||
      old.drawSeats != drawSeats;
}

/// Parses the admin's `#RRGGBB`, falling back to a stable colour derived from the section id
/// so an uncoloured hall still reads as distinct areas rather than a wash of grey.
Color _colorOf(VenueSection s) {
  final hex = s.color?.replaceFirst('#', '');
  if (hex != null && hex.length == 6) {
    final value = int.tryParse(hex, radix: 16);
    if (value != null) return Color(value | 0xFF000000);
  }
  const fallback = [
    Color(0xFF2E75DC),
    Color(0xFF9A5CF5),
    Color(0xFF23A094),
    Color(0xFFE0803B),
    Color(0xFFD8574F),
    Color(0xFF3FA34D),
    Color(0xFFB4497E),
    Color(0xFF5C6BC0),
  ];
  return fallback[s.id % fallback.length];
}

/// Public so the seat view can outline the section the customer drilled into.
Color sectionColor(VenueSection s) => _colorOf(s);

class _NoBoundaries extends StatelessWidget {
  const _NoBoundaries();

  @override
  Widget build(BuildContext context) => const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'This hall has no section outlines yet.\nPick your seats from the map instead.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.black54),
          ),
        ),
      );
}
