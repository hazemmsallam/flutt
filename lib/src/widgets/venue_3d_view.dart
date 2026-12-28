import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../models/seat_map.dart';
import '../booking/selection_policy.dart';
import '../theme/seat_colors.dart';
import 'polygon_label.dart';

/// Renders a [SeatMap] as an interactive 3D venue — the same layout the admin
/// created, using the same coordinate system, so chairs and tables line up with
/// the web preview.
///
/// This is a dependency-free renderer: it projects the stored layout into a
/// small perspective camera and paints it with a [CustomPainter] (painter's
/// algorithm + back-face culling). Chairs stay tap-selectable exactly like the
/// 2D map; tables are drawn for context only and are never hit-tested.
///
/// Gestures: one-finger drag orbits, two-finger pinch zooms, tap selects a chair.
class Venue3DView extends StatefulWidget {
  const Venue3DView({
    super.key,
    required this.map,
    required this.selectedIds,
    required this.onToggle,
    this.heldIds = const {},
    this.onFocusTable,
    this.controller,
    this.selectedSectionId,
    this.onSectionTap,
  });

  final SeatMap map;
  final Set<int> selectedIds;
  final Set<int> heldIds;
  final ValueChanged<Seat> onToggle;
  final ValueChanged<Rect>? onFocusTable;
  final TransformationController? controller;

  /// Currently selected general-admission section, if any (highlighted).
  final int? selectedSectionId;

  /// Called when the customer taps a selectable general-admission section.
  final ValueChanged<VenueSection>? onSectionTap;

  @override
  State<Venue3DView> createState() => _Venue3DViewState();
}

class _Venue3DViewState extends State<Venue3DView> {
  // Logical pixels per world metre — matches the admin 3D preview scale.
  static const double _ppm = 52.0;

  ui.Image? _room;
  ui.Image? _linen, _chair, _back;
  @override
  void initState() {
    super.initState();
    if (widget.map.seatMap3d) _loadMaterials();
  }

  Future<void> _loadMaterials() async {
    Future<ui.Image> decode(String name, int width) async {
      final data = await rootBundle.load('assets/venue/$name.png');
      final codec = await ui.instantiateImageCodec(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          targetWidth: width);
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    }

    try {
      final images = await Future.wait([
        decode('ballroom', 1672),
        decode('linen', 512),
        decode('chair', 384),
        decode('back', 384)
      ], cleanUp: (ui.Image i) => i.dispose());
      if (!mounted) {
        for (final i in images) {
          i.dispose();
        }
        return;
      }
      setState(() {
        _room = images[0];
        _linen = images[1];
        _chair = images[2];
        _back = images[3];
      });
    } catch (error) {
      debugPrint('Using the painted hall fallback: $error');
    }
  }

  @override
  void dispose() {
    _room?.dispose();
    _linen?.dispose();
    _chair?.dispose();
    _back?.dispose();
    super.dispose();
  }

  double _azimuth = 0.6;
  double _elevation = 0.72;
  late double _distance;
  bool _initialised = false;

  // Gesture anchors (captured at the start of a scale/drag).
  double _azStart = 0;
  double _elStart = 0;
  double _distStart = 0;
  Offset _focalStart = Offset.zero;

  Size _viewport = Size.zero;

  double get _worldWidth => widget.map.layoutWidth / _ppm;
  double get _worldDepth => widget.map.layoutHeight / _ppm;
  double get _span => math.max(_worldWidth, _worldDepth);

  void _ensureInit() {
    if (_initialised) return;
    _distance = _span * 1.7 + 4;
    _initialised = true;
  }

  double get _minDistance => 2.5;
  double get _maxDistance => _span * 6 + 24;

  void _onScaleStart(ScaleStartDetails d) {
    _azStart = _azimuth;
    _elStart = _elevation;
    _distStart = _distance;
    _focalStart = d.localFocalPoint;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    setState(() {
      // Zoom from pinch scale.
      if ((d.scale - 1).abs() > 0.001) {
        _distance = (_distStart / d.scale).clamp(_minDistance, _maxDistance);
      }
      // Orbit from focal-point travel since the gesture started.
      final delta = d.localFocalPoint - _focalStart;
      _azimuth = _azStart - delta.dx * 0.008;
      _elevation = (_elStart - delta.dy * 0.008).clamp(0.12, 1.45);
    });
  }

  void _onTapUp(TapUpDetails d) {
    final cam = _camera(_viewport);
    if (cam == null) return;
    // Chairs take priority; a tap that misses every chair may still hit a GA section.
    final seat = _hitTestChair(cam, d.localPosition);
    if (seat != null) {
      widget.onToggle(seat);
      return;
    }
    if (widget.onFocusTable != null) {
      for (final table in widget.map.tables) {
        if (table.objectType != 'TABLE') continue;
        final cx = (table.x + table.w / 2) / _ppm - _worldWidth / 2;
        final cz = (table.y + table.d / 2) / _ppm - _worldDepth / 2;
        final y = (table.z + table.height) / _ppm;
        final corners = table.shape == TableShape.circle
            ? _ellipseFootprint(
                cx, cz, table.w / _ppm, table.d / _ppm, table.rotation, y, 20)
            : _footprint(
                cx, cz, table.w / _ppm, table.d / _ppm, table.rotation, y);
        final pts = corners
            .map(cam.project)
            .whereType<_Projected>()
            .map((v) => v.screen)
            .toList();
        if (pts.length == corners.length &&
            _pointInPolygon(d.localPosition, pts)) {
          widget.onFocusTable!((Path()..addPolygon(pts, true)).getBounds());
          return;
        }
      }
    }
    if (widget.onSectionTap != null) {
      final section = _hitTestSection(cam, d.localPosition);
      if (section != null) widget.onSectionTap!(section);
    }
  }

  // A layout-pixel point mapped into world space at height [y].
  _Vec3 _worldPoint(Offset p, double y) => _Vec3(
        p.dx / _ppm - _worldWidth / 2,
        y,
        p.dy / _ppm - _worldDepth / 2,
      );

  VenueSection? _hitTestSection(_OrbitCamera cam, Offset p) {
    VenueSection? best;
    double bestDepth = double.infinity;
    for (final section in widget.map.sections) {
      if (!section.gaSelectable || !section.hasBoundary) continue;
      final projected = <Offset>[];
      var depth = 0.0;
      var ok = true;
      for (final pt in section.points) {
        final pr = cam.project(_worldPoint(pt, 0.02));
        if (pr == null) {
          ok = false;
          break;
        }
        projected.add(pr.screen);
        depth += pr.depth;
      }
      if (!ok) continue;
      if (_pointInPolygon(p, projected) && depth < bestDepth) {
        bestDepth = depth;
        best = section;
      }
    }
    return best;
  }

  _OrbitCamera? _camera(Size size) {
    if (size.isEmpty) return null;
    _ensureInit();
    if (widget.map.seatMap3d) {
      // Fit the projected hall, including the near corners and back wall.
      const angle = .79;
      final distance = _span * 1.34 + 6;
      final halfWidth = _worldWidth / 2 + 1.3,
          halfDepth = _worldDepth / 2 + 1.3;
      final front = distance - halfDepth * math.cos(angle);
      final rear = distance + halfDepth * math.cos(angle) - 4 * math.sin(angle);
      final vertical = math.max(halfDepth * math.sin(angle) / front,
          (halfDepth * math.sin(angle) + 4 * math.cos(angle)) / rear);
      final focal = .48 *
          math.min(size.width * front / halfWidth, size.height / vertical);
      return _OrbitCamera(
          azimuth: 0,
          elevation: angle,
          distance: distance,
          viewport: size,
          focal: focal);
    }
    return _OrbitCamera(
      azimuth: _azimuth,
      elevation: _elevation,
      distance: _distance,
      viewport: size,
      focal: size.shortestSide * 1.15,
    );
  }

  // Chair centre in world space (y is up; seat.y maps to world depth/z).
  _Vec3 _seatCentre(Seat s) => _Vec3(
        (s.x + s.w / 2) / _ppm - _worldWidth / 2,
        0,
        (s.y + s.h / 2) / _ppm - _worldDepth / 2,
      );

  Seat? _hitTestChair(_OrbitCamera cam, Offset p) {
    Seat? best;
    double nearest = double.infinity;
    final zoom =
        context.findRenderObject()?.getTransformTo(null).getMaxScaleOnAxis() ??
            1;
    // Keep the touch allowance in screen pixels after InteractiveViewer transforms.
    // A sold seat participates too: never jump across it to a free neighbour.
    for (final seat in widget.map.seats) {
      final centre = _seatCentre(seat);
      final pr = cam.project(_Vec3(centre.x, .44, centre.z));
      if (pr == null) continue;
      final pitch = cam.focal / pr.depth;
      final radius = math.max(seat.w, seat.h) / _ppm * pitch;
      final distance = (p - pr.screen).distance;
      if (distance > radius * 1.3 + 8 / zoom) continue;
      final bounds = _chairBounds(
          pr.screen, seat.w / _ppm * pitch, _frontFacing(seat, widget.map));
      final hit = bounds.contains(p);
      if (!hit &&
          !bounds.inflate(math.min(8 / zoom, radius * .18)).contains(p)) {
        continue;
      }
      final score = distance + (hit ? 0 : radius * .48);
      if (score < nearest) {
        nearest = score;
        best = seat;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewport = Size(constraints.maxWidth, constraints.maxHeight);
        final cam = _camera(_viewport);
        final scene = _VenuePainter(
            map: widget.map,
            room: _room,
            linen: _linen,
            chair: _chair,
            back: _back,
            selectedIds: widget.selectedIds,
            heldIds: widget.heldIds,
            selectedSectionId: widget.selectedSectionId,
            camera: cam,
            ppm: _ppm,
            worldWidth: _worldWidth,
            worldDepth: _worldDepth);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // The booking screen pans and scales the projected scene as one layer.
          onScaleStart: widget.map.seatMap3d ? null : _onScaleStart,
          onScaleUpdate: widget.map.seatMap3d ? null : _onScaleUpdate,
          onTapUp: _onTapUp,
          child: CustomPaint(
              foregroundPainter: _SeatBadges(scene, widget.controller),
              child: RepaintBoundary(
                  child: CustomPaint(size: _viewport, painter: scene))),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Geometry helpers
// ---------------------------------------------------------------------------

class _Vec3 {
  const _Vec3(this.x, this.y, this.z);
  final double x;
  final double y;
  final double z;

  _Vec3 operator +(_Vec3 o) => _Vec3(x + o.x, y + o.y, z + o.z);
  _Vec3 operator -(_Vec3 o) => _Vec3(x - o.x, y - o.y, z - o.z);
  _Vec3 scale(double s) => _Vec3(x * s, y * s, z * s);
  double dot(_Vec3 o) => x * o.x + y * o.y + z * o.z;
  _Vec3 cross(_Vec3 o) =>
      _Vec3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x);
  double get length => math.sqrt(x * x + y * y + z * z);
  _Vec3 get normalized {
    final l = length;
    return l == 0 ? const _Vec3(0, 0, 0) : _Vec3(x / l, y / l, z / l);
  }
}

class _Projected {
  const _Projected(this.screen, this.depth);
  final Offset screen;
  final double depth; // camera-forward distance
}

class _OrbitCamera {
  _OrbitCamera({
    required this.azimuth,
    required this.elevation,
    required this.distance,
    required this.viewport,
    required this.focal,
  }) {
    eye = _Vec3(
      distance * math.cos(elevation) * math.sin(azimuth),
      distance * math.sin(elevation),
      distance * math.cos(elevation) * math.cos(azimuth),
    );
    const target = _Vec3(0, 0, 0);
    forward = (target - eye).normalized;
    const worldUp = _Vec3(0, 1, 0);
    right = forward.cross(worldUp).normalized;
    up = right.cross(forward).normalized;
  }

  final double azimuth;
  final double elevation;
  final double distance;
  final Size viewport;
  final double focal;

  late final _Vec3 eye;
  late final _Vec3 forward;
  late final _Vec3 right;
  late final _Vec3 up;

  _Projected? project(_Vec3 p) {
    final rel = p - eye;
    final camZ = rel.dot(forward);
    if (camZ <= 0.05) return null; // behind camera / too close
    final camX = rel.dot(right);
    final camY = rel.dot(up);
    final sx = viewport.width / 2 + focal * camX / camZ;
    final sy = viewport.height / 2 - focal * camY / camZ;
    return _Projected(Offset(sx, sy), camZ);
  }
}

/// Footprint corners (CCW) of a w x d rectangle centred at (cx,cz), rotated
/// [rotDeg] about the vertical axis, all at height [y].
List<_Vec3> _footprint(
    double cx, double cz, double w, double d, double rotDeg, double y) {
  final hw = w / 2, hd = d / 2;
  final th = rotDeg * math.pi / 180;
  final c = math.cos(th), s = math.sin(th);
  const locals = [
    [-1.0, -1.0],
    [1.0, -1.0],
    [1.0, 1.0],
    [-1.0, 1.0],
  ];
  return locals.map((l) {
    final dx = l[0] * hw, dz = l[1] * hd;
    return _Vec3(cx + dx * c - dz * s, y, cz + dx * s + dz * c);
  }).toList();
}

/// Footprint corners for an ellipse (used for circular tables), [n] segments.
List<_Vec3> _ellipseFootprint(
    double cx, double cz, double w, double d, double rotDeg, double y, int n) {
  final rx = w / 2, rz = d / 2;
  final th = rotDeg * math.pi / 180;
  final c = math.cos(th), s = math.sin(th);
  final out = <_Vec3>[];
  for (var i = 0; i < n; i++) {
    final a = (i / n) * 2 * math.pi;
    final dx = math.cos(a) * rx, dz = math.sin(a) * rz;
    out.add(_Vec3(cx + dx * c - dz * s, y, cz + dx * s + dz * c));
  }
  return out;
}

bool _pointInPolygon(Offset p, List<Offset> poly) {
  var inside = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final a = poly[i], b = poly[j];
    final intersect = (a.dy > p.dy) != (b.dy > p.dy) &&
        p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx;
    if (intersect) inside = !inside;
  }
  return inside;
}

// ---------------------------------------------------------------------------
// Painter
// ---------------------------------------------------------------------------

// Preserve warm metal highlights while tinting the neutral upholstery.
ColorFilter _fabricTint(Color color, bool silver) {
  List<double> channel(double tint, int index) {
    final warm = (1 - tint) * 1.65 + (silver ? (index - 1) * .52 : 0);
    final row = [warm, 0.0, -warm, 0.0, -25 * warm];
    row[index] += .17 + .83 * tint;
    return row;
  }

  return ColorFilter.matrix([
    ...channel(color.r, 0),
    ...channel(color.g, 1),
    ...channel(color.b, 2),
    0,
    0,
    0,
    1,
    0
  ]);
}

bool _frontFacing(Seat seat, SeatMap map) {
  double best = double.infinity;
  bool front = true;
  for (final t in map.tables) {
    if (t.isAccess || t.objectType == 'SCREEN') continue;
    final dx = t.x + t.w / 2 - seat.x - seat.w / 2,
        dy = t.y + t.d / 2 - seat.y - seat.h / 2;
    final d = dx * dx + dy * dy;
    if (d < best) {
      best = d;
      front = dy >= 0;
    }
  }
  return front;
}

Rect _chairBounds(Offset p, double w, bool front) => Rect.fromLTWH(
    p.dx - w * .49, p.dy - w * (front ? 1.05 : .72), w * .98, w * 1.76);

class _Face {
  _Face(this.world, this.color, this.camera,
      {this.seat, this.table, this.upholstery = false});
  final VenueTable? table;
  final Seat? seat;
  final bool upholstery;

  final List<_Vec3> world;
  final Color color;
  final _OrbitCamera camera;

  List<Offset>? _screen;
  double _depth = 0;
  bool _visible = false;

  static final _Vec3 _light = const _Vec3(-0.4, 1.0, 0.35).normalized;

  void prepare() {
    // Project every corner; a face is drawn only if all corners are in front of
    // the camera. Occlusion is handled by depth-sorting faces (painter's
    // algorithm), so no back-face culling is needed — nearer faces overpaint
    // farther ones, which keeps the result correct regardless of winding.
    final pts = <Offset>[];
    var depth = 0.0;
    for (final v in world) {
      final pr = camera.project(v);
      if (pr == null) {
        _visible = false;
        return;
      }
      pts.add(pr.screen);
      depth += pr.depth;
    }
    _screen = pts;
    _depth = depth / world.length;
    _visible = true;
  }

  Color get shaded {
    final n = (world[1] - world[0]).cross(world[2] - world[0]).normalized;
    final lambert = 0.62 + 0.38 * n.dot(_light).abs();
    return Color.fromARGB(
      (color.a * 255).round(),
      (color.r * 255 * lambert).clamp(0, 255).round(),
      (color.g * 255 * lambert).clamp(0, 255).round(),
      (color.b * 255 * lambert).clamp(0, 255).round(),
    );
  }
}

// Only the small seat badges repaint during pan and zoom. Their centres use
// exactly the same projection as the cushion hit test.
class _SeatBadges extends CustomPainter {
  _SeatBadges(this.scene, this.controller) : super(repaint: controller);
  final _VenuePainter scene;
  final TransformationController? controller;

  @override
  void paint(Canvas canvas, Size size) {
    final cam = scene.camera;
    if (cam == null) return;
    final zoom = controller?.value.getMaxScaleOnAxis() ?? 1;
    final start = controller?.toScene(Offset.zero) ?? Offset.zero;
    final visible = (start & (size / zoom)).inflate(12 / zoom);
    final fill = Paint();
    final outline = Paint()..style = PaintingStyle.stroke;
    for (final seat in scene.map.seats) {
      final chosen = scene.selectedIds.contains(seat.id);
      final center = cam.project(_Vec3(
          (seat.x + seat.w / 2) / scene.ppm - scene.worldWidth / 2,
          .44,
          (seat.y + seat.h / 2) / scene.ppm - scene.worldDepth / 2));
      if (center == null || !visible.contains(center.screen)) continue;
      final span = seat.w * cam.focal / center.depth / scene.ppm * zoom;
      if (!chosen && span < 12) continue;
      final active = SelectionPolicy.seat(seat, scene.map, scene.heldIds);
      final radius = chosen
          ? (span * .47).clamp(3.2, 20.0)
          : (span * .43).clamp(5.0, 18.0);
      final number = seat.seatNumber?.toString() ?? seat.label;
      canvas.save();
      canvas.translate(center.screen.dx, center.screen.dy);
      canvas.scale(1 / zoom);
      fill.color = chosen
          ? const Color(0xffff7500)
          : active
              ? const Color(0xf427201d)
              : const Color(0xf4575757);
      outline
        ..color = chosen
            ? Colors.white
            : active
                ? const Color(0xffffda96)
                : Colors.grey
        ..strokeWidth = radius * .11;
      canvas.drawCircle(Offset.zero, radius, fill);
      canvas.drawCircle(Offset.zero, radius, outline);
      if (span >= 12) {
        final tp = TextPainter(
            text: TextSpan(
                text: active ? number : '×',
                style: TextStyle(
                    fontSize: radius * 1.23,
                    fontFamily: 'Roboto',
                    color: chosen ? Colors.black : Colors.white,
                    fontWeight: FontWeight.bold)),
            textDirection: TextDirection.ltr,
            maxLines: 1)
          ..layout();
        canvas.scale(math.min(1.0, radius * 1.52 / math.max(1, tp.width)));
        tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
        tp.dispose();
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_SeatBadges old) =>
      old.scene != scene || old.controller != controller;
}

class _VenuePainter extends CustomPainter {
  _VenuePainter({
    required this.map,
    required this.selectedIds,
    required this.heldIds,
    required this.selectedSectionId,
    required this.camera,
    required this.room,
    required this.linen,
    required this.chair,
    required this.back,
    required this.ppm,
    required this.worldWidth,
    required this.worldDepth,
  });

  final SeatMap map;
  final Set<int> selectedIds;
  final Set<int> heldIds;
  final int? selectedSectionId;
  final _OrbitCamera? camera;
  final ui.Image? room, linen, chair, back;
  final double ppm;
  final double worldWidth;
  final double worldDepth;

  late final _colors = {for (final s in map.sections) s.id: _sectionColor(s)};
  static const _tableTop = Color(0xFFF6DDB4);
  static const _tablePedestal = Color(0xFF6B4423);

  // Fallback palette (used when a section carries no colour) — dynamic, not category-based.
  static const _palette = [
    Color(0xFF2E75DC),
    Color(0xFF9A5CF5),
    Color(0xFF23A094),
    Color(0xFFE0803B),
    Color(0xFFD8574F),
    Color(0xFF3FA34D),
    Color(0xFFB4497E),
    Color(0xFF5C6BC0),
  ];

  Color _sectionColor(VenueSection s) {
    final hex = s.color;
    if (hex != null && hex.isNotEmpty) {
      var v = hex.replaceFirst('#', '');
      if (v.length == 6) v = 'FF$v';
      final n = int.tryParse(v, radix: 16);
      if (n != null) return Color(n);
    }
    return _palette[s.id.abs() % _palette.length];
  }

  /// Draws each section's boundary as a translucent floor decal with an outline. Selectable GA
  /// sections read brighter; the selected one is highlighted. Seated sections are context only.
  void _paintSections(Canvas canvas, _OrbitCamera cam) {
    for (final section in map.sections) {
      if (!section.hasBoundary ||
          (map.seatMap3d && !section.isGeneralAdmission)) {
        continue;
      }
      final pts = <Offset>[];
      var ok = true;
      for (final p in section.points) {
        final pr = cam.project(_Vec3(
            p.dx / ppm - worldWidth / 2, 0.02, p.dy / ppm - worldDepth / 2));
        if (pr == null) {
          ok = false;
          break;
        }
        pts.add(pr.screen);
      }
      if (!ok || pts.length < 3) continue;

      final base = _sectionColor(section);
      final selected = section.id == selectedSectionId;
      final ga = section.isGeneralAdmission;
      final fillAlpha =
          selected ? 0.55 : (ga && section.available > 0 ? 0.34 : 0.18);
      final path = _poly(pts);
      canvas.drawPath(path, Paint()..color = base.withValues(alpha: fillAlpha));
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = selected ? 2.4 : 1.4
            ..color = base.withValues(alpha: 0.95));

      // Label GA sections with their name/price/availability at the polygon centroid.
      if (ga) {
        var cx = 0.0, cy = 0.0;
        for (final o in pts) {
          cx += o.dx;
          cy += o.dy;
        }
        cx /= pts.length;
        cy /= pts.length;
        _paintSectionLabel(canvas, section, Offset(cx, cy));
      }
    }
  }

  void _paintSectionLabel(Canvas canvas, VenueSection s, Offset at) {
    final priceText = s.price == null
        ? ''
        : '\n${s.price!.toStringAsFixed(2)} ${s.currency ?? ''}'.trimRight();
    final avail = s.available > 0 ? '${s.available} left' : 'Sold out';
    final tp = TextPainter(
      text: TextSpan(
        text: map.sectionLabel(s),
        style: const TextStyle(
            color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13),
        children: [
          TextSpan(
              text: '$priceText\n$avail',
              style: const TextStyle(
                  color: Colors.white70,
                  fontWeight: FontWeight.w500,
                  fontSize: 11)),
        ],
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 160);
    tp.paint(canvas, at - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final cam = camera;
    if (cam == null) return;

    canvas.drawRect(
        Offset.zero & size, Paint()..color = const Color(0xff0a0a0a));

    _paintFloor(canvas, cam);
    _paintSections(canvas, cam);
    if (room != null) {
      final shadow = Paint()..color = const Color(0x770f0705);
      for (final t in map.tables.where((o) => !o.isAccess)) {
        final points = _footprint(
                (t.x + t.w / 2) / ppm - worldWidth / 2,
                (t.y + t.d / 2) / ppm - worldDepth / 2,
                t.w / ppm + .18,
                t.d / ppm + .32,
                t.rotation,
                0)
            .map(cam.project)
            .whereType<_Projected>()
            .map((p) => p.screen)
            .toList();
        if (points.length == 4) canvas.drawPath(_poly(points), shadow);
      }
    }

    final faces = <_Face>[];
    _addStage(faces, cam);
    for (final table in map.tables) {
      _addTable(faces, cam, table);
    }
    for (final seat in map.seats) {
      _addSeat(faces, cam, seat);
    }

    for (final f in faces) {
      f.prepare();
    }
    final visible = faces.where((f) => f._visible).toList()
      ..sort((a, b) => b._depth.compareTo(a._depth)); // far first

    final fill = Paint()..style = PaintingStyle.fill;
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6
      ..color = const Color(0x22000000);
    final cloth = linen == null
        ? null
        : ui.ImageShader(linen!, TileMode.repeated, TileMode.repeated,
            Matrix4.identity().storage,
            filterQuality: FilterQuality.medium);
    final fabric = Paint()..shader = cloth;
    final piping = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .19
      ..color = const Color(0xa6ffdf9c);
    final paints = <Color, Paint>{};
    final shadowPaint = Paint()..color = const Color(0x660f0705);
    for (final f in visible) {
      final seat = f.seat;
      if (seat != null) {
        final front = _frontFacing(seat, map);
        final img = (front ? chair : back)!;
        final w = seat.w / ppm * cam.focal / f._depth;
        final p = (f._screen![0] + f._screen![2]) / 2;
        final r = _chairBounds(p, w, front);
        canvas.drawOval(
            Rect.fromCenter(
                center: r.bottomCenter - Offset(0, .08 * w),
                width: w,
                height: .28 * w),
            shadowPaint);
        final brush = paints.putIfAbsent(
            f.color,
            () => Paint()
              ..filterQuality = FilterQuality.medium
              ..colorFilter =
                  _fabricTint(f.color, map.venueStyle.endsWith('-SILVER')));
        canvas.drawImageRect(
            img,
            Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            Rect.fromCenter(
                center: r.center,
                width: w * (front ? 1.33 : 1.06),
                height: r.height),
            brush);
        continue;
      }
      final path = _poly(f._screen!);
      fill.color = f.shaded;
      if (f.table != null &&
          cloth != null &&
          f.table!.shape != TableShape.circle) {
        final t = f.table!;
        final repeats = (math.max(t.w, t.d) / math.max(1, math.min(t.w, t.d)))
            .round()
            .clamp(1, 24);
        final u = linen!.width.toDouble() * repeats,
            v = linen!.height.toDouble();
        final corners = f._screen!;
        final vertices = ui.Vertices(
            ui.VertexMode.triangleFan,
            t.w >= t.d
                ? corners
                : [corners[1], corners[2], corners[3], corners[0]],
            textureCoordinates: [
              Offset.zero,
              Offset(u, 0),
              Offset(u, v),
              Offset(0, v)
            ]);
        canvas.drawVertices(vertices, BlendMode.srcOver, fabric);
        vertices.dispose();
      } else if (f.upholstery && !path.getBounds().isEmpty) {
        final box = path.getBounds();
        fill.shader = ui.Gradient.linear(box.topLeft, box.bottomRight, [
          Color.lerp(f.color, Colors.white, .28)!,
          f.color,
          Color.lerp(f.color, Colors.black, .4)!
        ], const [
          0,
          .48,
          1
        ]);
        canvas.drawPath(path, fill);
        fill.shader = null;
      } else {
        canvas.drawPath(path, fill);
      }
      canvas.drawPath(path, f.upholstery ? piping : edge);
    }

    cloth?.dispose();
    if (room != null && map.stagePoints.length >= 3) {
      final rim = map.stagePoints
          .map((pt) => cam
              .project(_Vec3(pt.dx / ppm - worldWidth / 2, .38,
                  pt.dy / ppm - worldDepth / 2))!
              .screen)
          .toList();
      final stagePath = _poly(rim);
      final b = stagePath.getBounds();
      if (!b.isEmpty) {
        canvas.drawPath(
            stagePath,
            Paint()
              ..shader = const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xff665451),
                    Color(0xffe2cabb),
                    Color(0xffb0a19b),
                    Color(0xff65534b)
                  ]).createShader(b));
        canvas.drawPath(
            stagePath,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = .8
              ..color = const Color(0xfff6d9a2));
        for (int i = 0; i < rim.length; i++) {
          final a = rim[i], z = rim[(i + 1) % rim.length];
          if ((a.dy - z.dy).abs() < b.height * .5) continue;
          for (int j = 1; j < 8; j++) {
            final o = Offset.lerp(a, z, j / 8)!;
            final rect = Rect.fromCircle(center: o, radius: b.width * .038);
            canvas.drawCircle(
                o,
                rect.width / 2,
                Paint()
                  ..shader = const RadialGradient(
                          colors: [Color(0xfffffbdd), Color(0x00ffc882)])
                      .createShader(rect));
          }
        }
      }
    }
    _paintStageLabel(canvas, cam);
    if (map.seatMap3d) {
      _paintSigns(canvas, cam);
    }
  }

  Path _poly(List<Offset> pts) {
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      path.lineTo(pts[i].dx, pts[i].dy);
    }
    return path..close();
  }

  void _paintRoom(Canvas canvas, _OrbitCamera cam, double hw, double hd,
      List<Offset> floor) {
    Offset p(double x, double y, double z) =>
        cam.project(_Vec3(x, y, z))!.screen;
    final span = math.min(hw, hd);
    final height = math.min(4.6, span * .45);
    final floorPath = _poly(floor);
    final bounds = floorPath.getBounds();
    canvas.drawPath(
        floorPath,
        Paint()
          ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xff46352e),
                Color(0xff967455),
                Color(0xff4a362c)
              ]).createShader(bounds));
    final trim = Paint()
      ..color = const Color(0x70e8b979)
      ..style = PaintingStyle.stroke
      ..strokeWidth = .7;
    canvas.drawPath(floorPath, trim);
    // Repeating carpet diamonds follow the same perspective as the furniture.
    final carpet = Paint()
      ..color = const Color(0x16ffde97)
      ..style = PaintingStyle.stroke
      ..strokeWidth = .45;
    for (int r = 0; r < 14; r++) {
      for (int c = 0; c < 24; c++) {
        final x = hw * ((2 * c + 1) / 24 - 1), z = hd * ((2 * r + 1) / 14 - 1);
        canvas.drawPath(
            _poly([
              p(x - hw / 24, 0, z),
              p(x, 0, z - hd / 14),
              p(x + hw / 24, 0, z),
              p(x, 0, z + hd / 14)
            ]),
            carpet);
      }
    }
    void wall(double x0, double z0, double x1, double z1, int count) {
      Offset at(double f, double v) =>
          p(x0 + (x1 - x0) * f, height * v, z0 + (z1 - z0) * f);
      for (int i = 0; i < count; i++) {
        final left = i / count, right = (i + 1) / count;
        final panel =
            _poly([at(left, 0), at(right, 0), at(right, 1), at(left, 1)]);
        final b = panel.getBounds();
        canvas.drawPath(
            panel,
            Paint()
              ..shader = const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xfff0c68c),
                    Color(0xff976d49),
                    Color(0xff4e372d)
                  ]).createShader(b));
        canvas.drawPath(panel, trim);
        final inset = .14 / count;
        final drape = _poly([
          at(left + inset, .04),
          at(right - inset, .04),
          at(right - inset, .86),
          at(left + inset, .86)
        ]);
        canvas.drawPath(
            drape,
            Paint()
              ..shader = const LinearGradient(colors: [
                Color(0xff492323),
                Color(0xff925039),
                Color(0xff32191e)
              ]).createShader(b));
        canvas.drawPath(drape, trim);
        final center = at(left, .62);
        final radius = (center - at(left, .95)).distance;
        if (radius > 0) {
          canvas.drawCircle(
              center,
              radius,
              Paint()
                ..shader = const RadialGradient(
                        colors: [Color(0xffffefab), Color(0x00ffbc44)])
                    .createShader(
                        Rect.fromCircle(center: center, radius: radius)));
          canvas.drawCircle(
              center, radius * .18, Paint()..color = const Color(0xffffefbe));
        }
      }
    }

    wall(-hw, -hd, hw, -hd, 14);
    wall(-hw, -hd, -hw, hd, 8);
    wall(hw, -hd, hw, hd, 8);
    if (map.stagePoints.length >= 3) {
      final stage = Rect.fromPoints(
          Offset(map.stagePoints.map((p) => p.dx).reduce(math.min),
              map.stagePoints.map((p) => p.dy).reduce(math.min)),
          Offset(map.stagePoints.map((p) => p.dx).reduce(math.max),
              map.stagePoints.map((p) => p.dy).reduce(math.max)));
      final x = stage.center.dx / ppm - worldWidth / 2,
          z = stage.top / ppm - worldDepth / 2;
      final w = stage.width / ppm;
      final back = _poly([
        p(x - w / 2, 0, z),
        p(x + w / 2, 0, z),
        p(x + w / 2, height, z),
        p(x - w / 2, height, z)
      ]);
      canvas.drawPath(back, Paint()..color = const Color(0xff241c21));
      canvas.drawPath(back, trim);
      for (int i = 0; i < 8; i++) {
        final source = p(x + w * ((i + .5) / 8 - .5), height * .92, z);
        final target = p(x + w * ((i + .5) / 8 - .5) * .53, 0, z);
        canvas.drawPath(
            _poly([
              source,
              target - Offset((source - target).distance * .32, 0),
              target + Offset((source - target).distance * .32, 0)
            ]),
            Paint()
              ..shader = ui.Gradient.linear(source, target,
                  [const Color(0xddffe9ac), const Color(0x00fff9de)]));
        canvas.drawCircle(source, 1, Paint()..color = const Color(0xffffedb8));
      }
    }
  }

  void _paintSigns(Canvas canvas, _OrbitCamera cam) {
    void label(
        String text, Offset center, double width, double height, Color color) {
      if (width <= 0 || height <= 0 || text.isEmpty) return;
      final tp = TextPainter(
          text: TextSpan(
              text: text,
              style: TextStyle(
                  fontFamily: 'Roboto',
                  fontWeight: FontWeight.bold,
                  color: color,
                  fontSize: 28)),
          textDirection: TextDirection.ltr,
          maxLines: 1)
        ..layout();
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.scale(math.min(width / tp.width, height / tp.height));
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      canvas.restore();
      tp.dispose();
    }

    for (final t in map.tables) {
      if (t.isGateMarking || t.objectType == 'SCREEN') continue;
      final x = (t.x + t.w / 2) / ppm - worldWidth / 2,
          z = (t.y + t.d / 2) / ppm - worldDepth / 2;
      final h = (t.height + t.z) / ppm;
      final top = cam.project(_Vec3(x, h, z));
      if (top == null) continue;
      final scale = cam.focal / top.depth / ppm;
      if (t.isAccess) {
        final gate = t.objectType == 'GATE';
        final w = t.w * scale;
        final bottom = cam.project(_Vec3(x, t.z / ppm, z))!.screen;
        if (gate) {
          final size = math.min(w * .4, (bottom - top.screen).distance * .72);
          final center = Offset.lerp(top.screen, bottom, .55)!;
          canvas.drawPath(
              Path()
                ..moveTo(center.dx - size * .45, center.dy)
                ..lineTo(center.dx + size * .45, center.dy)
                ..moveTo(center.dx, center.dy - size * .4)
                ..lineTo(center.dx + size * .45, center.dy)
                ..lineTo(center.dx, center.dy + size * .4),
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = size * .13
                ..color = const Color(0xfffff4dc));
        }
        final name = t.label ?? (gate ? '' : 'Entrance');
        if (name.isNotEmpty) {
          final rect = Rect.fromCenter(
              center: gate ? top.screen : bottom,
              width: w,
              height: math.min(t.d * scale, 12.0));
          canvas.drawRRect(
              RRect.fromRectAndRadius(rect, const Radius.circular(2)),
              Paint()..color = const Color(0xff34251e));
          label(name, rect.center, w * .94, rect.height * .96,
              const Color(0xffffdfa3));
        }
      } else {
        if (linen == null && t.shape != TableShape.circle) {
          // Place settings use the tabletop's local axes, including rotated long tables.
          final a = t.rotation * math.pi / 180;
          final sideways = t.d > t.w;
          final length = math.max(t.w, t.d);
          final breadth = math.min(t.w, t.d);
          final n = (length / 38).round().clamp(2, 16);
          for (int i = 0; i < n; i++) {
            for (final side in [-1, 1]) {
              final u = length * ((i + .5) / n - .5), v = side * breadth * .33;
              final dx = sideways ? v : u, dz = sideways ? u : v;
              final point = cam.project(_Vec3(
                  x + (dx * math.cos(a) - dz * math.sin(a)) / ppm,
                  h + .02,
                  z + (dx * math.sin(a) + dz * math.cos(a)) / ppm));
              if (point == null) continue;
              final r = math.min(breadth * .115, length / n * .3) * scale;
              canvas.drawOval(
                  Rect.fromCenter(
                      center: point.screen, width: 2 * r, height: 1.4 * r),
                  Paint()..color = const Color(0xfffef2db));
            }
          }
        }
        final side = math.min(t.w, t.d) * scale;
        if ((t.label ?? '').isNotEmpty) {
          final badge = Rect.fromCenter(
              center: top.screen, width: side * .83, height: side * .56);
          canvas.drawRRect(
              RRect.fromRectAndRadius(badge, Radius.circular(side * .13)),
              Paint()..color = const Color(0xe5342114));
          label(t.label!, top.screen, side * .74, side * .53,
              const Color(0xffffefce));
        }
      }
    }
  }

  void _paintFloor(Canvas canvas, _OrbitCamera cam) {
    final hw = worldWidth / 2 + 1.2;
    final hd = worldDepth / 2 + 1.2;
    final corners = [
      _Vec3(-hw, 0, -hd),
      _Vec3(hw, 0, -hd),
      _Vec3(hw, 0, hd),
      _Vec3(-hw, 0, hd),
    ];
    final pts = <Offset>[];
    for (final c in corners) {
      final pr = cam.project(c);
      if (pr == null) return;
      pts.add(pr.screen);
    }
    if (map.seatMap3d) {
      final image = room;
      if (image != null) {
        // The photograph contains only the room shell. Seats, access points
        // and the stage all stay in the projected layout coordinate system.
        final bounds = _poly(pts).getBounds();
        final height = bounds.height / .755;
        canvas.drawImageRect(
            image,
            Rect.fromLTWH(
                0, 0, image.width.toDouble(), image.height.toDouble()),
            Rect.fromLTWH(
                bounds.left, bounds.top - height * .232, bounds.width, height),
            Paint()
              ..filterQuality = FilterQuality.medium
              ..colorFilter = switch (map.venueStyle.split('-').first) {
                'NIGHT' => const ColorFilter.matrix([
                    0,
                    0,
                    .7,
                    0,
                    0,
                    0,
                    .73,
                    0,
                    0,
                    0,
                    .86,
                    0,
                    0,
                    0,
                    0,
                    0,
                    0,
                    0,
                    1,
                    0
                  ]),
                'ROSE' => const ColorFilter.matrix([
                    1,
                    0,
                    0,
                    0,
                    0,
                    0,
                    .81,
                    0,
                    0,
                    0,
                    .32,
                    0,
                    .8,
                    0,
                    0,
                    0,
                    0,
                    0,
                    1,
                    0
                  ]),
                _ => null,
              });
      } else {
        _paintRoom(canvas, cam, hw, hd, pts);
      }
      return;
    }
    canvas.drawPath(_poly(pts), Paint()..color = const Color(0xFF20262F));

    // Grid lines every ~2 m.
    final grid = Paint()
      ..color = const Color(0x22FFFFFF)
      ..strokeWidth = 0.6;
    const step = 2.0;
    for (double x = -hw; x <= hw + 0.001; x += step) {
      final a = cam.project(_Vec3(x, 0, -hd));
      final b = cam.project(_Vec3(x, 0, hd));
      if (a != null && b != null) canvas.drawLine(a.screen, b.screen, grid);
    }
    for (double z = -hd; z <= hd + 0.001; z += step) {
      final a = cam.project(_Vec3(-hw, 0, z));
      final b = cam.project(_Vec3(hw, 0, z));
      if (a != null && b != null) canvas.drawLine(a.screen, b.screen, grid);
    }
  }

  void _addPrism(List<_Face> faces, _OrbitCamera cam, List<_Vec3> bottom,
      List<_Vec3> top, Color side, Color topColor,
      {VenueTable? table, bool upholstery = false}) {
    // Top face.
    faces.add(_Face(top, topColor, cam, table: table, upholstery: upholstery));
    // Side faces.
    for (var i = 0; i < bottom.length; i++) {
      final j = (i + 1) % bottom.length;
      faces.add(_Face([bottom[i], bottom[j], top[j], top[i]], side, cam));
    }
  }

  void _addSeat(List<_Face> faces, _OrbitCamera cam, Seat seat) {
    final cx = (seat.x + seat.w / 2) / ppm - worldWidth / 2;
    final cz = (seat.y + seat.h / 2) / ppm - worldDepth / 2;
    final w = seat.w / ppm;
    final d = seat.h / ppm;
    final selected = selectedIds.contains(seat.id);
    final free = SelectionPolicy.seat(seat, map, heldIds);
    final base = selected
        ? const Color(0xffff7700)
        : !free
            ? Colors.grey
            : _colors[seat.sectionId] ?? SeatColors.forType(seat.type);

    const seatTop = 0.44;
    final bottom = _footprint(cx, cz, w, d, seat.rotation, 0.06);
    final top = _footprint(cx, cz, w, d, seat.rotation, seatTop);
    if (chair != null && back != null) {
      faces.add(_Face(top, base, cam, seat: seat));
      return;
    }
    _addPrism(
        faces, cam, bottom, top, Color.lerp(base, Colors.black, .34)!, base,
        upholstery: true);

    // Backrest: a slab standing on the back edge (corners 2->3, local +d side).
    final backLow = [top[2], top[3]];
    final backHigh = [
      _Vec3(top[3].x, 0.82, top[3].z),
      _Vec3(top[2].x, 0.82, top[2].z),
    ];
    faces.add(_Face(
        [backLow[0], backLow[1], backHigh[0], backHigh[1]], base, cam,
        upholstery: true));
  }

  void _addTable(List<_Face> faces, _OrbitCamera cam, VenueTable t) {
    final cx = (t.x + t.w / 2) / ppm - worldWidth / 2;
    final cz = (t.y + t.d / 2) / ppm - worldDepth / 2;
    final w = t.w / ppm;
    final d = t.d / ppm;
    final baseY = t.z / ppm;
    final height = math.max(0.12, t.height / ppm);
    final topThick = math.min(0.24, height * 0.5);
    final legTop = baseY + height - topThick;

    final circle = t.shape == TableShape.circle;
    final n = circle ? 20 : 4;
    List<_Vec3> foot(double scale, double y) => circle
        ? _ellipseFootprint(cx, cz, w * scale, d * scale, t.rotation, y, n)
        : _footprint(cx, cz, w * scale, d * scale, t.rotation, y);

    if (t.isGateMarking) {
      final corners = foot(1, 0.012);
      const color = Color(0xffcccccc);
      void strip(_Vec3 from, _Vec3 to) {
        final length =
            math.sqrt(math.pow(from.x - to.x, 2) + math.pow(from.z - to.z, 2));
        final angle = math.atan2(to.z - from.z, to.x - from.x) * 180 / math.pi;
        faces.add(_Face(
            _footprint((from.x + to.x) / 2, (from.z + to.z) / 2,
                length + 6.4 / ppm, 6.4 / ppm, angle, .012),
            color,
            cam));
      }

      if (t.objectType == 'GATE_RECESS') {
        strip(corners[0], corners[3]);
        strip(corners[3], corners[2]);
        strip(corners[2], corners[1]);
      } else {
        final ends = _footprint(cx, cz, w, 0, t.rotation, 0);
        strip(ends[0], ends[1]);
      }
      return;
    }
    if (t.objectType == 'ENTRANCE') return;
    if (t.isAccess) {
      const marker = Color(0xffdcb47a);
      final a = t.rotation * math.pi / 180;
      final depth = math.min(d, w * .2);
      List<_Vec3> beam(double y) => _footprint(cx, cz, w, depth, t.rotation, y);
      _addPrism(faces, cam, beam(legTop), beam(baseY + height), marker, marker);
      for (final side in [-1, 1]) {
        final dx = side * w * .44;
        List<_Vec3> post(double y) => _footprint(cx + dx * math.cos(a),
            cz + dx * math.sin(a), w * .12, depth, t.rotation, y);
        _addPrism(faces, cam, post(baseY), post(legTop), marker, marker);
      }
      _Vec3 front(double dx, double y) => _Vec3(
          cx + dx * math.cos(a) - depth * .51 * math.sin(a),
          baseY + y * height,
          cz + dx * math.sin(a) + depth * .51 * math.cos(a));
      double arch(double f) => .7 + .19 * (1 - f * f);
      for (int i = 0; i < 10; i++) {
        final left = (i - 5) / 5, right = (i - 4) / 5;
        final x0 = left * w * .38, x1 = right * w * .38;
        faces.add(_Face([
          front(x0, 0),
          front(x1, 0),
          front(x1, arch(right)),
          front(x0, arch(left))
        ], i.isEven ? const Color(0xff351f16) : const Color(0xff6f4932), cam));
        faces.add(_Face([
          front(x0, arch(left)),
          front(x1, arch(right)),
          front(x1, arch(right) + .05),
          front(x0, arch(left) + .05)
        ], marker, cam));
      }
      return;
    }
    // Table top slab.
    _addPrism(faces, cam, foot(1, legTop), foot(1, baseY + height), _tableTop,
        _tableTop,
        table: t);
    // Central pedestal.
    _addPrism(faces, cam, foot(0.42, baseY), foot(0.42, legTop), _tablePedestal,
        _tablePedestal);
  }

  void _addStage(List<_Face> faces, _OrbitCamera cam) {
    if (map.stagePoints.length >= 3) {
      List<_Vec3> ring(double height) => map.stagePoints
          .map((p) => _Vec3(
              p.dx / ppm - worldWidth / 2, height, p.dy / ppm - worldDepth / 2))
          .toList();
      _addPrism(faces, cam, ring(0), ring(0.38), const Color(0xFFA1A1A1),
          const Color(0xFFD9D9D9));
      return;
    }
    final stageW = math.min(map.layoutWidth * 0.6, 520) / ppm;
    final stageDepth = 1.0;
    final cz = 60 / ppm - worldDepth / 2;
    final bottom = _footprint(0, cz, stageW, stageDepth, 0, 0);
    final top = _footprint(0, cz, stageW, stageDepth, 0, 0.4);
    _addPrism(faces, cam, bottom, top, const Color(0xFFA1A1A1),
        const Color(0xFFD9D9D9));
  }

  void _paintStageLabel(Canvas canvas, _OrbitCamera cam) {
    final custom = map.stagePoints.length >= 3;
    final point = custom
        ? polygonLabelPoint(map.stagePoints)
        : Offset(map.layoutWidth / 2, 60);
    final pr = cam.project(_Vec3(point.dx / ppm - worldWidth / 2,
        custom ? 0.4 : 0.42, point.dy / ppm - worldDepth / 2));
    if (pr == null) return;
    final tp = TextPainter(
      text: const TextSpan(
        text: 'Stage',
        style: TextStyle(
          color: Colors.black,
          fontWeight: FontWeight.w800,
          fontSize: 10,
          fontFamily: "Roboto",
          letterSpacing: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, pr.screen - Offset(tp.width / 2, tp.height / 2));
    tp.dispose();
  }

  @override
  bool shouldRepaint(covariant _VenuePainter old) =>
      old.camera != camera ||
      old.room != room ||
      old.linen != linen ||
      old.chair != chair ||
      old.back != back ||
      old.map != map ||
      old.heldIds != heldIds ||
      old.selectedIds != selectedIds ||
      old.selectedSectionId != selectedSectionId;
}
