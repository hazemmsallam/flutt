import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ticketing_mobile/src/api/api_client.dart';
import 'package:ticketing_mobile/src/models/event_summary.dart';
import 'package:ticketing_mobile/src/models/seat_map.dart';
import 'package:ticketing_mobile/src/screens/event_detail_screen.dart';
import 'package:ticketing_mobile/src/widgets/dynamic_venue.dart';
import 'package:ticketing_mobile/src/widgets/ticket_plan.dart';

/// The two answers of a current server: with chairs, or prices only.
Map<String, dynamic> answer(
        {bool seats = true, int count = 2, int sold = 0, bool live = false}) =>
    {
      'eventId': 7,
      'maxTicketsPerBooking': 4,
      'layoutWidth': 400,
      'layoutHeight': 300,
      'seatMap3d': live,
      if (live) 'viewerVersion': 1,
      if (live) 'viewerUrl': '/viewer/v1/index.html',
      'sections': [
        {
          'id': 1,
          'name': 'VIP',
          'price': 120,
          'serviceFeePerTicket': 0,
          'bookingMode': 'SEATED',
          'capacity': count,
          'available': count - sold,
        }
      ],
      'seats': seats
          ? [
              for (var i = 1; i <= count; i++)
                {
                  'seatId': i,
                  'sectionId': 1,
                  'label': 'S$i',
                  'layoutX': 30 + 100 * (i % 3),
                  'layoutY': 130,
                  'layoutWidth': 40,
                  'layoutHeight': 40,
                  'status': i <= sold ? 'BOOKED' : 'AVAILABLE',
                }
            ]
          : null,
      'layoutObjects': seats ? <Object>[] : null,
    };

http.Response ok(Object body, [Map<String, String> headers = const {}]) =>
    http.Response(jsonEncode(body), 200, headers: headers);

ApiClient client(Future<http.Response> Function(http.Request) reply) {
  final api = ApiClient(client: MockClient(reply));
  addTearDown(api.close);
  return api;
}

void main() {
  test('prices come without chairs, unless the server is older', () async {
    final asked = <String>[];
    var current = true;
    final api = client((request) async {
      asked.add('${request.url.path}?${request.url.query}');
      return ok(answer(seats: !current));
    });
    final prices = await api.seatMap(7, seats: false);
    expect(prices.complete, isFalse);
    expect(prices.seats, isEmpty);
    expect(prices.hasIndividualSeats, isTrue);
    expect(prices.sections.single.available, 2);
    current = false;
    final older = await api.seatMap(7, seats: false);
    expect(older.complete, isTrue);
    expect(older.seats, hasLength(2));
    await api.seatMap(7);
    expect(asked, [
      '/api/events/7/seats?seats=false',
      '/api/events/7/seats?seats=false',
      '/api/events/7/seats?'
    ]);
  });

  test('a hall without chairs is complete', () {
    for (final json in [
      {'eventId': 7},
      {'eventId': 7, 'seats': <Object>[]}
    ]) {
      expect(SeatMap.fromJson(json).complete, isTrue);
      expect(SeatMap.fromJson(json).hasIndividualSeats, isFalse);
    }
  });

  test('an unchanged map is neither sent nor read again', () async {
    var sold = 0;
    final known = <String?>[];
    final api = client((request) async {
      final tag = 'W/"${request.url.query}$sold"';
      known.add(request.headers['If-None-Match']);
      return known.last == tag
          ? http.Response('', 304, headers: {'etag': tag})
          : ok(answer(seats: request.url.query.isEmpty, sold: sold),
              {'etag': tag});
    });
    final first = await api.seatMap(7);
    expect(await api.seatMap(7), same(first));
    // The two kinds of answer never stand in for each other.
    expect((await api.seatMap(7, seats: false)).complete, isFalse);
    sold = 1;
    final next = await api.seatMap(7);
    expect(next.seats.first.selectable, isFalse);
    expect(await api.seatMap(7), same(next));
    expect(known, [null, 'W/"0"', null, 'W/"0"', 'W/"1"']);
  });

  test('a stadium is read in the background with the same result and errors',
      () async {
    final body = jsonEncode(answer(count: 3000, sold: 1));
    expect(body.length, greaterThan(256 * 1024));
    var reply = http.Response(body, 200);
    final api = client((_) async => reply);
    final map = await api.seatMap(7);
    expect(map.seats, hasLength(3000));
    expect(map.seats.first.selectable, isFalse);
    expect(map.sections.single.available, 2999);
    reply = http.Response('<html>${' ' * 300000}', 502);
    await expectLater(
        api.seatMap(7),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'status', 502)
            .having((e) => e.message, 'message', contains('Unexpected'))));
  });

  group('event page', () {
    late List<String> asked;
    late Future<http.Response> Function() chairs;

    Future<void> open(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({'customerRef': 'test-device'});
      asked = [];
      final api = client((request) async {
        if (request.url.path == '/api/bookings') return ok(<Object>[]);
        if (request.url.path == '/api/events/7') return ok({'pricing': []});
        asked.add(request.url.query);
        return request.url.query == 'seats=false'
            ? ok(answer(seats: false))
            : await chairs();
      });
      await tester.pumpWidget(MaterialApp(
          home: EventDetailScreen(
              api: api,
              event: EventSummary.fromJson({
                'id': 7,
                'name': 'Match',
                'hallName': 'Stadium',
                'status': 'PUBLISHED',
                'endAt': '2099-01-01T00:00:00Z'
              }))));
      await tester.pumpAndSettle();
    }

    FilledButton seatButton(WidgetTester tester) => tester.widget(find.ancestor(
        of: find.text('Find a seat'), matching: find.byType(FilledButton)));

    testWidgets('chairs are fetched when the map opens, not before',
        (tester) async {
      final arrival = Completer<http.Response>();
      chairs = () => arrival.future;
      await open(tester);
      expect(find.byTooltip('Add VIP'), findsOneWidget);
      await tester.pump(const Duration(seconds: 17));
      expect(asked, isNotEmpty);
      expect(asked.toSet(), {'seats=false'});

      await tester.ensureVisible(find.text('Seating Plan Layout'));
      await tester.tap(find.text('Seating Plan Layout'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(asked.last, '');
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(HallPlan), findsNothing);
      expect(seatButton(tester).onPressed, isNull);

      arrival.complete(ok(answer()));
      await tester.pumpAndSettle();
      expect(find.byType(HallPlan), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(seatButton(tester).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a failed download of the chairs can be tried again',
        (tester) async {
      chairs = () async => http.Response('{"message":"Busy"}', 503);
      await open(tester);
      await tester.ensureVisible(find.text('Seating Plan Layout'));
      await tester.tap(find.text('Seating Plan Layout'));
      await tester.pumpAndSettle();
      expect(find.text('Unable to load the seats. Retry'), findsOneWidget);
      chairs = () async => ok(answer());
      await tester.tap(find.text('Unable to load the seats. Retry'));
      await tester.pumpAndSettle();
      expect(find.byType(HallPlan), findsOneWidget);
    });
  });

  testWidgets('the 3D viewer starts before the chairs and draws them once',
      (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final sent = <Map<String, dynamic>>[];
    late MethodChannel channel;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views,
        (call) async {
      if (call.method != 'create') return null;
      channel = MethodChannel('dynamic-venue/${call.arguments['id']}');
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'send') {
          sent.add(jsonDecode(call.arguments as String));
        }
        return null;
      });
      return 1;
    });
    Future<void> message(String body) async {
      await messenger.handlePlatformMessage(channel.name,
          channel.codec.encodeMethodCall(MethodCall('message', body)), (_) {});
      await tester.pump();
    }

    Future<void> show(SeatMap map) => tester.pumpWidget(MaterialApp(
        home: DynamicVenue(
            map: map,
            selected: const {},
            held: const {},
            onToggle: (_) {},
            fallback: const Text('2D'))));

    await show(SeatMap.fromJson(answer(seats: false, live: true)));
    await tester.pump();
    await message('{"type":"ready","version":1}');
    // A slow download of the chairs is not a failure of the viewer.
    await tester.pump(const Duration(seconds: 40));
    expect(sent, isEmpty);
    expect(find.text('2D'), findsNothing);

    await show(SeatMap.fromJson(answer(live: true)));
    await tester.pump();
    expect(sent.single['type'], 'layout');
    expect(sent.single['version'], 1);
    expect(sent.single['layout']['seats'], hasLength(2));
    expect(sent.single['available'], [1, 2]);
    // From here on the viewer has its usual time to draw.
    await tester.pump(const Duration(seconds: 22));
    expect(find.text('2D'), findsOneWidget);
  });
}
