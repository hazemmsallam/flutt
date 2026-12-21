import 'dart:convert';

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
    final paths = <String>[];
    final assets = ViewerAssets(local, entry, client: MockClient((req) async {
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
}
