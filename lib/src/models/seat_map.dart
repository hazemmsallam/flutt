import 'dart:ui' show Offset;

import 'section_labels.dart';
import 'table_offer.dart';

/// Live seat map for an event — the payload from GET /api/events/{id}/seats.
///
/// Coordinates are in the same logical-pixel space the admin editor uses: a
/// [layoutWidth] x [layoutHeight] canvas, each seat placed by its top-left
/// ([Seat.x], [Seat.y]), sized [Seat.w] x [Seat.h], rotated [Seat.rotation]
/// degrees about its own centre. Sections carry a boundary polygon in the same
/// space. The client only scales and replays these.
class SeatMap {
  SeatMap({
    this.complete = true,
    required this.eventId,
    required this.hallName,
    required this.layoutWidth,
    required this.layoutHeight,
    this.maxTicketsPerBooking,
    this.seatMap3d = false,
    this.viewerUrl,
    this.viewerBundle,
    this.viewerVersion,
    this.viewerConfig,
    this.isStadium = false,
    this.venueStyle = 'GOLD-GOLD',
    required this.totalSeats,
    required this.availableCount,
    required this.reservedCount,
    required this.bookedCount,
    required this.seats,
    required this.tables,
    this.offers = const [],
    required this.sections,
    this.stagePoints = const [],
  });

  /// False when the server left the chairs and drawn shapes out: prices and
  /// availability only. See ApiClient.seatMap.
  final bool complete;
  final int eventId;
  final String hallName;
  final double layoutWidth;
  final double layoutHeight;
  final int? maxTicketsPerBooking;
  final bool seatMap3d;
  final bool isStadium;
  final String? viewerUrl;
  final String? viewerBundle;
  final int? viewerVersion;
  final Map<String, dynamic>? viewerConfig;

  // Only forward known modes. Old servers omit this and keep the legacy path.
  static Map<String, dynamic>? _viewerConfig(Map<String, dynamic> json) {
    final raw = json['viewerConfig'];
    if (raw is! Map) return null;
    final modes = raw['modes'];
    final initial = json['seatMap3d'] == true ? '3D' : '2D';
    if (raw['defaultMode'] != initial ||
        modes is! List ||
        !modes.contains(initial) ||
        modes.length > 2 ||
        modes.any((mode) => mode != '2D' && mode != '3D')) {
      return null;
    }
    return {'defaultMode': initial, 'modes': modes.toSet().toList()};
  }

  final String venueStyle;
  final int totalSeats;
  final int availableCount;
  final int reservedCount;
  final int bookedCount;
  final List<Seat> seats;

  /// Shapes and saleable units have independent lifecycles.
  final List<VenueTable> tables;
  final List<TableOffer> offers;
  late final offersById = {for (final t in offers) t.id: t};
  late final tableBySeat = {
    for (final t in offers)
      for (final id in t.seatIds) id: t,
  };
  bool get hasIndividualSeats => complete
      ? seats.any((s) => !tableBySeat.containsKey(s.id))
      // A section's capacity never counts chairs that are sold with their table.
      : sections.any((s) => !s.isGeneralAdmission && s.capacity > 0);

  /// First-class sections with dynamic name/price/mode/geometry and live availability.
  final List<VenueSection> sections;
  late final labels = SectionLabels({for (final s in sections) s.id: s.name});

  /// Group only for display. Selection and pricing still use each section ID.
  late final sectionsByName = _groupSections();

  List<List<VenueSection>> _groupSections() {
    final groups = <Object, List<VenueSection>>{};
    final tableSections = offers.map((t) => t.sectionId).toSet();
    for (final section in sections) {
      if (!section.isGeneralAdmission &&
          section.capacity == 0 &&
          tableSections.contains(section.id)) {
        continue;
      }
      final name = SectionLabels.key(section.name);
      groups
          .putIfAbsent(name.isEmpty ? section.id : name, () => [])
          .add(section);
    }
    return groups.values.toList(growable: false);
  }

  // Only show a side for two horizontally separate areas. Section IDs and
  // the order of the server response say nothing about the layout.
  late final _horizontalBounds = _sectionBounds();

  Map<int, (double, double)> _sectionBounds() {
    final bounds = <int, (double, double)>{};
    void include(int id, double left, double right) {
      final current = bounds[id];
      bounds[id] = (
        current == null || left < current.$1 ? left : current.$1,
        current == null || right > current.$2 ? right : current.$2,
      );
    }

    for (final seat in seats) {
      final id = seat.sectionId;
      if (id != null) include(id, seat.x, seat.x + seat.w);
    }
    for (final section in sections.where((s) => s.hasBoundary)) {
      for (final point in section.points) {
        include(section.id, point.dx, point.dx);
      }
    }
    return bounds;
  }

  String? sectionSide(VenueSection section, List<VenueSection> group) {
    if (group.length != 2) return null;
    final other = group.first.id == section.id ? group.last : group.first;
    final a = _horizontalBounds[section.id];
    final b = _horizontalBounds[other.id];
    if (a == null || b == null) return null;
    if (a.$2 <= b.$1) return 'Left';
    if (b.$2 <= a.$1) return 'Right';
    return null;
  }

  String sectionLabel(VenueSection s) => labels(s.id, s.name);
  String seatSectionLabel(Seat seat) => labels(seat.sectionId,
      sectionById(seat.sectionId)?.name ?? seat.sectionName ?? '');

  /// Non-bookable outline in hall pixels. Empty uses the legacy stage.
  final List<Offset> stagePoints;

  static List<Offset> _stagePoints(Object? raw) {
    if (raw is! List || raw.length < 3 || raw.length > 512) return const [];
    final points = <Offset>[];
    for (final item in raw) {
      if (item is! Map) return const [];
      final x = item['x'], y = item['y'];
      if (x is! num || y is! num || !x.isFinite || !y.isFinite) return const [];
      points.add(Offset(x.toDouble(), y.toDouble()));
    }
    return List.unmodifiable(points);
  }

  factory SeatMap.fromJson(Map<String, dynamic> j) => SeatMap(
        // A hall without chairs sends an empty list, never null.
        complete: j['seats'] != null || !j.containsKey('seats'),
        eventId: j['eventId'] as int,
        seatMap3d: j['seatMap3d'] == true,
        viewerUrl: j['viewerUrl'] is String ? j['viewerUrl'] as String : null,
        viewerConfig: _viewerConfig(j),
        viewerBundle: j['viewerBundle'] as String?,
        isStadium: j['hallType'] == 'STADIUM',
        viewerVersion:
            j['viewerVersion'] is int ? j['viewerVersion'] as int : null,
        venueStyle: j['venueStyle'] as String? ?? 'GOLD-GOLD',
        hallName: (j['hallName'] ?? '') as String,
        layoutWidth: _d(j['layoutWidth'], 900),
        layoutHeight: _d(j['layoutHeight'], 600),
        maxTicketsPerBooking: j['maxTicketsPerBooking'] as int?,
        totalSeats: (j['totalSeats'] ?? 0) as int,
        availableCount: (j['availableCount'] ?? 0) as int,
        reservedCount: (j['reservedCount'] ?? 0) as int,
        bookedCount: (j['bookedCount'] ?? 0) as int,
        seats: ((j['seats'] as List?) ?? const [])
            .map((e) => Seat.fromJson(e as Map<String, dynamic>))
            .toList(),
        offers: TableOffer.read(j),
        tables: ((j['layoutObjects'] as List?) ?? const [])
            .map((e) => VenueTable.fromJson(e as Map<String, dynamic>))
            .toList(),
        stagePoints: _stagePoints(j['stagePoints']),
        sections: ((j['sections'] as List?) ?? const [])
            .map((e) => VenueSection.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  // All painters perform a lookup per chair. Index once per server snapshot.
  late final _sectionsById = {
    for (final section in sections) section.id: section
  };
  VenueSection? sectionById(int? id) => _sectionsById[id];
}

/// A section's booking behaviour — configuration-driven, never inferred from the name.
enum SectionMode { seated, generalAdmission }

SectionMode sectionModeOf(String? s) => s == 'GENERAL_ADMISSION'
    ? SectionMode.generalAdmission
    : SectionMode.seated;

/// A first-class section: dynamic name/price/currency, booking mode, boundary polygon
/// (layout-pixel points) and live availability. The app renders whatever it receives and
/// never hardcodes names or prices.
class VenueSection {
  VenueSection({
    required this.id,
    required this.name,
    required this.mode,
    required this.price,
    required this.currency,
    this.serviceFeePerTicket = 1,
    required this.capacity,
    required this.available,
    required this.reserved,
    required this.sold,
    required this.points,
    required this.color,
  });

  final int id;
  final String name;
  final SectionMode mode;
  final double? price;
  final String? currency;
  final double serviceFeePerTicket;
  final int capacity;
  final int available;
  final int reserved;
  final int sold;

  /// Boundary polygon in layout-pixel space (may be empty if the admin drew no boundary).
  final List<Offset> points;
  final String? color;

  bool get isGeneralAdmission => mode == SectionMode.generalAdmission;
  bool get hasBoundary => points.length >= 3;

  /// A GA section the customer can buy into right now.
  bool get gaSelectable => isGeneralAdmission && available > 0;

  factory VenueSection.fromJson(Map<String, dynamic> j) => VenueSection(
        id: j['id'] as int,
        name: (j['name'] ?? '') as String,
        serviceFeePerTicket: _d(j['serviceFeePerTicket'], 1),
        mode: sectionModeOf(j['bookingMode'] as String?),
        price: j['price'] == null ? null : _d(j['price'], 0),
        currency: j['currency'] as String?,
        capacity: (j['capacity'] ?? 0) as int,
        available: (j['available'] ?? 0) as int,
        reserved: (j['reserved'] ?? 0) as int,
        sold: (j['sold'] ?? 0) as int,
        points: ((j['points'] as List?) ?? const [])
            .map((e) => Offset(
                  _d((e as Map<String, dynamic>)['x'], 0),
                  _d(e['y'], 0),
                ))
            .toList(),
        color: j['color'] as String?,
      );
}

enum TableShape { square, rectangle, circle }

TableShape tableShapeOf(String? s) {
  switch (s) {
    case 'RECTANGLE':
      return TableShape.rectangle;
    case 'CIRCLE':
      return TableShape.circle;
    default:
      return TableShape.square;
  }
}

/// A layout object in the venue. Shares the seat coordinate space
/// (top-left [x],[y] with footprint [w] x [d]) and adds the extra 3D dimensions
/// the admin editor stores: [z] elevation off the floor and physical [height].
class VenueTable {
  VenueTable({
    this.objectType = "TABLE",
    this.viewerShape,
    this.viewerData,
    required this.id,
    required this.shape,
    required this.label,
    required this.x,
    required this.y,
    required this.z,
    required this.w,
    required this.d,
    required this.height,
    required this.rotation,
  });

  final int? id;
  final String objectType;
  // Preserve future visual variants without changing the bundled fallback enum.
  final String? viewerShape;
  final Map<String, dynamic>? viewerData;
  bool get isGateMarking =>
      objectType == 'GATE_LINE' || objectType == 'GATE_RECESS';
  bool get isAccess =>
      isGateMarking || objectType == 'GATE' || objectType == 'ENTRANCE';
  final TableShape shape;
  final String? label;
  final double x;
  final double y;
  final double z;
  final double w;
  final double d;
  final double height;
  final double rotation; // degrees

  factory VenueTable.fromJson(Map<String, dynamic> j) => VenueTable(
        id: j['id'] as int?,
        objectType: j['objectType'] as String? ?? 'TABLE',
        shape: tableShapeOf(j['shape'] as String?),
        viewerShape: j['shape'] as String?,
        viewerData: j['viewerData'] is Map<String, dynamic>
            ? j['viewerData'] as Map<String, dynamic>
            : null,
        label: j['label'] as String?,
        x: _d(j['layoutX'], 0),
        y: _d(j['layoutY'], 0),
        z: _d(j['layoutZ'], 0),
        w: _d(j['layoutWidth'], 90),
        d: _d(j['layoutDepth'], 90),
        height: _d(j['objectHeight'], 40),
        rotation: _d(j['rotationDegrees'], 0),
      );
}

enum SeatStatus { available, reserved, booked }

enum SeatType { vip, premium, regular }

SeatStatus _status(String? s) {
  switch (s) {
    case 'RESERVED':
      return SeatStatus.reserved;
    case 'BOOKED':
      return SeatStatus.booked;
    default:
      return SeatStatus.available;
  }
}

SeatType seatTypeOf(String? s) {
  switch (s) {
    case 'VIP':
      return SeatType.vip;
    case 'PREMIUM':
      return SeatType.premium;
    default:
      return SeatType.regular;
  }
}

class Seat {
  Seat({
    this.seatNumber,
    required this.id,
    required this.label,
    required this.type,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    required this.rotation,
    required this.sectionName,
    this.rowLabel,
    required this.sectionId,
    required this.price,
    required this.status,
  });

  final int id;
  final String label;
  final SeatType type;
  final int? seatNumber;
  final double x;
  final double y;
  final double w;
  final double h;
  final double rotation; // degrees
  final String? sectionName;
  final String? rowLabel;
  final int? sectionId;
  final double price;
  final SeatStatus status;

  bool get selectable => status == SeatStatus.available;

  factory Seat.fromJson(Map<String, dynamic> j) => Seat(
        id: j['seatId'] as int,
        seatNumber: j['seatNumber'] as int?,
        label: (j['label'] ?? '') as String,
        type: seatTypeOf(j['seatType'] as String?),
        x: _d(j['layoutX'], 0),
        y: _d(j['layoutY'], 0),
        w: _d(j['layoutWidth'], 42),
        h: _d(j['layoutHeight'], 38),
        rotation: _d(j['rotationDegrees'], 0),
        sectionName: j['sectionName'] as String?,
        rowLabel: j['rowLabel']?.toString(),
        sectionId: j['sectionId'] as int?,
        price: _d(j['price'], 0),
        status: _status(j['status'] as String?),
      );
}

double _d(dynamic v, double fallback) {
  if (v == null) return fallback;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString()) ?? fallback;
}
