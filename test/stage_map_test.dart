import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketing_mobile/src/models/seat_map.dart';
import 'package:ticketing_mobile/src/widgets/polygon_label.dart';
import 'package:ticketing_mobile/src/widgets/section_map_view.dart';
import 'package:ticketing_mobile/src/widgets/venue_3d_view.dart';
import 'package:ticketing_mobile/src/widgets/seat_map_view.dart';

const outline = [
  Offset(100, 40),
  Offset(700, 40),
  Offset(700, 140),
  Offset(450, 140),
  Offset(450, 440),
  Offset(350, 440),
  Offset(350, 140),
  Offset(100, 140),
];

SeatMap readMap(Object? stage) => SeatMap.fromJson({
      'eventId': 12,
      'layoutWidth': 800,
      'layoutHeight': 600,
      'stagePoints': stage,
      'sections': [
        {
          'id': 1,
          'points': [
            {'x': 10, 'y': 500},
            {'x': 200, 'y': 500},
            {'x': 200, 'y': 590},
            {'x': 10, 'y': 590},
          ],
        },
      ],
    });

void main() {
  testWidgets('gate lines and recesses paint independently without seats',
      (tester) async {
    final map = SeatMap.fromJson({
      'eventId': 8,
      'layoutObjects': [
        for (final kind in ['GATE_RECESS', 'GATE_LINE'])
          {
            'objectType': kind,
            'layoutWidth': 110,
            'layoutDepth': 60,
            'rotationDegrees': 90
          }
      ]
    });
    expect(map.tables.every((item) => item.isGateMarking), isTrue);
    expect(map.seats, isEmpty);
    await tester.pumpWidget(
        CustomPaint(painter: VenueFurniturePainter(map: map, scale: 1)));
    expect(
        find.byType(CustomPaint),
        paints
          ..path(color: const Color(0xffcccccc))
          ..path(color: const Color(0xffcccccc)));
  });
  testWidgets('access markers retain labels and rotation without adding seats',
      (tester) async {
    final map = SeatMap.fromJson({
      'eventId': 7,
      'layoutObjects': [
        for (final type in ['ENTRANCE', 'GATE'])
          {
            'objectType': type,
            'shape': 'RECTANGLE',
            'layoutWidth': 160,
            'layoutDepth': 60,
            'label': 'VIP',
            'rotationDegrees': 90
          },
        {'shape': 'CIRCLE'}
      ]
    });
    expect(map.seats, isEmpty);
    expect(map.tables.map((t) => t.objectType), ['ENTRANCE', 'GATE', 'TABLE']);
    expect(map.tables.where((t) => t.isAccess).length, 2);
    expect(map.tables.first.rotation, 90);
    expect(map.tables.first.label, 'VIP');
    await tester.pumpWidget(
        CustomPaint(painter: VenueFurniturePainter(map: map, scale: 1)));
    expect(
        find.byType(CustomPaint), paints..path(color: const Color(0xffcbd5e1)));
  });
  final data = outline.map((p) => {'x': p.dx.toInt(), 'y': p.dy}).toList();

  test('preserves the API outline and keeps the label on the stage', () {
    final map = readMap(data);
    expect(map.stagePoints, outline);
    expect(sectionContains(outline, polygonLabelPoint(outline)), isTrue);
    expect(map.sections, hasLength(1));
    expect(map.seats, isEmpty);
  });

  test('missing, reset and incomplete outlines fall back safely', () {
    expect(SeatMap.fromJson({'eventId': 12}).stagePoints, isEmpty);
    for (final raw in [
      null,
      [],
      data.take(2).toList(),
      [...data, null]
    ]) {
      expect(readMap(raw).stagePoints, isEmpty);
    }
  });

  testWidgets('draws a scaled T, keeps taps separate and restores default',
      (tester) async {
    var taps = 0;
    Widget view(Object? points) => Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 400,
              height: 300,
              child: SectionMapView(
                  map: readMap(points), onSectionTap: (_) => taps++),
            ),
          ),
        );
    await tester.pumpWidget(view(data));
    final paint = find.byType(CustomPaint);
    expect(
        paint,
        paints
          ..path(style: PaintingStyle.fill)
          ..path(style: PaintingStyle.stroke)
          ..path(
            color: const Color(0xFFD9D9D9),
            includes: const [Offset(60, 30), Offset(200, 180)],
            excludes: const [Offset(60, 180), Offset(320, 180)],
          ));
    final origin = tester.getTopLeft(paint);
    await tester.tapAt(origin + const Offset(200, 180));
    expect(taps, 0);
    await tester.tapAt(origin + const Offset(50, 270));
    expect(taps, 1);
    await tester.pumpWidget(view(null));
    expect(paint, paints..rrect(color: const Color(0xFFD9D9D9)));
  });

  testWidgets('seat picker paints the stage and rotated table behind seats',
      (tester) async {
    final map = readMap(data);
    map.tables.add(VenueTable.fromJson({
      'shape': 'RECTANGLE',
      'label': '15',
      'layoutX': 30,
      'layoutY': 520,
      'layoutWidth': 80,
      'layoutDepth': 25,
      'rotationDegrees': 16,
    }));
    map.seats.add(Seat.fromJson({
      'seatId': 10,
      'label': 'P15-1',
      'sectionId': 1,
      'layoutX': 130,
      'layoutY': 510,
      'status': 'AVAILABLE',
    }));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SeatMapView(
      map: map,
      section: map.sections.first,
      seats: map.seats,
      selectedIds: const {},
      onToggle: (_) {},
    ))));
    final furniture = find.byKey(const ValueKey('seat-map-furniture'));
    expect(
        furniture,
        paints
          ..path(color: const Color(0xFFD9D9D9))
          ..rrect(color: const Color(0xFFE5E7EB)));
    await tester.tap(find.byTooltip('Zoom to section / show hall'));
    await tester.pump();
    final viewer =
        tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
    expect(viewer.transformationController!.value.getMaxScaleOnAxis(),
        greaterThan(1));
  });

  testWidgets('3D renders both custom and legacy stages', (tester) async {
    for (final stage in [data, null]) {
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Venue3DView(
            map: readMap(stage), selectedIds: const {}, onToggle: (_) {}),
      ));
      expect(tester.takeException(), isNull);
    }
  });
}
