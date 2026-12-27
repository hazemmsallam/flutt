import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ticketing_mobile/src/api/api_client.dart';
import 'package:ticketing_mobile/src/models/event_summary.dart';
import 'package:ticketing_mobile/src/screens/event_detail_screen.dart';

void main() {
  const pin = 'https://maps.app.goo.gl/TestingOnly';
  const address = 'شارع المدينة الرياضية، عمّان';
  EventSummary event({String? link, String? label}) => EventSummary.fromJson({
        'id': 7,
        'name': 'Match',
        'hallName': 'Stadium',
        'tagline': 'Hidden subtitle',
        'hallAddress': label,
        'googleMapsUrl': link,
        'status': 'PUBLISHED',
      });

  test('legacy addresses use encoded search and never an untrusted link', () {
    for (final link in [
      null,
      'https://google.com.evil.com/maps',
      'javascript:alert(1)'
    ]) {
      final uri = event(label: address, link: link).mapsUri!;
      expect(uri.host, 'www.google.com');
      expect(uri.queryParameters['query'], address);
    }
    expect(event().mapsUri, isNull);
    expect(event().locationLabel, isNot('Stadium'));
    expect(event(link: 'https://www.google.com/maps/place/Amman').mapsUri?.path,
        '/maps/place/Amman');
  });

  testWidgets(
      'event uses the pin for both buttons, shares it and keeps the poster free of text',
      (tester) async {
    SharedPreferences.setMockInitialValues({'customerRef': 'trial'});
    final api = ApiClient(client: MockClient((req) async {
      final path = req.url.path;
      final Object result = path == '/api/bookings'
          ? []
          : path.endsWith('seats')
              ? {
                  'eventId': 7,
                  'maxTicketsPerBooking': 4,
                  'sections': [],
                  'seats': null
                }
              : {'pricing': []};
      return http.Response(jsonEncode(result), 200);
    }));
    addTearDown(api.close);
    final messenger = tester.binding.defaultBinaryMessenger;
    const share = MethodChannel('dev.fluttercommunity.plus/share');
    const maps = MethodChannel('plugins.flutter.io/url_launcher');
    final opened = <String>[];
    String? shared;
    messenger.setMockMethodCallHandler(share, (call) async {
      shared = call.arguments['text'];
      return 'chosen';
    });
    messenger.setMockMethodCallHandler(maps, (call) async {
      opened.add(call.arguments['url']);
      return true;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(share, null);
      messenger.setMockMethodCallHandler(maps, null);
    });
    await tester.pumpWidget(MaterialApp(
        home: EventDetailScreen(
            api: api, event: event(label: address, link: pin))));
    await tester.pumpAndSettle();
    expect(find.text('Match'), findsOneWidget);
    expect(find.text('MATCH'), findsNothing);
    expect(find.text('HIDDEN SUBTITLE'), findsNothing);
    expect(find.text('Stadium'), findsNothing);
    await tester.tap(find.byTooltip('Share event'));
    await tester.pumpAndSettle();
    expect(shared, contains('Match'));
    expect(shared, contains(address));
    expect(shared, contains(pin));
    await tester.tap(find.byTooltip('Open in Google Maps'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(address));
    await tester.pumpAndSettle();
    expect(opened, [pin, pin]);
  });
}
