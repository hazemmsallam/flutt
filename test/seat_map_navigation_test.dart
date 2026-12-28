import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketing_mobile/src/api/api_client.dart';
import 'package:ticketing_mobile/src/models/event_summary.dart';
import 'package:ticketing_mobile/src/models/seat_map.dart';
import 'package:ticketing_mobile/src/screens/seat_map_screen.dart';
import 'package:ticketing_mobile/src/widgets/ticket_plan.dart';

class _DenseHallApi extends ApiClient {
  final map = SeatMap.fromJson({
    'eventId': 1,
    'layoutWidth': 640,
    'layoutHeight': 560,
    'maxTicketsPerBooking': 4,
    'sections': [
      {'id': 1, 'name': 'Class A', 'price': 20, 'available': 768},
    ],
    'seats': [
      for (var row = 0; row < 24; row++)
        for (var column = 0; column < 32; column++)
          {
            'seatId': row * 32 + column + 1,
            'sectionId': 1,
            'label': '$row-$column',
            'layoutX': column * 20,
            'layoutY': 80 + row * 20,
            'layoutWidth': 18,
            'layoutHeight': 18,
            'status': 'AVAILABLE',
          },
    ],
  });

  @override
  Future<SeatMap> seatMap(int id, {bool seats = true}) async => map;
}

void main() {
  testWidgets('dense hall keeps the panned viewport when a seat is selected',
      (tester) async {
    tester.view.physicalSize = const Size(360, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = _DenseHallApi();
    addTearDown(api.close);
    await tester.pumpWidget(MaterialApp(
      home: SeatMapScreen(
        event: EventSummary.fromJson({'id': 1, 'name': 'Concert'}),
        api: api,
        initialMap: api.map,
        quantities: const {},
      ),
    ));
    await tester.pumpAndSettle();

    Future<void> press(String tooltip) async {
      await tester.tap(find.byTooltip(tooltip));
      await tester.pumpAndSettle();
    }

    final viewer = find.byType(InteractiveViewer);
    final transform =
        tester.widget<InteractiveViewer>(viewer).transformationController!;
    expect(transform.value, Matrix4.identity());
    await press('Zoom in');
    await press('Zoom in');
    expect(transform.value.getMaxScaleOnAxis(), 4);
    final initial = transform.value.getTranslation();
    await tester.drag(viewer, const Offset(-60, -80));
    await tester.pumpAndSettle();
    final panned = transform.value.clone();
    expect(panned.getTranslation().x, lessThan(initial.x));
    expect(panned.getTranslation().y, lessThan(initial.y));
    HallPlan plan() => tester.widget<HallPlan>(find.byType(HallPlan));
    expect(plan().selected, isEmpty);

    final hall =
        tester.renderObject<RenderBox>(find.byKey(const ValueKey('hall-plan')));
    final seat = api.map.seats.singleWhere((s) => s.label == '12-17');
    final center = Offset(seat.x + seat.w / 2, seat.y + seat.h / 2);
    await tester.tapAt(
        hall.localToGlobal(center * (hall.size.width / api.map.layoutWidth)));
    await tester.pumpAndSettle();
    expect(plan().selected, {seat.id});
    expect(transform.value, panned);

    await press('Zoom out');
    expect(transform.value.getMaxScaleOnAxis(), 2);
    await press('Fit hall');
    expect(transform.value, Matrix4.identity());
    expect(plan().selected, {seat.id});
  });
}
