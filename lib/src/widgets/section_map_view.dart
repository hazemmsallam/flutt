import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/seat_map.dart';
import '../theme/app_theme.dart';
import 'polygon_label.dart';

// The live viewer carries tier settings in a zero-footprint layout object.
// Keep it out of the furniture layer and the detailed map controls.
bool _hasFurniture(SeatMap map) =>
    map.tables.any((t) => !t.isAccess && t.w > 0 && t.d > 0);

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
    this.gaQuantities = const {},
    this.admissionStock = const {},
  });

  final SeatMap map;
  final ValueChanged<VenueSection> onSectionTap;
  final int? selectedSectionId;
  final Map<int, int> gaQuantities, admissionStock;

  bool _enabled(VenueSection s) =>
      !s.isGeneralAdmission ||
      (admissionStock[s.id] ?? s.available) > 0 ||
      (gaQuantities[s.id] ?? 0) > 0;

  @override
  Widget build(BuildContext context) {
    final drawable = map.sections.where((s) => s.hasBoundary).toList();

    if (drawable.isEmpty && map.stagePoints.isEmpty && map.tables.isEmpty) {
      return _NoBoundaries(
          hasAdmission: map.sections.any((s) => s.isGeneralAdmission));
    }

    final detailed = _hasFurniture(map) && map.stagePoints.isNotEmpty;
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
                    if (_enabled(s)) onSectionTap(s);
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
                  gaQuantities: Map.of(gaQuantities),
                  admissionStock: admissionStock,
                  textDirection: Directionality.of(context),
                ),
                size: Size(w, h),
              ),
            ),
          ),
        );
      },
    );
    // The booking screen already displays an interactive quantity strip.
    if (!detailed || admissionStock.isNotEmpty) return layout;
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
            final quantity = gaQuantities[s.id] ?? 0;
            final detail = quantity > 0
                ? '$quantity selected'
                : s.available <= 0
                    ? 'Sold out'
                    : s.price == null
                        ? '${s.available}'
                        : '${s.price!.toStringAsFixed(2)} ${s.currency ?? "JOD"}';
            return TextButton.icon(
              onPressed: _enabled(s) ? () => onSectionTap(s) : null,
              icon: Icon(Icons.circle, size: 11, color: _colorOf(s)),
              label: Text('${map.sectionLabel(s)} · $detail',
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

/// Shared by the section overview and mixed seat maps. A customer's own hold
/// may account for the last tickets, even when the public count is zero.
void paintAdmissionArea(Canvas canvas, SeatMap map, VenueSection section,
    double scale, int quantity, TextDirection direction,
    {bool focused = false, int? stock}) {
  final path = Path()
    ..addPolygon(section.points.map((p) => p * scale).toList(), true);
  final bounds = path.getBounds();
  if (bounds.isEmpty) return;
  final selected = quantity > 0;
  final available = stock ?? section.available;
  final soldOut = !selected && available <= 0;
  final color = _colorOf(section);
  canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(
            alpha: soldOut
                ? .1
                : selected || focused
                    ? .48
                    : .28));
  canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = selected || focused ? 3 : 1.6
        ..color = selected
            ? AppColors.orange
            : soldOut
                ? color.withValues(alpha: .35)
                : color);

  final center = path.contains(bounds.center)
      ? bounds.center
      : polygonLabelPoint(section.points) * scale;
  final detail = selected
      ? '$quantity selected'
      : soldOut
          ? 'Sold out'
          : '$available left';
  final price = section.price == null || soldOut
      ? ''
      : ' · ${section.price!.toStringAsFixed(2)} ${section.currency ?? ""}';
  final text = TextPainter(
      text: TextSpan(
          style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 12,
              shadows: [Shadow(blurRadius: 3, color: Colors.black)]),
          children: [
            TextSpan(text: '${map.sectionLabel(section)}\n'),
            TextSpan(
                text: '$detail$price',
                style: TextStyle(
                    color: selected ? AppColors.orange : Colors.white,
                    fontSize: 11)),
          ]),
      textDirection: direction,
      textAlign: TextAlign.center,
      maxLines: 2,
      ellipsis: '…')
    ..layout(maxWidth: bounds.width.clamp(90.0, 160.0).toDouble());
  final fit = math.min(
      1.0,
      math.min(
          bounds.width / (text.width + 12), bounds.height / (text.height + 6)));
  canvas.save();
  canvas.translate(center.dx, center.dy);
  canvas.scale(fit);
  final rect = Rect.fromCenter(
      center: Offset.zero, width: text.width + 12, height: text.height + 6);
  canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(7)),
      Paint()
        ..color = selected ? const Color(0xE6111111) : const Color(0x78000000));
  text.paint(canvas, Offset(-text.width / 2, -text.height / 2));
  text.dispose();
  canvas.restore();
}

class _SectionPainter extends CustomPainter {
  _SectionPainter({
    required this.sections,
    required this.map,
    required this.stagePoints,
    required this.scale,
    required this.selectedId,
    required this.gaQuantities,
    required this.admissionStock,
    required this.textDirection,
  });

  final List<VenueSection> sections;
  final SeatMap map;
  final List<Offset> stagePoints;
  final double scale;
  final int? selectedId;
  final Map<int, int> gaQuantities, admissionStock;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    final detailed = _hasFurniture(map) && stagePoints.isNotEmpty;
    if (stagePoints.isEmpty) _paintStage(canvas, size);

    for (final s in sections) {
      if (s.isGeneralAdmission) {
        paintAdmissionArea(
            canvas, map, s, scale, gaQuantities[s.id] ?? 0, textDirection,
            focused: s.id == selectedId, stock: admissionStock[s.id]);
        continue;
      }
      final path = _pathFor(s);
      final base = _colorOf(s);
      final soldOut = s.available <= 0;
      final selected = s.id == selectedId;

      canvas.drawPath(
        path,
        Paint()
          ..color =
              base.withValues(alpha: soldOut ? 0.10 : (selected ? 0.42 : 0.26)),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 3 : 1.6
          ..color = soldOut ? base.withValues(alpha: 0.35) : base,
      );

      if (!detailed) _paintLabel(canvas, s, path, soldOut);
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

    final detail = soldOut ? 'Sold out' : '${s.available} seats';
    final price = s.price == null
        ? ''
        : ' · ${s.price!.toStringAsFixed(2)} ${s.currency ?? ''}';

    _text(
      canvas,
      '$detail$price',
      c.translate(0, 8),
      TextStyle(
        color: onDark.withValues(alpha: soldOut ? 0.7 : 0.92),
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
      old.gaQuantities != gaQuantities ||
      old.admissionStock != admissionStock ||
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
    this.selectedTables = const {},
    this.heldTables = const {},
  });

  final SeatMap map;
  final double scale;
  final Offset origin;
  final int? focusedId;
  final bool drawSeats;
  final Set<int> selectedTables, heldTables;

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
    if (drawSeats && _hasFurniture(map) && points.isNotEmpty) {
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
    for (final t in map.tables) {
      if (t.w <= 0 || t.d <= 0) continue;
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
      final offer = map.offersById[t.id];
      final chosen = offer != null && selectedTables.contains(t.id);
      final blocked =
          offer != null && !offer.selectable && !heldTables.contains(t.id);
      paint.color = chosen
          ? const Color(0xFFFF7900)
          : blocked
              ? Colors.grey
              : const Color(0xFFE5E7EB);
      if (t.shape == TableShape.circle) {
        canvas.drawOval(rect, paint);
      } else {
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                rect, Radius.circular(rect.shortestSide * .12)),
            paint);
      }
      canvas.restore();
      final label = offer == null
          ? t.label
          : '${chosen ? "✓ " : blocked ? "× " : ""}${offer.label}';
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
      old.selectedTables != selectedTables ||
      old.heldTables != heldTables ||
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
  const _NoBoundaries({required this.hasAdmission});
  final bool hasAdmission;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            hasAdmission
                ? 'Choose a section above to set your ticket quantity.'
                : 'This hall has no section outlines yet.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      );
}
