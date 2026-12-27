import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ticketing_mobile/src/api/api_client.dart';
import 'package:ticketing_mobile/src/screens/events_screen.dart';
import 'package:ticketing_mobile/src/widgets/youtube_video.dart';

void main() {
  testWidgets('Only the stadium screen passes touches to the map',
      (tester) async {
    const channel = MethodChannel('ticketing/youtube');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var taps = 0;
    for (final board in [true, false]) {
      await tester.pumpWidget(MaterialApp(
          home: Stack(fit: StackFit.expand, children: [
        GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => taps++),
        YouTubePlayer(videoId: '12345678901', stadiumScreen: board),
      ])));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(find.byType(YouTubePlayer)));
      await tester.pump();
      expect(taps, 1);
    }
  });

  for (final width in [411.0, 320.0]) {
    testWidgets(
        'Event category sits beside the title below the poster at $width',
        (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({'customerRef': 'trial'});
      final name = width > 400
          ? 'Jordan Vs France'
          : 'A long title with many more words to fit the card';
      final category = width > 400 ? 'Sports' : 'International championships';
      final api = ApiClient(
          client: MockClient((req) async => http.Response(
              jsonEncode(req.url.path.endsWith('/available')
                  ? [
                      {
                        'id': 6,
                        'name': name,
                        'category': category,
                        'status': 'PUBLISHED'
                      }
                    ]
                  : []),
              200)));
      addTearDown(api.close);
      await tester.pumpWidget(MaterialApp(home: EventsScreen(api: api)));
      await tester.pumpAndSettle();
      final poster = tester.getRect(find.byType(EventPoster));
      final title = tester.getRect(find.text(name));
      final badge = tester.getRect(find.text(category).last);
      expect(badge.top, greaterThan(poster.bottom));
      expect(badge.left, greaterThan(title.right));
      expect(badge.center.dy, inInclusiveRange(title.top, title.bottom));
      expect(badge.right, lessThan(poster.right));
      expect(tester.takeException(), isNull);
    });
  }
}
