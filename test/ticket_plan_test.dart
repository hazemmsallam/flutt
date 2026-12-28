import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ticketing_mobile/src/screens/seat_map_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketing_mobile/src/api/api_client.dart';
import 'package:ticketing_mobile/src/models/event_summary.dart';
import 'package:ticketing_mobile/src/models/event_detail.dart';
import 'package:ticketing_mobile/src/models/seat_map.dart';
import 'package:ticketing_mobile/src/screens/booking_screen.dart';
import 'package:ticketing_mobile/src/screens/event_detail_screen.dart';
import 'package:ticketing_mobile/src/screens/events_screen.dart';
import 'package:ticketing_mobile/src/screens/payment_methods_screen.dart';
import 'package:ticketing_mobile/src/models/booking.dart';
import 'package:ticketing_mobile/src/theme/app_theme.dart';
import 'package:ticketing_mobile/src/widgets/dynamic_venue.dart';
import 'package:ticketing_mobile/src/widgets/section_map_view.dart';
import 'package:ticketing_mobile/src/widgets/ticket_plan.dart';

class FakeApi extends ApiClient {
  bool taken = false;
  bool threeD = false;
  int? viewerVersion;
  Map<String, dynamic>? viewerConfig;
  bool sameNames = false;
  String? vipMode = 'SEATED';
  int? vipPrice = 120;
  int limit = 12;
  int gaStock = 20;
  int get gaUnitTotal => 100;
  int creates = 0, updates = 0, releases = 0;
  Map<int, int> seated = {}, ga = {};
  List<int> ids = [];
  int activeEventId = 1;
  DateTime? listedEndAt, detailEndAt;
  String status = 'PENDING_PAYMENT';
  DateTime deadline = DateTime.now().add(const Duration(minutes: 7));

  @override
  Future<List<EventSummary>> availableEvents() async => [
        EventSummary.fromJson({
          'id': 1,
          'name': 'Live',
          'hallName': 'Hall',
          'endAt': listedEndAt?.toIso8601String(),
          'status': 'PUBLISHED'
        }),
      ];

  @override
  Future<List<Booking>> myBookings() async => [
        if (ids.isNotEmpty || ga.isNotEmpty) result(),
      ];

  @override
  Future<Booking> getBooking(int id) async {
    expect(id, 42);
    return result();
  }

  Booking result() => Booking.fromJson({
        'id': 42,
        'eventId': activeEventId,
        'eventName': 'Live',
        'status': status,
        'quantity': ids.length + ga.values.fold<int>(0, (sum, n) => sum + n),
        'totalAmount':
            ids.fold<int>(0, (sum, id) => sum + (id <= 2 ? 120 : 100)) +
                ga.values.fold<int>(0, (sum, n) => sum + n * gaUnitTotal),
        'expiresAt': deadline.toIso8601String(),
        'seats': [
          for (final id in ids) {'seatId': id, 'label': 'S${id - 1}'}
        ],
        'generalAdmission': [
          for (final line in ga.entries)
            {
              'sectionId': line.key,
              'sectionName': line.key == 4 ? 'GA1' : 'GA2',
              'quantity': line.value,
              'totalAmount': line.value * gaUnitTotal,
            }
        ]
      });
  @override
  Future<Booking> createBooking(int eventId, List<int> seatIds,
      {Map<int, int> seatedSections = const {},
      List<int> tableIds = const [],
      Map<int, int> generalAdmission = const {}}) async {
    creates++;
    seated = Map.of(seatedSections);
    ga = Map.of(generalAdmission);
    ids = [
      ...seatIds,
      if (seated.containsKey(1)) 1,
      if (seated.containsKey(2)) ...[3, 4]
    ];
    return result();
  }

  @override
  Future<Booking> changeItems(
      int id, List<int> seatIds, Map<int, int> generalAdmission,
      {List<int>? tableIds}) async {
    expect(id, 42);
    updates++;
    ids = List.of(seatIds);
    ga = Map.of(generalAdmission);
    return result();
  }

  @override
  Future<Booking> cancel(int id) async {
    releases++;
    ids = [];
    ga = {};
    return result();
  }

  @override
  Future<EventDetail> eventDetail(int id) async => EventDetail.fromJson(
      {'description': 'Live music', 'endAt': detailEndAt?.toIso8601String()});
  @override
  Future<SeatMap> seatMap(int id, {bool seats = true}) async =>
      SeatMap.fromJson({
        'maxTicketsPerBooking': limit,
        'seatMap3d': threeD,
        if (viewerVersion != null) ...{
          'viewerVersion': viewerVersion,
          if (viewerConfig != null) 'viewerConfig': viewerConfig,
          'viewerUrl': '/viewer/v1/index.html'
        },
        if (threeD)
          'layoutObjects': [
            for (final shape in ['SQUARE', 'RECTANGLE'])
              {
                'shape': shape,
                'layoutWidth': shape == 'SQUARE' ? 60 : 120,
                'layoutDepth': 60,
                'layoutX': 10,
                'layoutY': shape == 'SQUARE' ? 10 : 215,
                'rotationDegrees': 20
              }
          ],
        'eventId': id,
        'layoutWidth': 400,
        'layoutHeight': 300,
        'sections': [
          for (var i = vipMode == null ? 2 : 1; i <= 5; i++)
            {
              'id': i,
              'name': sameNames && i < 3
                  ? 'VIP'
                  : ['VIP', 'Class A', 'Class B', 'GA1', 'GA2'][i - 1],
              'price': i == 1 ? vipPrice : 100,
              'available': i == 3 || i == 1 && taken
                  ? 0
                  : i > 3
                      ? gaStock - (ga[i] ?? 0)
                      : 2,
              'bookingMode': i == 1
                  ? vipMode
                  : i > 3
                      ? 'GENERAL_ADMISSION'
                      : 'SEATED',
              'serviceFeePerTicket': 0,
            }
        ],
        'seats': [
          for (int i = 0; i < 4; i++)
            {
              'seatId': i + 1,
              'sectionId': i < 2 ? 1 : 2,
              'label': 'S$i',
              'layoutX': threeD ? [180, 250, 30, 100][i] : 30 + 100 * i,
              'layoutY': threeD ? 153 : 130,
              'layoutWidth': 40,
              'layoutHeight': 40,
              'price': i < 2 ? 120 : 100,
              'status': ids.contains(i + 1)
                  ? 'RESERVED'
                  : taken && i < 2
                      ? 'BOOKED'
                      : 'AVAILABLE',
            }
        ]
      });
}

class TerraceApi extends FakeApi {
  TerraceApi() {
    threeD = true;
    viewerVersion = 1;
    gaStock = 80;
  }

  @override
  int get gaUnitTotal => 26;

  String tierKey = 'section:4';
  String mode = 'TERRACE';

  @override
  Future<SeatMap> seatMap(int id, {bool seats = true}) async =>
      SeatMap.fromJson({
        'eventId': id,
        'seatMap3d': threeD,
        if (viewerVersion != null) ...{
          'viewerVersion': viewerVersion,
          'viewerUrl': '/viewer/v1/index.html',
        },
        'maxTicketsPerBooking': limit,
        'layoutWidth': 400,
        'layoutHeight': 300,
        'stagePoints': [
          {'x': 100, 'y': 240},
          {'x': 300, 'y': 240},
          {'x': 300, 'y': 280},
          {'x': 100, 'y': 280},
        ],
        'sections': [
          {
            'id': 4,
            'name': 'Gallery',
            'bookingMode': 'GENERAL_ADMISSION',
            'price': 25,
            'capacity': 120,
            'available': gaStock - (ga[4] ?? 0),
            'points': [
              {'x': 10, 'y': 180},
              {'x': 200, 'y': 10},
              {'x': 390, 'y': 180},
              {'x': 200, 'y': 140},
            ],
          }
        ],
        'layoutObjects': [
          {
            'objectType': 'SEATING_TIERS',
            'layoutWidth': 0,
            'layoutDepth': 0,
            'viewerData': {
              'sections': {
                tierKey: {'mode': mode, 'rows': 6},
              },
            },
          }
        ],
        'seats': [],
      });
}

void main() {
  test('older venues keep gold finishes and new halls read the saved style',
      () {
    expect(SeatMap.fromJson({'eventId': 1}).venueStyle, 'GOLD-GOLD');
    expect(
        SeatMap.fromJson({'eventId': 1, 'venueStyle': 'NIGHT-SILVER'})
            .venueStyle,
        'NIGHT-SILVER');
  });
  Future<void> start(WidgetTester t, FakeApi api) async {
    t.view.physicalSize = const Size(360, 850);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: EventDetailScreen(
            event: EventSummary.fromJson({
              'id': 1,
              'name': 'Live',
              'hallName': 'Hall',
              'status': 'PUBLISHED'
            }),
            api: api)));
    await t.pumpAndSettle();
  }

  Future<void> press(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Offset seatCenter(WidgetTester t, int id) {
    final map = t.widget<HallPlan>(find.byType(HallPlan)).map;
    final seat = map.seats.singleWhere((s) => s.id == id);
    final hall =
        t.renderObject<RenderBox>(find.byKey(const ValueKey('hall-plan')));
    return hall.localToGlobal(Offset(
      (seat.x + seat.w / 2) * hall.size.width / map.layoutWidth,
      (seat.y + seat.h / 2) * hall.size.height / map.layoutHeight,
    ));
  }

  bool addEnabled(WidgetTester t, String label) =>
      t
          .widget<IconButton>(find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == 'Add $label'))
          .onPressed !=
      null;

  test('sales close at the instant of endAt, allowing missing legacy values',
      () {
    final cutoff = DateTime.utc(2026, 7, 20, 18);
    final event =
        EventSummary.fromJson({'id': 1, 'endAt': '2026-07-20T21:00:00+03:00'});
    expect(
        eventHasEnded(
            event.endAt, cutoff.subtract(const Duration(microseconds: 1))),
        isFalse);
    expect(eventHasEnded(event.endAt, cutoff), isTrue);
    expect(eventHasEnded(null, cutoff), isFalse);
  });

  testWidgets(
      'ticketing stays portrait through navigation and restores the host on exit',
      (t) async {
    final messenger = t.binding.defaultBinaryMessenger;
    final requests = <List<String>>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') {
        requests.add(List<String>.from(call.arguments as List));
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    final api = FakeApi();
    addTearDown(api.close);
    final navigator = GlobalKey<NavigatorState>();
    await t.pumpWidget(
        MaterialApp(navigatorKey: navigator, home: const Scaffold()));
    for (final host in [
      const <DeviceOrientation>[],
      const [DeviceOrientation.landscapeLeft],
    ]) {
      requests.clear();
      navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => EventsScreen(api: api, restoreOrientations: host)));
      await t.pumpAndSettle();
      await press(t, find.text('Live'));
      expect(find.byType(EventDetailScreen), findsOneWidget);
      navigator.currentState!.pop();
      await t.pumpAndSettle();
      expect(requests, [
        ['DeviceOrientation.portraitUp']
      ]);
      navigator.currentState!.pop();
      await t.pumpAndSettle();
      expect(requests, [
        ['DeviceOrientation.portraitUp'],
        host.map((value) => value.toString()).toList(),
      ]);
    }
  });

  testWidgets(
      'an ended published event keeps its details without offering tickets or a pending hold',
      (t) async {
    final api = FakeApi()
      ..listedEndAt = DateTime.utc(2020)
      ..ids = [1];
    await t.pumpWidget(MaterialApp(home: EventsScreen(api: api)));
    await t.pumpAndSettle();
    expect(find.text('Ended'), findsOneWidget);
    expect(find.text('Pending reservation'), findsNothing);
    await press(t, find.text('Live'));
    expect(find.textContaining('Ticket sales are closed'), findsOneWidget);
    expect(find.text('Live music'), findsOneWidget);
    expect(find.text('Seating Plan Layout'), findsNothing);
    expect(find.textContaining('Resume booking'), findsNothing);
    expect(api.creates + api.updates, 0);
  });

  testWidgets(
      'endAt on the detail response closes pricing with a legacy listing',
      (t) async {
    final api = FakeApi()..detailEndAt = DateTime.utc(2020);
    await start(t, api);
    expect(find.textContaining('Ticket sales are closed'), findsOneWidget);
    expect(find.byTooltip('Add VIP'), findsNothing);
    expect(find.text('Seating Plan Layout'), findsNothing);
  });

  testWidgets(
      'a current hold cannot continue from the map or pay after the event ends',
      (t) async {
    final api = FakeApi()..ids = [1];
    final event =
        EventSummary.fromJson({'id': 1, 'endAt': '2020-01-01T00:00:00Z'});
    final booking = api.result();
    expect(booking.hasActiveHold, isTrue);
    await t.pumpWidget(MaterialApp(
        home: SeatMapScreen(
      event: event,
      api: api,
      initialMap: await api.seatMap(1),
      booking: booking,
      quantities: const {},
    )));
    await t.pumpAndSettle();
    expect(find.textContaining('Ticket sales are closed'), findsOneWidget);
    expect(find.text('Continue'), findsNothing);
    expect(find.byType(HallPlan), findsNothing);
    await t.pumpWidget(MaterialApp(
        home: PaymentMethodsScreen(booking: booking, eventEndAt: event.endAt)));
    expect(find.textContaining('Ticket sales are closed'), findsOneWidget);
    expect(find.text('Credit Card'), findsNothing);
    expect(api.creates + api.updates, 0);
  });

  testWidgets('My Tickets blocks ended holds but retains issued tickets',
      (t) async {
    final data = {
      'id': 42,
      'eventEndAt': '2020-01-01T00:00:00Z',
      'expiresAt':
          DateTime.now().add(const Duration(minutes: 5)).toIso8601String(),
      'quantity': 1,
      'status': 'PENDING_PAYMENT',
    };
    final pending = Booking.fromJson(data);
    expect(pending.hasActiveHold, isFalse);
    await t.pumpWidget(
        MaterialApp(home: BookingScreen(bookingId: 42, initial: pending)));
    expect(find.textContaining('Ticket sales are closed'), findsOneWidget);
    expect(find.text('Proceed to Payment'), findsNothing);
    await t
        .pumpWidget(MaterialApp(home: PaymentMethodsScreen(booking: pending)));
    expect(find.text('Credit Card'), findsNothing);
    final confirmed = Booking.fromJson({
      ...data,
      'status': 'CONFIRMED',
      'tickets': [
        {'ticketNumber': 'TK-42-1', 'sectionName': 'GA'}
      ]
    });
    await t.pumpWidget(
        MaterialApp(home: BookingScreen(bookingId: 42, initial: confirmed)));
    expect(find.text('#TK-42-1'), findsOneWidget);
  });

  testWidgets(
      '2D preview keeps pricing quantities and creates the edited GA hold once',
      (t) async {
    final api = TerraceApi()..threeD = false;
    await start(t, api);
    await press(t, find.byTooltip('Add Gallery'));
    await press(t, find.text('Seating Plan Layout'));
    final plan = find.byType(SectionMapView);
    expect(t.widget<SectionMapView>(plan).gaQuantities, {4: 1});
    expect(find.text('Gallery × 1'), findsOneWidget);
    expect(api.creates, 0);
    final rect = t.getRect(find.descendant(
        of: plan,
        matching: find
            .byWidgetPredicate((w) => w is CustomPaint && w.painter != null)));
    await t.tapAt(rect.topLeft + Offset(rect.width / 2, rect.height * .3));
    await t.pumpAndSettle();
    await press(t, find.byTooltip('Add Gallery'));
    await press(t, find.text('Apply quantity'));
    expect(t.widget<SectionMapView>(plan).gaQuantities, {4: 2});
    expect(find.text('52 JOD'), findsOneWidget);
    expect(api.creates, 0);
    await press(t, find.text('Continue'));
    expect(api.creates, 1);
    expect(api.updates, 0);
    expect(api.ids, isEmpty);
    expect(api.seated, isEmpty);
    expect(api.ga, {4: 2});
    final booking = t
        .widget<PaymentMethodsScreen>(find.byType(PaymentMethodsScreen))
        .booking;
    expect(booking.generalAdmission.single.sectionId, 4);
    expect(booking.generalAdmission.single.quantity, 2);
    expect(find.text('GA1 × 2'), findsOneWidget);
    expect(find.text('Total • 52.00 JOD'), findsOneWidget);
  });

  for (final (status, minutesLeft, enabled) in [
    ('PENDING_PAYMENT', 5, true),
    ('PENDING', 5, true),
    ('CANCELLED', 5, false),
    ('CONFIRMED', 5, false),
    ('EXPIRED', 5, false),
    ('PENDING', -1, false),
    ('PENDING', null, false),
  ]) {
    testWidgets(
        'payment requires an active hold ($status, $minutesLeft minutes left)',
        (t) async {
      final booking = Booking.fromJson({
        'id': 42,
        'status': status,
        'quantity': 1,
        'totalAmount': 120,
        if (minutesLeft != null)
          'expiresAt': DateTime.now()
              .add(Duration(minutes: minutesLeft))
              .toIso8601String(),
      });
      await t.pumpWidget(
          MaterialApp(home: PaymentMethodsScreen(booking: booking)));
      final option = find.ancestor(
          of: find.text('Credit Card'), matching: find.byType(InkWell));
      expect(t.widget<InkWell>(option).onTap != null, enabled);
    });
  }

  for (final remove in [true, false]) {
    testWidgets(
        remove
            ? 'clearing GA keeps the held seat and submits no GA lines'
            : 'increasing GA counts held seats toward the limit and updates once',
        (t) async {
      final api = FakeApi()..limit = 3;
      await start(t, api);
      await press(t, find.byTooltip('Add VIP'));
      await press(t, find.byTooltip('Add GA1'));
      await press(t, find.text('Continue'));
      await press(t, find.text('GA1 × 1'));
      await press(t, find.byTooltip(remove ? 'Remove GA1' : 'Add GA1'));
      if (!remove) {
        expect(addEnabled(t, 'GA1'), isFalse);
        expect(find.text('Maximum 3 tickets per booking.'), findsOneWidget);
      }
      await press(t, find.text('Apply quantity'));
      final requested = remove ? <int, int>{} : {4: 2};
      final plan = t.widget<HallPlan>(find.byType(HallPlan));
      expect(plan.gaQuantities, requested);
      expect(plan.selected, {1});
      expect(t.widget<TicketTotal>(find.byType(TicketTotal)).total,
          remove ? 120 : 320);
      expect(api.ga, {4: 1});
      expect(api.updates, 0);
      await press(t, find.text('Continue'));
      expect(api.ids, [1]);
      expect(api.ga, requested);
      expect(api.updates, 1);
      final booking = t
          .widget<PaymentMethodsScreen>(find.byType(PaymentMethodsScreen))
          .booking;
      expect(booking.quantity, remove ? 1 : 3);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(t.widget<HallPlan>(find.byType(HallPlan)).gaQuantities, requested);
      await press(t, find.text('Continue'));
      expect(find.byType(PaymentMethodsScreen), findsOneWidget);
      expect(api.creates, 1);
      expect(api.updates, 1);
      expect(api.releases, 0);
    });
  }

  testWidgets('a sold-out section still lets the holder restore their ticket',
      (t) async {
    final api = FakeApi()..gaStock = 1;
    await start(t, api);
    await press(t, find.byTooltip('Add GA1'));
    await press(t, find.text('Continue'));
    final plan = t.widget<HallPlan>(find.byType(HallPlan));
    expect(plan.map.sectionById(4)!.available, 0);
    expect(plan.gaQuantities, {4: 1});
    await press(t, find.text('GA1 × 1'));
    expect(find.textContaining('1 available to you'), findsOneWidget);
    expect(addEnabled(t, 'GA1'), isFalse);
    await press(t, find.byTooltip('Remove GA1'));
    await press(t, find.text('Apply quantity'));
    expect(t.widget<TicketTotal>(find.byType(TicketTotal)).onContinue, isNull);
    await press(t, find.text('GA1 × 0'));
    await press(t, find.byTooltip('Add GA1'));
    await press(t, find.text('Apply quantity'));
    await press(t, find.text('Continue'));
    expect(find.byType(PaymentMethodsScreen), findsOneWidget);
    expect(api.ga, {4: 1});
    expect(api.creates, 1);
    expect(api.updates + api.releases, 0);
  });

  testWidgets('journey prints actions once and skips automatic map refreshes',
      (t) async {
    final messages = <String>[];
    final original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null && message.startsWith('[Journey]')) {
        messages.add(message);
      }
    };
    try {
      await start(t, FakeApi());
      await press(t, find.byTooltip('Add VIP'));
      await press(t, find.text('Continue'));
      expect(
          messages.where(
              (line) => line.contains('Quantity event=1 section=1 tickets=1')),
          hasLength(1));
      expect(messages.any((line) => line.contains('completed booking=42')),
          isTrue);
      expect(
          messages.any((line) => line.contains('Map loaded event=1')), isTrue);
      messages.clear();
      await t.pump(const Duration(seconds: 9));
      await t.pump();
      expect(messages, isEmpty);
    } finally {
      debugPrint = original;
    }
  });

  testWidgets('legend lists each name once and preserves distinct colors',
      (t) async {
    final map = SeatMap.fromJson({
      'eventId': 2,
      'sections': [
        {'id': 13, 'name': 'VIP', 'color': '#ffa800'},
        {'id': 12, 'name': 'Class A', 'color': '#43769e'},
        {'id': 14, 'name': ' vip ', 'color': '#FFA800'},
        {'id': 15, 'name': 'Class A', 'color': '#5C6BC0'},
      ]
    });
    await t.pumpWidget(MaterialApp(home: Scaffold(body: PlanLegend(map: map))));
    expect(find.text('VIP'), findsOneWidget);
    expect(find.text('Class A'), findsOneWidget);
    expect(find.textContaining('#'), findsNothing);
    expect(t.widgetList<Container>(find.byType(Container)).map((w) => w.color),
        const [Color(0xffffa800), Color(0xff43769e), Color(0xff5c6bc0)]);
  });

  testWidgets(
      'shared names hide IDs while pricing, selection and search retain the section',
      (t) async {
    final api = FakeApi()..sameNames = true;
    await start(t, api);
    expect(find.textContaining('VIP #'), findsNothing);
    expect(find.text('VIP'), findsOneWidget);
    final vip = find.widgetWithText(PriceGroup, 'VIP');
    expect(find.descendant(of: vip, matching: find.byType(PriceRow)),
        findsNWidgets(2));
    for (final label in ['Left', 'Right', '120 JOD', '100 JOD']) {
      expect(
          find.descendant(of: vip, matching: find.text(label)), findsOneWidget);
    }
    await press(t, find.byTooltip('Add VIP Left'));
    await press(t, find.byTooltip('Add VIP Right'));
    await press(t, find.byTooltip('Add VIP Right'));
    expect(t.widget<TicketTotal>(find.byType(TicketTotal)).total, 320);
    await press(t, find.text('Continue'));
    expect(api.seated, {1: 1, 2: 2});
    expect(find.text('VIP'), findsOneWidget);
    expect(find.textContaining('VIP #'), findsNothing);
    expect(find.text('VIP × 1'), findsOneWidget);
    expect(find.text('VIP × 2'), findsOneWidget);
    await press(t, find.byTooltip('Choose by seat number'));
    await t.enterText(find.byType(TextField), 'VIP S3');
    await t.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'S0'), findsNothing);
    await press(t, find.widgetWithText(ListTile, 'S3'));
    expect(t.widget<HallPlan>(find.byType(HallPlan)).selected, {1, 3});
    await press(t, find.text('Continue'));
    expect(api.ids, [1, 3]);
  });

  testWidgets('one sold-out side leaves the other price and counter active',
      (t) async {
    final api = FakeApi()
      ..sameNames = true
      ..taken = true;
    await start(t, api);
    final vip = find.widgetWithText(PriceGroup, 'VIP');
    expect(find.descendant(of: vip, matching: find.text('Sold Out')),
        findsOneWidget);
    expect(find.byTooltip('Add VIP Left'), findsNothing);
    await press(t, find.byTooltip('Add VIP Right'));
    expect(t.widget<TicketTotal>(find.byType(TicketTotal)).total, 100);
    await press(t, find.text('Continue'));
    expect(api.seated, {2: 1});
  });

  test('side labels follow the map, never section IDs or response order', () {
    final map = SeatMap.fromJson({
      'eventId': 2,
      'sections': [
        {'id': 14, 'name': 'VIP'},
        {'id': 13, 'name': 'VIP'},
        {'id': 15, 'name': 'Class A'},
        {'id': 12, 'name': 'Class A'},
      ],
      'seats': [
        {'seatId': 1, 'sectionId': 14, 'layoutX': 250},
        {'seatId': 2, 'sectionId': 13, 'layoutX': 450},
        {'seatId': 3, 'sectionId': 15, 'layoutX': 220},
        {'seatId': 4, 'sectionId': 12, 'layoutX': 230},
      ]
    });
    final vip = map.sectionsByName.first;
    expect(map.sectionSide(vip.last, vip), 'Right');
    expect(map.sectionSide(vip.first, vip), 'Left');
    final other = map.sectionsByName.last;
    expect(map.sectionSide(other.first, other), isNull);
  });

  testWidgets('Continue reflects availability on the first frame of each poll',
      (t) async {
    final api = FakeApi();
    await start(t, api);
    await press(t, find.byTooltip('Add VIP'));
    await press(t, find.byTooltip('Add Class A'));
    TicketTotal total() => t.widget<TicketTotal>(find.byType(TicketTotal));
    expect(total().onContinue, isNotNull);

    // A second pump would hide a transient FutureBuilder waiting frame.
    await t.pump(const Duration(seconds: 8));
    expect(total().onContinue, isNotNull);
    expect(total().total, 220);

    api.limit = 1;
    await t.pump(const Duration(seconds: 8));
    expect(total().onContinue, isNull);
    expect(find.text('Availability changed. Reset quantities'), findsOneWidget);

    api.taken = true;
    await t.pump(const Duration(seconds: 8));
    expect(total().total, 100);
    expect(total().onContinue, isNotNull);
    expect(find.text('Sold Out'), findsNWidgets(2));
    expect(api.creates, 0);
  });

  for (final change in ['missing', 'unpriced', 'general admission']) {
    testWidgets(
        'refresh keeps only the held seat when its section becomes $change',
        (t) async {
      final api = FakeApi();
      await start(t, api);
      await press(t, find.byTooltip('Add VIP'));
      await press(t, find.text('Continue'));
      await press(t, find.byTooltip('Choose by seat number'));
      await press(t, find.widgetWithText(ListTile, 'S1'));
      HallPlan plan() => t.widget<HallPlan>(find.byType(HallPlan));
      expect(plan().selected, {1, 2});
      if (change == 'missing') api.vipMode = null;
      if (change == 'unpriced') api.vipPrice = null;
      if (change == 'general admission') api.vipMode = 'GENERAL_ADMISSION';
      await t.pump(const Duration(seconds: 8));
      await t.pumpAndSettle();
      expect(plan().selected, {1});
      expect(find.text('Availability changed. Check your selection.'),
          findsOneWidget);
      await press(t, find.text('Continue'));
      expect(api.updates, 0);
      expect(find.text('Seats · S0'), findsOneWidget);
      expect(find.text('Total • 120.00 JOD'), findsOneWidget);
    });
  }

  testWidgets('per-class totals, sold out, map totals and replacement',
      (t) async {
    final api = FakeApi();
    await start(t, api);
    expect(find.text('Continue'), findsNothing);
    expect(find.text('Sold Out'), findsOneWidget);
    await press(t, find.text('Seating Plan Layout'));
    expect(find.byType(HallPlan), findsOneWidget);
    expect(find.text('Continue'), findsNothing);
    expect(api.creates, 0);
    await t.pageBack();
    await t.pumpAndSettle();
    await press(t, find.byTooltip('Add VIP'));
    for (var i = 0; i < 2; i++) {
      await press(t, find.byTooltip('Add Class A'));
    }
    expect(t.widget<TicketTotal>(find.byType(TicketTotal)).total, 320);
    await press(t, find.text('Continue'));
    final plan = find.byKey(const ValueKey('hall-plan'));
    Future<void> pick(int i) async {
      final size = t.getSize(plan);
      await t.tapAt(t.getTopLeft(plan) +
          Offset(size.width * (50 + i * 100) / 400, size.height / 2));
      await t.pumpAndSettle();
    }

    bool ready() =>
        t.widget<TicketTotal>(find.byType(TicketTotal)).onContinue != null;
    expect(api.seated, {1: 1, 2: 2});
    expect(ready(), isTrue);
    await pick(0);
    expect(ready(), isTrue);
    expect(t.widget<TicketTotal>(find.byType(TicketTotal)).total, 200);
    await pick(1);
    expect(ready(), isTrue);
    await press(t, find.text('Continue'));
    expect(api.ids, unorderedEquals([2, 3, 4]));
    expect(api.updates, 1);
    expect(api.creates, 1);
    expect(
        t
            .widget<PaymentMethodsScreen>(find.byType(PaymentMethodsScreen))
            .booking
            .id,
        42);
  });
  for (final add in [true, false]) {
    testWidgets(
        add ? 'add a seat in a new section' : 'remove last seat and keep GA',
        (t) async {
      final api = FakeApi();
      await start(t, api);
      await press(t, find.byTooltip('Add VIP'));
      if (!add) {
        await press(t, find.byTooltip('Add GA1'));
      }
      await press(t, find.text('Continue'));
      final plan = find.byKey(const ValueKey('hall-plan'));
      final size = t.getSize(plan);
      Future<void> pick(int i) async {
        await t.tapAt(t.getTopLeft(plan) +
            Offset(size.width * (50 + i * 100) / 400, size.height / 2));
        await t.pumpAndSettle();
      }

      if (add) {
        await pick(0);
        expect(
            t.widget<TicketTotal>(find.byType(TicketTotal)).onContinue, isNull);
        await pick(0);
      }
      await pick(add ? 2 : 0);
      expect(t.widget<TicketTotal>(find.byType(TicketTotal)).total,
          add ? 220 : 100);
      await press(t, find.text('Continue'));
      expect(api.ids, unorderedEquals(add ? [1, 3] : <int>[]));
      expect(api.updates, 1);
      expect(find.byType(PaymentMethodsScreen), findsOneWidget);
    });
  }
  testWidgets(
      'map enforces event limit across sections including GA and allows swaps',
      (t) async {
    final api = FakeApi()..limit = 2;
    await start(t, api);
    await press(t, find.byTooltip('Add VIP'));
    await press(t, find.byTooltip('Add GA1'));
    await press(t, find.text('Continue'));
    final plan = find.byKey(const ValueKey('hall-plan'));
    final size = t.getSize(plan);
    Future<void> pick(int i) async {
      await t.tapAt(t.getTopLeft(plan) +
          Offset(size.width * (50 + i * 100) / 400, size.height / 2));
      await t.pumpAndSettle();
    }

    await pick(2);
    expect(find.text('Maximum 2 tickets per booking.'), findsOneWidget);
    expect(
        t.widget<TicketTotal>(find.byType(TicketTotal)).onContinue, isNotNull);
    await pick(0);
    await pick(2);
    expect(t.widget<TicketTotal>(find.byType(TicketTotal)).total, 200);
    await press(t, find.text('Continue'));
    expect(api.ids, [3]);
    expect(api.ga, {4: 1});
    expect(api.updates, 1);
  });
  testWidgets('full screen enlarges viewport and zoom keeps taps aligned',
      (t) async {
    final api = FakeApi();
    await start(t, api);
    await press(t, find.byTooltip('Add VIP'));
    await press(t, find.text('Continue'));
    final viewer = find.byType(InteractiveViewer);
    final before = t.getSize(viewer);
    await press(t, find.byTooltip('Full screen'));
    expect(t.getSize(viewer).height, greaterThan(before.height));
    expect(find.byType(TicketTotal), findsNothing);
    await press(t, find.byTooltip('Zoom in'));
    final controller =
        t.widget<InteractiveViewer>(viewer).transformationController!;
    expect(controller.value.getMaxScaleOnAxis(), 2);
    final plan = find.byKey(const ValueKey('hall-plan'));
    final size = t.getSize(plan);
    await t.tapAt(t.getCenter(plan) + Offset(size.width / 4, 0));
    await t.pumpAndSettle();
    await press(t, find.byTooltip('Fit hall'));
    expect(controller.value.getMaxScaleOnAxis(), 1);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(api.releases, 0);
    expect(t.widget<TicketTotal>(find.byType(TicketTotal)).total, 220);
  });
  Future<void> Function(Map<String, dynamic>) mockViewer(WidgetTester t,
      {ValueChanged<Map<String, dynamic>>? sent}) {
    final messenger = t.binding.defaultBinaryMessenger;
    late MethodChannel channel;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views,
        (call) async {
      if (call.method == 'create') {
        expect(call.arguments['viewType'], 'dynamic-venue');
        channel = MethodChannel('dynamic-venue/${call.arguments['id']}');
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'send') {
            sent?.call(
                jsonDecode(call.arguments as String) as Map<String, dynamic>);
          }
          return null;
        });
        return 1;
      }
      return null;
    });
    return (body) async {
      await messenger.handlePlatformMessage(
          channel.name,
          channel.codec
              .encodeMethodCall(MethodCall('message', jsonEncode(body))),
          (_) {});
      await t.pump();
    };
  }

  testWidgets(
      'configured 2D hands the draft to HallPlan when viewer metadata disappears',
      (t) async {
    final api = FakeApi()
      ..viewerVersion = 1
      ..viewerConfig = {
        'defaultMode': '2D',
        'modes': ['2D', '3D']
      };
    final packets = <Map<String, dynamic>>[];
    final message = mockViewer(t, sent: packets.add);
    await start(t, api);
    final preview = find.text('Seating Plan Layout');
    await t.ensureVisible(preview);
    await t.pumpAndSettle();
    await t.tap(preview);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.pump();
    expect(find.byType(AndroidView), findsOneWidget);
    await message({'type': 'ready', 'version': 1});
    await message({'type': 'rendered'});
    expect(packets.first['layout']['viewerConfig'], api.viewerConfig);
    await message({'type': 'toggleSeat', 'seatId': 2});
    expect(packets.last['selected'], [2]);

    api.viewerVersion = null;
    await t.pump(const Duration(seconds: 8));
    await t.pumpAndSettle();
    expect(find.byType(AndroidView), findsNothing);
    expect(find.byType(DynamicVenue), findsNothing);
    expect(t.widget<HallPlan>(find.byType(HallPlan)).selected, {2});
    await t.tapAt(seatCenter(t, 3));
    await t.pumpAndSettle();
    expect(t.widget<HallPlan>(find.byType(HallPlan)).selected, {2, 3});
    expect(api.creates + api.updates + api.releases, 0);
  });

  testWidgets(
      'Live 3D has no switch and a viewer error keeps the hold and selection in 2D',
      (t) async {
    final api = FakeApi()
      ..threeD = true
      ..viewerVersion = 1
      ..ids = [1];
    final message = mockViewer(t);
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: SeatMapScreen(
            event: EventSummary.fromJson(
                {'id': 1, 'name': 'Live', 'status': 'PUBLISHED'}),
            api: api,
            initialMap: await api.seatMap(1),
            quantities: const {},
            booking: api.result())));
    await t.pump();
    await t.pump();
    expect(find.byType(AndroidView), findsOneWidget);
    expect(find.text('Seat map'), findsNothing);
    await message({'type': 'ready', 'version': 1});
    await message({'type': 'rendered'});
    await message({'type': 'toggleSeat', 'seatId': 2});
    expect(find.text('Seat map'), findsNothing);
    expect(find.byType(HallPlan), findsNothing);
    await message({'type': 'error'});
    await t.pump(const Duration(seconds: 8));
    await t.pump();
    final plan = t.widget<HallPlan>(find.byType(HallPlan));
    expect(plan.held, {1});
    expect(plan.selected, {1, 2});
    expect(find.byType(AndroidView), findsNothing);
    expect(find.byType(SectionMapView), findsNothing);
    expect(find.text('Retry live 3D'), findsNothing);
    expect(find.text('3D Tour'), findsNothing);
    // Polling a new admin setting opens a fresh viewer. A silent WebView
    // must fall back as well, without releasing or changing the held seats.
    api.threeD = false;
    await t.pump(const Duration(seconds: 8));
    await t.pump();
    expect(find.byType(HallPlan), findsOneWidget);
    api.threeD = true;
    await t.pump(const Duration(seconds: 8));
    await t.pump();
    expect(find.byType(AndroidView), findsOneWidget);
    await t.pump(const Duration(seconds: 22));
    await t.pump();
    expect(find.byType(AndroidView), findsNothing);
    expect(t.widget<HallPlan>(find.byType(HallPlan)).selected, {1, 2});
    expect(t.widget<HallPlan>(find.byType(HallPlan)).held, {1});
    expect(api.updates + api.releases + api.creates, 0);
  });

  testWidgets(
      'GA terraces edit quantity from Live 3D and keep it through 2D fallback',
      (t) async {
    final api = TerraceApi();
    final packets = <Map<String, dynamic>>[];
    final message = mockViewer(t, sent: packets.add);
    await start(t, api);
    await press(t, find.byTooltip('Add Gallery'));
    await press(t, find.byTooltip('Add Gallery'));
    await t.tap(find.text('Continue'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.pump();
    expect(api.creates, 1);
    expect(api.ga, {4: 2});
    expect(api.seated, isEmpty);
    expect(api.ids, isEmpty);
    expect(find.byType(AndroidView), findsOneWidget);
    expect(find.byTooltip('Zoom in'), findsOneWidget);
    expect(find.byTooltip('Choose by seat number'), findsNothing);
    expect(find.text('Selection'), findsNothing);
    expect(find.text('Gallery × 2'), findsOneWidget);
    await message({'type': 'ready', 'version': 1});
    await message({'type': 'rendered'});
    final packet = packets.first;
    expect(packet['type'], 'layout');
    expect(packet['admissions'], {'section:4': 2});
    expect(packet['available'], isEmpty);
    expect(packet['selected'], isEmpty);
    expect(packet['layout']['seats'], isEmpty);
    final objects = packet['layout']['layoutObjects'] as List;
    expect(objects.single['viewerData']['sections']['section:4']['mode'],
        'TERRACE');
    await message({'type': 'toggleSeat', 'seatId': 1});
    await message({'type': 'chooseAdmission', 'sectionId': 4});
    await t.pumpAndSettle();
    expect(find.text('General admission · No assigned seat'), findsOneWidget);
    await press(t, find.byTooltip('Add Gallery'));
    await press(t, find.text('Apply quantity'));
    expect(packets.last['type'], 'state');
    expect(packets.last['admissions'], {'section:4': 3});
    expect(api.ga, {4: 2});
    await message({'type': 'error'});
    await t.pumpAndSettle();
    expect(find.byType(SectionMapView), findsOneWidget);
    expect(find.byType(HallPlan), findsNothing);
    expect(find.text('Gallery × 3'), findsOneWidget);
    expect(t.widget<SectionMapView>(find.byType(SectionMapView)).gaQuantities,
        {4: 3});
    api.threeD = false;
    await t.pump(const Duration(seconds: 8));
    await t.pumpAndSettle();
    expect(t.widget<SectionMapView>(find.byType(SectionMapView)).gaQuantities,
        {4: 3});
    await press(t, find.text('Continue'));
    expect(find.byType(PaymentMethodsScreen), findsOneWidget);
    expect(api.creates, 1);
    expect(api.ga, {4: 3});
    expect(api.updates, 1);
    expect(api.releases, 0);
  });

  testWidgets('ordinary GA, mismatched keys and unsupported viewers stay in 2D',
      (t) async {
    final api = TerraceApi()..mode = 'TIERED';
    await start(t, api);
    await press(t, find.text('Seating Plan Layout'));
    expect(find.byType(SectionMapView), findsOneWidget);
    expect(find.textContaining('Tap a section to choose tickets.'),
        findsOneWidget);
    expect(find.text('Choose tickets'), findsOneWidget);
    expect(find.text('Find a seat'), findsNothing);
    api.mode = 'TERRACE';
    api.tierKey = 'section:42';
    await t.pump(const Duration(seconds: 8));
    await t.pump();
    expect(find.byType(SectionMapView), findsOneWidget);
    api.tierKey = 'section:4';
    api.viewerVersion = 2;
    await t.pump(const Duration(seconds: 8));
    await t.pump();
    expect(find.byType(SectionMapView), findsOneWidget);
    api.viewerVersion = null;
    await t.pump(const Duration(seconds: 8));
    await t.pump();
    expect(find.byType(SectionMapView), findsOneWidget);
    expect(find.byType(DynamicVenue), findsNothing);
    expect(find.byType(AndroidView), findsNothing);
    api.viewerVersion = 1;
    api.threeD = false;
    await t.pump(const Duration(seconds: 8));
    await t.pump();
    expect(find.byType(SectionMapView), findsOneWidget);
    expect(find.byType(AndroidView), findsNothing);
    expect(api.creates, 0);
  });

  testWidgets(
      'an admin mode change and an unsupported viewer keep 2D seats interactive',
      (t) async {
    final api = FakeApi()
      ..threeD = true
      ..viewerVersion = 99;
    await start(t, api);
    await press(t, find.text('Seating Plan Layout'));
    expect(find.byType(HallPlan), findsOneWidget);
    expect(find.text('3D Tour'), findsNothing);
    await t.tapAt(seatCenter(t, 1));
    await t.pumpAndSettle();
    expect(t.widget<HallPlan>(find.byType(HallPlan)).selected, {1});
    api.threeD = false;
    await t.pump(const Duration(seconds: 8));
    await t.pump();
    expect(t.widget<HallPlan>(find.byType(HallPlan)).selected, {1});
    expect(find.byType(AndroidView), findsNothing);
    expect(api.creates, 0);
  });
  testWidgets(
      '3D without viewer metadata allows a held seat change on the zoomed native plan',
      (t) async {
    final api = FakeApi()..threeD = true;
    await start(t, api);
    await press(t, find.byTooltip('Add VIP'));
    await press(t, find.text('Continue'));
    HallPlan plan() => t.widget<HallPlan>(find.byType(HallPlan));
    expect(find.byType(DynamicVenue), findsNothing);
    expect(find.byType(AndroidView), findsNothing);
    expect(find.text('3D Tour'), findsNothing);
    expect(plan().map.tables.map((e) => e.w), [60, 120]);
    expect(plan().held, {1});
    expect(plan().selected, {1});
    await press(t, find.byTooltip('Zoom in'));
    expect(plan().controller!.value.getMaxScaleOnAxis(), 2);
    final center = seatCenter(t, 1);
    await t.tapAt(center);
    await t.pumpAndSettle();
    expect(plan().selected, isEmpty);
    await t.tapAt(center);
    await t.pumpAndSettle();
    expect(plan().selected, {1});
    await t.tapAt(center);
    await t.pumpAndSettle();
    await t.tapAt(seatCenter(t, 2));
    await t.pumpAndSettle();
    expect(plan().selected, {2});
    expect(plan().held, {1});
    expect(api.ids, [1]);
    expect(api.updates + api.releases, 0);
    await press(t, find.text('Continue'));
    expect(api.ids, [2]);
    expect(api.creates, 1);
    expect(api.updates, 1);
    expect(api.releases, 0);
    expect(find.byType(PaymentMethodsScreen), findsOneWidget);
  });
  testWidgets(
      'direct map without viewer metadata lets customers choose a specific chair before creating a hold',
      (t) async {
    final api = FakeApi()..threeD = true;
    await start(t, api);
    await press(t, find.text('Seating Plan Layout'));
    expect(find.byType(DynamicVenue), findsNothing);
    await t.tapAt(seatCenter(t, 1));
    await t.pumpAndSettle();
    expect(t.widget<HallPlan>(find.byType(HallPlan)).selected, {1});
    expect(api.creates, 0);
    await press(t, find.text('Continue'));
    expect(api.ids, [1]);
    expect(api.creates, 1);
    expect(api.updates, 0);
    expect(find.byType(PaymentMethodsScreen), findsOneWidget);
  });
  for (final threeD in [false, true]) {
    testWidgets(
        'zoomed ${threeD ? "3D fallback" : "2D"} preview stays pinned as selection changes',
        (t) async {
      final api = FakeApi()..threeD = threeD;
      await start(t, api);
      await press(t, find.text('Seating Plan Layout'));
      final viewer = find.byType(InteractiveViewer);
      final rect = t.getRect(viewer);
      final controller =
          t.widget<InteractiveViewer>(viewer).transformationController!;
      final id = threeD ? 1 : 2;
      final local = seatCenter(t, id) - rect.topLeft;
      controller.value = Matrix4.identity()
        ..setEntry(0, 0, 8)
        ..setEntry(1, 1, 8)
        ..setEntry(0, 3, rect.width / 2 - 8 * local.dx)
        ..setEntry(1, 3, rect.height / 2 - 8 * local.dy);
      await t.pumpAndSettle();
      final original = controller.value.clone();
      for (final selected in [true, false, true]) {
        await t.tapAt(rect.center);
        await t.pumpAndSettle();
        final ids = t.widget<HallPlan>(find.byType(HallPlan)).selected;
        expect(ids, selected ? {id} : <int>{});
        expect(t.getRect(viewer), rect);
        expect(controller.value, original);
        expect(find.text('Continue'), selected ? findsOneWidget : findsNothing);
        expect(api.creates, 0);
      }
    });
  }

  testWidgets('number search selects the exact seat from the 2D plan',
      (t) async {
    final api = FakeApi();
    await start(t, api);
    await press(t, find.text('Seating Plan Layout'));
    await press(t, find.byTooltip('Choose by seat number'));
    await t.enterText(find.byType(TextField), 'S3');
    await t.pumpAndSettle();
    await press(t, find.widgetWithText(ListTile, 'S3'));
    expect(t.widget<HallPlan>(find.byType(HallPlan)).selected, {4});
    await press(t, find.text('Continue'));
    expect(api.ids, [4]);
  });
  testWidgets('back keeps the hold and explicit cancellation releases it once',
      (t) async {
    final api = FakeApi();
    await start(t, api);
    await press(t, find.byTooltip('Add VIP'));
    await press(t, find.text('Continue'));
    await press(t, find.text('Continue'));
    expect(find.byType(PaymentMethodsScreen), findsOneWidget);
    expect(api.updates, 0);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(api.releases, 0);
    expect(find.text('S0'), findsOneWidget);
    await press(t, find.text('Cancel hold'));
    await press(t, find.text('Keep tickets'));
    expect(api.releases, 0);
    await press(t, find.text('Cancel hold'));
    await press(t, find.text('Release tickets'));
    expect(api.releases, 1);
    api.taken = true;
    await t.pump(const Duration(seconds: 8));
    await t.pump();
    await t.pump(const Duration(seconds: 9));
    await t.pumpAndSettle();
    expect(find.text('Sold Out'), findsNWidgets(2));
  });
  testWidgets(
      'checkout to Events and back restores mixed selection and expiry without another hold',
      (t) async {
    final api = FakeApi()..gaStock = 1;
    t.view.physicalSize = const Size(360, 850);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
        MaterialApp(theme: buildAppTheme(), home: EventsScreen(api: api)));
    await t.pumpAndSettle();
    await press(t, find.text('Live'));
    await press(t, find.byTooltip('Add VIP'));
    await press(t, find.byTooltip('Add GA1'));
    await press(t, find.text('Continue'));
    await press(t, find.text('Continue'));
    expect(find.byType(PaymentMethodsScreen), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('S0'), findsOneWidget);
    expect(find.text('GA1 × 1'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Pending reservation'), findsOneWidget);
    expect(api.releases, 0);
    api.taken = true;
    await press(t, find.text('Pending reservation'));
    await press(t, find.textContaining('Resume booking'));
    final plan = t.widget<HallPlan>(find.byType(HallPlan));
    expect(plan.selected, {1});
    expect(plan.gaQuantities, {4: 1});
    await press(t, find.text('Continue'));
    final resumed = t
        .widget<PaymentMethodsScreen>(find.byType(PaymentMethodsScreen))
        .booking;
    expect(resumed.id, 42);
    expect(resumed.expiresAt, api.deadline);
    expect(api.creates, 1);
    expect(api.updates + api.releases, 0);
  });

  testWidgets(
      'a pending seat can be restored on fresh open and edited on the same booking',
      (t) async {
    final api = FakeApi()..ids = [1];
    await start(t, api);
    await press(t, find.textContaining('Resume booking'));
    final plan = t.widget<HallPlan>(find.byType(HallPlan));
    plan.onSeat!(plan.map.seats[1]);
    await t.pumpAndSettle();
    await press(t, find.text('Continue'));
    expect(api.ids, [1, 2]);
    expect(api.creates + api.releases, 0);
    expect(api.updates, 1);
  });

  for (final state in [
    'CANCELLED',
    'CONFIRMED',
    'EXPIRED',
    'elapsed',
    'another event'
  ]) {
    testWidgets('does not restore a hold for $state', (t) async {
      final api = FakeApi()..ids = [1];
      if (state == 'elapsed') {
        api.deadline = DateTime.now().subtract(const Duration(minutes: 1));
      } else if (state == 'another event') {
        api.activeEventId = 42;
      } else {
        api.status = state;
      }
      await start(t, api);
      expect(find.textContaining('Resume booking'), findsNothing);
      expect(find.byTooltip('Add VIP'), findsOneWidget);
    });
  }

  testWidgets('a reservation cancelled elsewhere is rechecked before reopening',
      (t) async {
    final api = FakeApi()..ga = {4: 2};
    await start(t, api);
    api.status = 'CANCELLED';
    await press(t, find.textContaining('Resume booking'));
    expect(find.byType(SeatMapScreen), findsNothing);
    expect(find.textContaining('Resume booking'), findsNothing);
    expect(api.creates + api.updates + api.releases, 0);
  });

  testWidgets('multiple GA sections need no seat selection and share the limit',
      (t) async {
    final api = FakeApi();
    await start(t, api);
    await press(t, find.byTooltip('Add GA1'));
    for (var i = 0; i < 11; i++) {
      await press(t, find.byTooltip('Add GA2'));
    }
    expect(find.text('Maximum 12 tickets per booking.'), findsOneWidget);
    await press(t, find.text('Continue'));
    await press(t, find.text('Continue'));
    expect(api.ga, {4: 1, 5: 11});
    expect(api.updates, 0);
    expect(find.byType(PaymentMethodsScreen), findsOneWidget);
  });
}
