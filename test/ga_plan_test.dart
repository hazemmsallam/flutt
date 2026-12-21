import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketing_mobile/src/models/seat_map.dart';
import 'package:ticketing_mobile/src/theme/app_theme.dart';
import 'package:ticketing_mobile/src/widgets/section_map_view.dart';
import 'package:ticketing_mobile/src/widgets/ticket_plan.dart';

SeatMap _map({bool mixed = false}) => SeatMap.fromJson({
      'eventId': 1,
      'layoutWidth': 800,
      'layoutHeight': 600,
      'sections': [
        for (final id in [1, 2])
          {
            'id': id,
            'name': 'Terrace',
            'bookingMode': 'GENERAL_ADMISSION',
            'available': id == 1 ? 5 : 0,
            'points': [
              {'x': id == 1 ? 20 : 420, 'y': 160},
              {'x': id == 1 ? 380 : 780, 'y': 160},
              {'x': id == 1 ? 380 : 780, 'y': 500},
              {'x': id == 1 ? 20 : 420, 'y': 500},
            ],
          },
        if (mixed) {'id': 3, 'name': 'Seats'},
      ],
      if (mixed)
        'seats': [
          {
            'seatId': 42,
            'sectionId': 3,
            'layoutX': 100,
            'layoutY': 220,
            'layoutWidth': 60,
            'layoutHeight': 40,
            'rotationDegrees': 30,
          }
        ],
    });

Widget _frame(Widget child) => Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: SizedBox(width: 400, height: 300, child: child)));

void main() {
  for (final mixed in [false, true]) {
    testWidgets(
        '${mixed ? "HallPlan" : "SectionMapView"} selects GA by ID and allows editing the last held tickets',
        (t) async {
      final map = _map(mixed: mixed);
      final tapped = <int>[];
      void onTap(VenueSection s) => tapped.add(s.id);
      final quantities = <int, int>{};
      Widget plan() => _frame(mixed
          ? HallPlan(
              map: map,
              selected: const {},
              onSeat: null,
              onSectionTap: onTap,
              gaQuantities: quantities)
          : SectionMapView(
              map: map, onSectionTap: onTap, gaQuantities: quantities));
      await t.pumpWidget(plan());
      final paint = find.descendant(
          of: find.byType(mixed ? HallPlan : SectionMapView),
          matching: find
              .byWidgetPredicate((w) => w is CustomPaint && w.painter != null));
      final origin = t.getTopLeft(paint);
      final full = origin + const Offset(300, 160);
      await t.tapAt(origin + const Offset(100, 160));
      await t.tapAt(origin + const Offset(200, 160)); // Aisle.
      await t.tapAt(full);
      expect(tapped, [1]);

      quantities[2] = 3;
      await t.pumpWidget(plan());
      expect(
          paint,
          paints
            ..something((method, args) =>
                method == #drawPath &&
                (args[1] as Paint).style == PaintingStyle.stroke &&
                (args[1] as Paint).color.toARGB32() ==
                    AppColors.orange.toARGB32() &&
                (args[0] as Path).contains(const Offset(300, 160))));
      await t.tapAt(full);
      expect(tapped, [1, 2]);

      quantities.clear();
      await t.pumpWidget(plan());
      await t.tapAt(full);
      expect(tapped, [1, 2]);
    });
  }

  testWidgets('an overlapping seat takes priority over the GA area', (t) async {
    final taps = <int>[];
    await t.pumpWidget(_frame(HallPlan(
        map: _map(mixed: true),
        selected: const {},
        onSeat: (s) => taps.add(s.id),
        onSectionTap: (s) => taps.add(s.id))));
    final origin = t.getTopLeft(find.byKey(const ValueKey('hall-plan')));
    await t.tapAt(origin + const Offset(65, 120));
    await t.tapAt(origin + const Offset(100, 160));
    expect(taps, [42, 1]);
  });
}
