import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ticketing_mobile/src/api/api_client.dart';
import 'package:ticketing_mobile/src/config.dart';
import 'package:ticketing_mobile/src/models/booking.dart';
import 'package:ticketing_mobile/src/models/event_summary.dart';
import 'package:ticketing_mobile/src/models/seat_map.dart';
import 'package:ticketing_mobile/src/screens/event_detail_screen.dart';
import 'package:ticketing_mobile/src/screens/payment_methods_screen.dart';
import 'package:ticketing_mobile/src/screens/seat_map_screen.dart';
import 'package:ticketing_mobile/src/theme/app_theme.dart';
import 'package:ticketing_mobile/src/widgets/dynamic_venue.dart';
import 'package:ticketing_mobile/src/widgets/ticket_plan.dart';

Map<String, dynamic> table(int id) => {
      'tableId': id,
      'sectionId': 1,
      'sectionName': 'VIP',
      'label': id == 51 ? 'A' : 'B',
      'guestCapacity': id == 51 ? 4 : 2,
      'seatIds': id == 51 ? [] : [11, 12],
      'sellingMode': 'WHOLE_TABLE',
      'ticketMode': id == 51 ? 'PER_TABLE' : 'PER_SEAT',
      'price': id == 51 ? 125 : 70,
      'serviceFee': id == 51 ? 1 : 2,
    };

Map<String, dynamic> hall(
        {bool onlyTables = false, List<int> held = const []}) =>
    {
      'eventId': 1,
      'layoutWidth': 400,
      'layoutHeight': 300,
      'maxTicketsPerBooking': 6,
      'tables': [
        for (final id in [51, if (!onlyTables) 52])
          {
            ...table(id),
            'status': held.contains(id) ? 'RESERVED' : 'AVAILABLE',
          },
      ],
      'layoutObjects': [
        for (final id in [51, if (!onlyTables) 52])
          {
            'id': id,
            'shape': 'RECTANGLE',
            'label': table(id)['label'],
            'layoutX': id == 51 ? 20 : 220,
            'layoutY': 100,
            'layoutWidth': 100,
            'layoutDepth': 50,
          }
      ],
      'sections': [
        {
          'id': 1,
          'name': 'VIP',
          'price': 40,
          'serviceFeePerTicket': 1,
          'capacity': onlyTables ? 0 : 1,
          'available': onlyTables ? 0 : 1
        },
        if (!onlyTables)
          {
            'id': 2,
            'name': 'Floor',
            'price': 20,
            'serviceFeePerTicket': 1,
            'bookingMode': 'GENERAL_ADMISSION',
            'capacity': 12,
            'available': 12
          },
      ],
      'seats': [
        if (!onlyTables)
          for (final id in [9, 11, 12])
            {
              'seatId': id,
              'label': 'S$id',
              'sectionId': 1,
              'layoutX': id == 9
                  ? 40
                  : id == 11
                      ? 220
                      : 285,
              'layoutY': 180,
              'layoutWidth': 30,
              'layoutHeight': 30,
              'price': 40,
              'status': id == 9 ? 'AVAILABLE' : 'RESERVED',
            }
      ],
    };

final event = EventSummary.fromJson(
    {'id': 1, 'name': 'Live', 'hallName': 'Hall', 'status': 'PUBLISHED'});

class Backend {
  Backend({this.onlyTables = false, this.threeD = false});
  final bool onlyTables;
  final bool threeD;
  final writes = <Map<String, dynamic>>[];
  List<int> held = [];
  bool seat = false, admission = false;
  Map<String, dynamic> booking() => {
        'id': 42,
        'eventId': 1,
        'eventName': 'Live',
        'status': 'PENDING_PAYMENT',
        'expiresAt':
            DateTime.now().add(const Duration(minutes: 7)).toIso8601String(),
        'quantity': (seat ? 1 : 0) +
            (admission ? 1 : 0) +
            (held.contains(51) ? 4 : 0) +
            (held.contains(52) ? 2 : 0),
        'totalAmount': (seat ? 41 : 0) +
            (admission ? 21 : 0) +
            (held.contains(51) ? 126 : 0) +
            (held.contains(52) ? 72 : 0),
        'tables': held.map(table).toList(),
        'seats': [
          if (seat)
            {'seatId': 9, 'label': 'S9', 'sectionId': 1, 'sectionName': 'VIP'}
        ],
        'generalAdmission': [
          if (admission) {'sectionId': 2, 'sectionName': 'Floor', 'quantity': 1}
        ],
      };

  late final api = ApiClient(client: MockClient((request) async {
    http.Response ok(Object body) => http.Response(jsonEncode(body), 200);
    final route = '${request.method} ${request.url.path}';
    switch (route) {
      case 'GET /api/events/1':
        return ok({
          'description': 'Music',
          'tables': [table(51)]
        });
      case 'GET /api/events/1/seats':
        return ok({
          ...hall(onlyTables: onlyTables, held: held),
          if (threeD) 'seatMap3d': true,
        });
      case 'GET /api/bookings':
        return ok([if (held.isNotEmpty) booking()]);
      case 'GET /api/bookings/42':
        return ok(booking());
      case 'POST /api/bookings':
      case 'PUT /api/bookings/42/items':
        final data = jsonDecode(request.body) as Map<String, dynamic>;
        writes.add({'route': route, ...data});
        held = List<int>.from(data['tableIds'] as List);
        seat = (data['seatIds'] as List).contains(9) ||
            data.containsKey('seatedSections');
        admission = (data['generalAdmission'] as List).isNotEmpty;
        return ok(booking());
      default:
        throw StateError(route);
    }
  }));
}

Future<void> open(WidgetTester t, Backend backend, {bool map = false}) async {
  t.view.physicalSize = const Size(390, 1100);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(backend.api.close);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: map
        ? SeatMapScreen(
            event: event,
            api: backend.api,
            initialMap: await backend.api.seatMap(1),
            quantities: const {})
        : EventDetailScreen(event: event, api: backend.api),
  ));
  await t.pumpAndSettle();
}

Future<void> press(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> tapPlan(WidgetTester t, double x, double y) async {
  final rect = t.getRect(find.byKey(const ValueKey('hall-plan')));
  await t.tapAt(
      rect.topLeft + Offset(x * rect.width / 400, y * rect.height / 300));
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => Config.init(getToken: () async => 'test'));

  test('live viewer gets connected table geometry and state but no prices', () {
    final map = SeatMap.fromJson(hall(held: [51]));
    final session = VenueSession();
    final payload = jsonDecode(session
        .update(map, {9}, {}, selectedTables: {51, 52}, heldTables: {51}));
    expect(payload['layout']['layoutObjects'][0]['id'], 51);
    expect(payload['layout']['tables'][1]['seatIds'], [11, 12]);
    expect(payload['layout']['tables'][0].containsKey('price'), false);
    expect(payload['availableTableIds'], [51, 52]);
    expect(payload['selectedTableIds'], [51, 52]);
    expect(payload['selected'], [9, 11, 12]);
    expect(session.requestedTable({'type': 'toggleTable', 'tableId': 52}), 52);
    for (final id in [0, 99, '52', 52.1, null]) {
      expect(session.requestedTable({'type': 'toggleTable', 'tableId': id}),
          isNull);
    }
    expect(
        session.requestedTable(
            {'type': 'toggleTable', 'tableId': 52, 'seatId': 11}),
        isNull);
    final update = jsonDecode(session.update(map, {}, {}));
    expect(update['type'], 'state');
    expect(update['availableTableIds'], [52]);
    expect(update['selectedTableIds'], isEmpty);
  });

  test('group pass and seat passes together must admit all six guests', () {
    Booking confirmation(List<Map<String, dynamic>> tickets) =>
        Booking.fromJson({
          'id': 42,
          'status': 'CONFIRMED',
          'quantity': 6,
          'tables': [table(51), table(52)],
          'tickets': tickets,
        });
    final passes = [
      {'ticketNumber': 'a', 'tableId': 51, 'tableLabel': 'A', 'guestCount': 4},
      for (final id in [11, 12])
        {
          'ticketNumber': 'b$id',
          'seatLabel': 'S$id',
          'tableId': 52,
          'tableLabel': 'B',
          'guestCount': 1
        },
    ];
    final completed = confirmation(passes);
    expect(completed.ticketsReady, isTrue);
    expect(completed.tickets.first.tableDescription, 'Table A · 4 guests');
    expect(completed.tickets.last.tableDescription, 'Table B · Seat S12');
    expect(confirmation(passes.sublist(0, 2)).ticketsReady, isFalse);
    expect(
        confirmation([
          {...passes.first, 'guestCount': 1},
          ...passes.skip(1)
        ]).ticketsReady,
        isFalse);
  });

  testWidgets(
      'chairless table alone can be selected on the 2D plan and paid for',
      (t) async {
    final server = Backend(onlyTables: true);
    await open(t, server, map: true);
    expect(find.text('Find a table'), findsOneWidget);
    await tapPlan(t, 70, 125);
    expect(find.text('126 JOD'), findsOneWidget);
    await press(t, find.text('Continue'));
    expect(server.writes.single, {
      'route': 'POST /api/bookings',
      'eventId': 1,
      'tableIds': [51],
      'seatIds': [],
      'generalAdmission': []
    });
    expect(
        t
            .widget<PaymentMethodsScreen>(find.byType(PaymentMethodsScreen))
            .booking
            .quantity,
        4);
  });

  testWidgets(
      'a 3D hall without viewer metadata keeps whole-table selection on the native plan',
      (t) async {
    final server = Backend(threeD: true);
    await open(t, server, map: true);
    expect(find.byType(DynamicVenue), findsNothing);
    expect(find.byType(AndroidView), findsNothing);
    HallPlan plan() => t.widget<HallPlan>(find.byType(HallPlan));
    await tapPlan(t, 235, 195);
    expect(plan().selectedTables, {52});
    expect(plan().selected, isEmpty);
    await tapPlan(t, 270, 125);
    expect(plan().selectedTables, isEmpty);
    await tapPlan(t, 70, 125);
    expect(plan().selectedTables, {51});
    expect(server.writes, isEmpty);
    await press(t, find.text('Continue'));
    expect(server.writes.single['tableIds'], [51]);
    expect(server.writes.single['seatIds'], isEmpty);
    expect(find.byType(PaymentMethodsScreen), findsOneWidget);
  });

  testWidgets(
      'whole table never sends seat IDs and counts every guest against the limit',
      (t) async {
    final server = Backend();
    await open(t, server, map: true);
    await tapPlan(t, 235, 195);
    expect(find.text('72 JOD'), findsOneWidget);
    await tapPlan(t, 70, 125);
    expect(find.text('198 JOD'), findsOneWidget);
    await tapPlan(t, 55, 195);
    expect(find.text('Maximum 6 guests per booking.'), findsOneWidget);
    final plan = t.widget<HallPlan>(find.byType(HallPlan));
    expect(plan.selectedTables, {52, 51});
    expect(plan.selected, isEmpty);
    await press(t, find.text('Continue'));
    expect(server.writes.single['tableIds'], [52, 51]);
    expect(server.writes.single['seatIds'], isEmpty);
  });

  testWidgets('pricing removes a table taken elsewhere before submit',
      (t) async {
    final server = Backend(onlyTables: true);
    await open(t, server);
    expect(find.byTooltip('Add VIP'), findsNothing);
    final choice = find.byKey(const ValueKey('table-51'));
    await press(t, choice);
    expect(find.text('Continue'), findsOneWidget);
    server.held = [51];
    await t.pump(const Duration(seconds: 12));
    await t.pumpAndSettle();
    expect(t.widget<FilterChip>(choice).onSelected, isNull);
    expect(find.text('Continue'), findsNothing);
    expect(server.writes, isEmpty);
  });

  testWidgets(
      'pricing mixes one table, an auto seat and GA, then keeps the unchanged hold',
      (t) async {
    final server = Backend();
    await open(t, server);
    await press(t, find.byKey(const ValueKey('table-51')));
    await press(t, find.byTooltip('Add VIP'));
    await press(t, find.byTooltip('Add Floor'));
    expect(
        t.widget<FilterChip>(find.byKey(const ValueKey('table-52'))).onSelected,
        isNull);
    expect(t.widget<TicketTotal>(find.byType(TicketTotal)).total, 188);
    await press(t, find.text('Continue'));
    expect(server.writes.single, {
      'route': 'POST /api/bookings',
      'eventId': 1,
      'tableIds': [51],
      'seatIds': [],
      'seatedSections': [
        {'sectionId': 1, 'quantity': 1}
      ],
      'generalAdmission': [
        {'sectionId': 2, 'quantity': 1}
      ]
    });
    await t.pump(const Duration(seconds: 8));
    await t.pumpAndSettle();
    final plan = t.widget<HallPlan>(find.byType(HallPlan));
    expect(plan.selectedTables, {51});
    expect(plan.selected, {9});
    expect(plan.gaQuantities, {2: 1});
    await press(t, find.text('Continue'));
    expect(server.writes, hasLength(1));
    expect(find.byType(PaymentMethodsScreen), findsOneWidget);
  });

  testWidgets(
      'member seat toggles the whole held table and PUT explicitly clears it',
      (t) async {
    final server = Backend()..held = [52];
    await open(t, server);
    await press(t, find.textContaining('Resume booking'));
    expect(t.widget<HallPlan>(find.byType(HallPlan)).heldTables, {52});
    await tapPlan(t, 235, 195);
    expect(t.widget<HallPlan>(find.byType(HallPlan)).selectedTables, isEmpty);
    await tapPlan(t, 55, 195);
    await press(t, find.text('Continue'));
    expect(server.writes.single, {
      'route': 'PUT /api/bookings/42/items',
      'tableIds': [],
      'seatIds': [9],
      'generalAdmission': []
    });
    expect(find.byType(PaymentMethodsScreen), findsOneWidget);
  });
}
