import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ticketing_mobile/src/widgets/viewer_manifest.dart';
import 'signed_fixture.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ticketing_mobile/src/models/seat_map.dart';
import 'package:ticketing_mobile/src/widgets/dynamic_venue.dart';
import 'package:ticketing_mobile/src/widgets/viewer_assets.dart';

const entry = '/viewer/v1/index.html';
const local = 'http://127.0.0.1:8082';
SeatMap hall(
        {String url = entry,
        int version = 1,
        String status = 'AVAILABLE',
        int x = 5,
        bool enabled = true}) =>
    SeatMap.fromJson({
      'eventId': 2,
      'viewerUrl': url,
      'viewerVersion': version,
      'seatMap3d': enabled,
      'venueStyle': 'NIGHT-SILVER',
      'sections': [
        {'id': 1, 'name': 'VIP', 'price': 20},
        {'id': 2, 'name': 'VIP'},
        {
          'id': 3,
          'name': 'Standing',
          'bookingMode': 'GENERAL_ADMISSION',
          'price': 10
        }
      ],
      'seats': [
        {
          'seatId': 1,
          'sectionId': 1,
          'status': status,
          'label': 'A1',
          'layoutX': x
        },
        {'seatId': 2, 'sectionId': 1, 'status': 'RESERVED', 'label': 'A2'},
        {'seatId': 3, 'sectionId': 2, 'status': 'AVAILABLE', 'label': 'A1'},
        {'seatId': 4, 'sectionId': 3, 'status': 'AVAILABLE', 'label': 'F1'}
      ],
      'layoutObjects': [
        {
          'objectType': 'BALCONY',
          'shape': 'ARCH',
          'viewerData': {'height': 7}
        }
      ]
    });

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('remote 2D requires an explicit v1 plan and forwards only known modes',
      () {
    SeatMap plan(List<String> modes) => SeatMap.fromJson({
          'eventId': 2,
          'viewerUrl': entry,
          'viewerVersion': 1,
          'seatMap3d': false,
          'seats': [],
          'layoutObjects': [],
          'viewerConfig': {
            'defaultMode': '2D',
            'modes': modes,
            'extra': 'discard'
          }
        });
    for (final modes in [
      ['2D'],
      ['2D', '3D']
    ]) {
      final map = plan(modes);
      expect(ViewerAssets.supports(map, local), isTrue);
      expect(ViewerAssets.supports(map, 'http://example.com'), isFalse);
      final session = VenueSession();
      final first = jsonDecode(session.update(map, {}, {}));
      expect(first['layout']['viewerConfig'],
          {'defaultMode': '2D', 'modes': modes});
      expect(jsonDecode(session.update(map, {}, {}))['type'], 'state');
    }
    expect(ViewerAssets.supports(plan(['3D']), local), isFalse);
    expect(ViewerAssets.supports(plan(['2D', 'other']), local), isFalse);
  });

  test('disabled, legacy and unknown protocols stay on the bundled map', () {
    expect(ViewerAssets.supports(hall(), local), isTrue);
    expect(ViewerAssets.supports(hall(), 'https://events.example'), isTrue);
    expect(ViewerAssets.supports(hall(enabled: false), local), isFalse);
    expect(
        ViewerAssets.supports(
            SeatMap.fromJson({'eventId': 2, 'seatMap3d': true}), local),
        isFalse);
    expect(ViewerAssets.supports(hall(version: 2), local), isFalse);
    expect(ViewerAssets.supports(hall(), 'http://events.example'), isFalse);
    for (final url in [
      'https://other.test/viewer/v1/index.html',
      '/viewer/v1/../index.html',
      '$entry?a=1',
      '/api/events/2'
    ]) {
      expect(ViewerAssets.supports(hall(url: url), local), isFalse);
    }
  });
  test('only approved files from the API host and viewer directory load',
      () async {
    final fixture = await signedFiles({
      entry: 'asset',
      '/viewer/v1/ok.js': 'asset',
      '/viewer/v1/redirect.js': 'redirect',
      '/viewer/v1/bad.js': 'asset'
    });
    final paths = <String>[];
    final assets = ViewerAssets(local, entry, trust: fixture.trust,
        client: MockClient((req) async {
      if (req.url.path == ViewerAssets.manifestPath) return fixture.response;
      expect(req.url.origin, local);
      expect(req.followRedirects, isFalse);
      expect(req.headers.containsKey('X-Customer-Ref'), isFalse);
      paths.add(req.url.path);
      if (req.url.path.endsWith('redirect.js')) {
        return http.Response('redirect', 302,
            headers: {'content-type': 'text/javascript'});
      }
      return http.Response('asset', 200, headers: {
        'content-type': req.url.path.endsWith('ok.js')
            ? 'text/javascript;charset=utf-8'
            : 'text/html'
      });
    }));
    addTearDown(assets.close);
    expect(utf8.decode((await assets.read(entry))!), 'asset');
    expect(utf8.decode((await assets.read('/viewer/v1/ok.js'))!), 'asset');
    for (final path in [
      '/api/events/2',
      '/viewer/v2/main.js',
      '/viewer/v1/../main.js',
      '/viewer/v1/%2e/x.js',
      '/viewer/v1/ok.js?param=1',
      '/viewer/v1/redirect.js',
      '/viewer/v1/bad.js'
    ]) {
      expect(await assets.read(path), isNull);
    }
    expect(paths, [
      entry,
      '/viewer/v1/ok.js',
      '/viewer/v1/redirect.js',
      '/viewer/v1/bad.js'
    ]);
  });
  test('viewer file summary keeps only the first sanitized failure', () async {
    final fixture = await signedFiles(
        {entry: 'ok', '/viewer/v1/private.js': 'private response'});
    for (final error in ['network', 'http-403', 'unexpected-type', 'empty']) {
      final assets = ViewerAssets(local, entry, trust: fixture.trust,
          client: MockClient((req) async {
        if (req.url.path == ViewerAssets.manifestPath) return fixture.response;
        if (req.url.path == entry) {
          return http.Response('ok', 200,
              headers: {'content-type': 'text/html'});
        }
        return switch (error) {
          'network' => throw http.ClientException('private token', req.url),
          'http-403' => http.Response('private response', 403),
          'empty' => http.Response('', 200,
              headers: {'content-type': 'text/javascript'}),
          _ => http.Response('private body', 200,
              headers: {'content-type': 'private/header'}),
        };
      }));
      addTearDown(assets.close);
      expect(await assets.read(entry), isNotNull);
      expect(await assets.read('/viewer/v1/private.js'), isNull);
      expect(await assets.read('$entry?private'), isNull);
      expect(
          assets.debugSummary, 'filesLoaded=1 pending=0 firstFileError=$error');
    }
  });

  testWidgets('a pending file reaches its own 12s timeout', (tester) async {
    final response = Completer<http.Response>();
    final assets = ViewerAssets(local, entry,
        trust: const ViewerTrust(current: 'pending'),
        client: MockClient((_) => response.future));
    addTearDown(assets.close);
    final bytes = assets.read(entry);
    await tester.pump(const Duration(seconds: 11));
    expect(assets.debugSummary, 'filesLoaded=0 pending=1 firstFileError=none');
    await tester.pump(const Duration(seconds: 1));
    expect(await bytes, isNull);
    response.complete(
        http.Response('late', 200, headers: {'content-type': 'text/html'}));
    await tester.pump();
    expect(assets.debugSummary,
        'filesLoaded=0 pending=0 firstFileError=timeout-12s');
  });

  for (final stage in [
    'no-platform-view',
    'waiting-ready',
    'waiting-rendered',
    'rendered'
  ]) {
    testWidgets('3D startup reports $stage once', (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final creation = Completer<int>();
      late MethodChannel channel;
      messenger.setMockMethodCallHandler(SystemChannels.platform_views,
          (call) async {
        if (call.method != 'create') return null;
        channel = MethodChannel('dynamic-venue/${call.arguments['id']}');
        messenger.setMockMethodCallHandler(channel, (_) async => null);
        if (stage == 'no-platform-view') return creation.future;
        return 1;
      });
      Future<void> message(String body) async {
        await messenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(MethodCall('message', body)),
            (_) {});
        await tester.pump();
      }

      final log = <String>[];
      final original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null && message.startsWith('[Journey]')) {
          log.add(message);
        }
      };
      try {
        await tester.pumpWidget(MaterialApp(
            home: DynamicVenue(
                map: hall(),
                selected: const {},
                held: const {},
                onToggle: (_) {},
                fallback: const Text('2D'))));
        await tester.pump();
        if (stage == 'waiting-rendered' || stage == 'rendered') {
          await message('{"type":"ready","version":1}');
        }
        if (stage == 'rendered') {
          await message('{"type":"rendered"}');
          await message('{"type":"rendered"}');
        }
        await tester.pump(const Duration(seconds: 22));
        creation.complete(1);
        await tester.pump();
      } finally {
        debugPrint = original;
      }
      expect(
          find.text('2D'), stage == 'rendered' ? findsNothing : findsOneWidget);
      expect(
          log.single,
          contains(
              stage == 'rendered' ? 'Live 3D shown' : 'startup timeout 22s'));
      expect(log.single, contains('event=2 stage=$stage startupMs='));
      expect(
          log.single,
          endsWith(stage == 'no-platform-view'
              ? 'files=not-started'
              : 'filesLoaded=0 pending=0 firstFileError=none'));
    });
  }

  test(
      'selection and inventory update in place, preserving holds and new visual types',
      () {
    final session = VenueSession();
    final layout = jsonDecode(session.update(hall(), {2}, {2}));
    expect(layout['type'], 'layout');
    expect(layout['available'], [1, 2]);
    expect(layout['selected'], [2]);
    expect(layout['layout']['venueStyle'], 'NIGHT-SILVER');
    expect(layout['layout']['layoutObjects'][0]['shape'], 'ARCH');
    expect(layout['layout']['layoutObjects'][0]['viewerData']['height'], 7);
    expect(layout['layout']['seats'][0]['seatId'], 1);
    expect(layout['layout']['seats'][0].containsKey('price'), isFalse);
    final state = jsonDecode(session.update(hall(status: 'BOOKED'), {}, {2}));
    expect(state, {
      'type': 'state',
      'selected': [],
      'available': [2]
    });
    expect(jsonDecode(session.update(hall(x: 6), {}, {}))['type'], 'layout');
  });
  test('messages can only refer to current seats by integral ID', () {
    final session = VenueSession();
    final map = hall();
    session.update(map, {}, {});
    expect(session.requestedSeat({'type': 'toggleSeat', 'seatId': 1}),
        same(map.seats.first));
    for (final id in [null, 0, -1, 999, '1', 1.0]) {
      expect(
          session.requestedSeat({'type': 'toggleSeat', 'seatId': id}), isNull);
    }
    expect(
        session.requestedSeat({'type': 'toggleSeat', 'seatId': 1, 'price': 1}),
        isNull);
    expect(session.requestedSeat({'type': 'payment', 'seatId': 1}), isNull);
  });

  test('mixed halls send only GA quantities and preserve the seat protocol',
      () {
    final session = VenueSession();
    final map = hall();
    map.sections.add(VenueSection.fromJson(
        {'id': 4, 'name': 'Standing', 'bookingMode': 'GENERAL_ADMISSION'}));
    final layout = jsonDecode(
        session.update(map, {1}, {}, gaQuantities: {1: 9, 3: 2, 100: 3}));
    expect(layout['type'], 'layout');
    expect(layout['selected'], [1]);
    expect(layout['available'], [1]);
    expect(layout['admissions'], {'section:3': 2, 'section:4': 0});
    expect(jsonDecode(session.update(map, {}, {}, gaQuantities: {4: 1})), {
      'type': 'state',
      'selected': [],
      'available': [1],
      'admissions': {'section:3': 0, 'section:4': 1}
    });
    expect(
        jsonDecode(session.update(map, {}, {})), isNot(contains('admissions')));
    final seated = hall()..sections.removeWhere((s) => s.isGeneralAdmission);
    expect(jsonDecode(session.update(seated, {}, {}, gaQuantities: {3: 1})),
        isNot(contains('admissions')));
  });

  test('admission availability refreshes without rebuilding the map', () {
    final session = VenueSession();
    final map = hall();
    dynamic update(int stock) => jsonDecode(session.update(map, {}, {},
        gaQuantities: {}, admissionStock: {3: stock, 1: 0}));
    expect(update(0)['unavailableAdmissions'], ['section:3']);
    final refreshed = update(2);
    expect(refreshed['type'], 'state');
    expect(refreshed['unavailableAdmissions'], isEmpty);
  });

  test('viewer requests can only identify a current GA section', () {
    final session = VenueSession();
    final map = hall();
    Map<String, dynamic> request(Object? id) =>
        {'type': 'chooseAdmission', 'sectionId': id};
    expect(session.requestedSection(request(3)), isNull);
    session.update(map, {}, {}, gaQuantities: {});
    expect(session.requestedSection(request(3)), same(map.sections.last));
    for (final id in [null, 0, -2, 1, 999, '3', 3.0]) {
      expect(session.requestedSection(request(id)), isNull);
    }
    expect(session.requestedSection({...request(3), 'quantity': 2}), isNull);
    expect(session.requestedSection({'type': 'toggleSeat', 'sectionId': 3}),
        isNull);
    session.update(SeatMap.fromJson({'eventId': 3}), {}, {});
    expect(session.requestedSection(request(3)), isNull);
  });

  testWidgets('seatless viewer opens the Flutter picker only while visible',
      (t) async {
    final map = hall()..seats.clear();
    map.sections.removeWhere((s) => !s.isGeneralAdmission);
    final sent = <Map<String, dynamic>>[];
    final taps = <int>[];
    final quantities = <int, int>{};
    final messenger = t.binding.defaultBinaryMessenger;
    late MethodChannel channel;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views,
        (call) async {
      if (call.method != 'create') return null;
      channel = MethodChannel('dynamic-venue/${call.arguments['id']}');
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'send') {
          sent.add(
              jsonDecode(call.arguments as String) as Map<String, dynamic>);
        }
        return null;
      });
      return 1;
    });

    Future<void> message(String body) async {
      await messenger.handlePlatformMessage(channel.name,
          channel.codec.encodeMethodCall(MethodCall('message', body)), (_) {});
      await t.pump();
    }

    var enabled = true;
    late StateSetter refresh;
    await t.pumpWidget(MaterialApp(home: StatefulBuilder(builder: (_, set) {
      refresh = set;
      return DynamicVenue(
          map: map,
          selected: const {},
          held: const {},
          onToggle: (_) => fail('No seat IDs belong to this venue'),
          gaQuantities: quantities,
          onSectionTap: enabled ? (s) => taps.add(s.id) : null,
          fallback: const Text('2D'));
    })));
    await t.pump();
    const tap = '{"type":"chooseAdmission","sectionId":3}';
    await message('{"type":"ready","version":1}');
    expect(sent.single['type'], 'layout');
    expect(sent.single['admissions'], {'section:3': 0});
    await message(tap);
    expect(taps, isEmpty);
    await message('{"type":"rendered"}');
    await message(tap);
    expect(taps, [3]);
    refresh(() => quantities[3] = 2);
    await t.pump();
    expect(sent.last, {
      'type': 'state',
      'selected': [],
      'available': [],
      'admissions': {'section:3': 2}
    });
    refresh(() {});
    await t.pump();
    expect(sent, hasLength(2));

    final context = t.element(find.byType(DynamicVenue));
    unawaited(showDialog<void>(
        context: context, builder: (_) => const AlertDialog()));
    await t.pumpAndSettle();
    await message(tap);
    expect(taps, [3]);
    Navigator.of(context).pop();
    await t.pumpAndSettle();
    refresh(() => enabled = false);
    await t.pump();
    expect(sent.last, isNot(contains('admissions')));
    await message(tap);
    expect(taps, [3]);
  });
}
