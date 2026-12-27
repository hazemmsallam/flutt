import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ticketing_mobile/src/api/api_client.dart';
import 'package:ticketing_mobile/src/config.dart';
import 'package:ticketing_mobile/src/models/event_summary.dart';
import 'package:ticketing_mobile/src/screens/event_detail_screen.dart';
import 'package:ticketing_mobile/src/screens/events_screen.dart';

void main() {
  test('external posters retain the original origin, path and signed query', () {
    const url = 'https://cdn.example.org/uploads/p%2F1.webp?sig=A%2BB%3D&v=2';
    expect(resolveEventImage(' $url '), url);
    expect(resolveEventImage('//example.org/p.jpg'),
        '${Uri.parse(Config.baseUrl).scheme}://example.org/p.jpg');
  });

  test('relative and loopback uploads follow the API used by the phone', () {
    const path = '/uploads/poster.jpg?size=full';
    final expected = Uri.parse(Config.baseUrl).resolve(path).toString();
    for (final host in ['', 'localhost', '127.0.0.1', '[::1]', '10.0.2.2']) {
      expect(resolveEventImage(host.isEmpty ? path : 'http://$host:8082$path'),
          expected);
    }
  });

  for (final sample in [
    (
      data: <String, dynamic>{'imageUrl': '/portrait.jpg'},
      expected: '/portrait.jpg',
      width: 1199,
      height: 1312
    ),
    (
      data: <String, dynamic>{'imageUrl': '/wide.jpg'},
      expected: '/wide.jpg',
      width: 960,
      height: 540
    ),
    (data: <String, dynamic>{}, expected: '/old.jpg', width: 337, height: 372),
    (
      data: <String, dynamic>{'imageUrl': null},
      expected: '',
      width: 0,
      height: 0
    ),
  ]) {
    testWidgets(
        'event details poster uses current metadata and intrinsic ratio ${sample.data}',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 3120);
      tester.view.devicePixelRatio = 3.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({'customerRef': 'trial'});
      int detailRequests = 0;
      final api = ApiClient(client: MockClient((req) async {
        final p = req.url.path;
        if (p == '/api/events/6') detailRequests++;
        final Object body = p == '/api/bookings'
            ? []
            : p.endsWith('seats')
                ? {
                    'eventId': 6,
                    'maxTicketsPerBooking': 4,
                    'sections': [],
                    'seats': null
                  }
                : sample.data;
        return http.Response(jsonEncode(body), 200);
      }));
      addTearDown(api.close);
      final event = EventSummary.fromJson({
        'id': 6,
        'name': 'Match',
        'hallName': 'Stadium',
        'imageUrl': '/old.jpg',
        'status': 'PUBLISHED'
      });
      for (final url in {
        '/old.jpg',
        if (sample.expected.isNotEmpty) sample.expected
      }) {
        final key = NetworkImage(resolveEventImage(url));
        final image = await tester.runAsync(() => createTestImage(
            width: url == '/old.jpg' ? 337 : sample.width,
            height: url == '/old.jpg' ? 372 : sample.height));
        imageCache.putIfAbsent(
            key,
            () => OneFrameImageStreamCompleter(
                SynchronousFuture(ImageInfo(image: image!))));
        addTearDown(() => imageCache.evict(key));
      }
      await tester.pumpWidget(
          MaterialApp(home: EventDetailScreen(event: event, api: api)));
      await tester.pumpAndSettle();
      expect(detailRequests, 1);
      final poster = find.byType(EventPoster);
      expect(tester.widget<EventPoster>(poster).imageUrl, sample.expected);
      if (sample.expected.isNotEmpty) {
        final size = tester
            .getSize(find.descendant(of: poster, matching: find.byType(Image)));
        expect(size.width, closeTo(1440 / 3.5, 0.01));
        expect(size.height,
            closeTo(size.width * sample.height / sample.width, 0.01));
      }
    });
  }
}
