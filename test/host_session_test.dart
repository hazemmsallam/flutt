import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ticketing_mobile/src/api/api_client.dart';
import 'package:ticketing_mobile/ticketing_mobile.dart' as ticketing;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'customerRef': 'standalone-id'});
  });

  test('each booking call reads the current host token across screens',
      () async {
    var reads = 0;
    await ticketing.Config.init(getToken: () async {
      reads++;
      return reads.isOdd ? 'session-$reads' : ' bearer  session-$reads ';
    });
    expect(reads, 0);

    final paths = <String>[];
    ApiClient screen() {
      final api = ApiClient(client: MockClient((req) async {
        paths.add('${req.method} ${req.url.path}');
        expect(req.headers['Authorization'], 'Bearer session-${paths.length}');
        expect(req.headers.keys.map((key) => key.toLowerCase()),
            unorderedEquals(['authorization', 'content-type']));
        expect(req.body, isNot(contains('session-')));
        if (req.method == 'GET' && req.url.path == '/api/bookings') {
          return http.Response('[]', 200);
        }
        if (req.url.path.endsWith('/payment')) {
          return http.Response('{"success":true}', 200);
        }
        return http.Response('{"id":42}', 200);
      }));
      addTearDown(api.close);
      return api;
    }

    final map = screen();
    final checkout = screen();
    await map.createBooking(7, [103]);
    await map.changeItems(42, [104], {});
    await checkout.pay(42);
    await checkout.getBooking(42);
    await screen().myBookings();
    await screen().cancel(43);
    expect(reads, 6);
    expect(paths, [
      'POST /api/bookings',
      'PUT /api/bookings/42/items',
      'POST /api/bookings/42/payment',
      'GET /api/bookings/42',
      'GET /api/bookings',
      'DELETE /api/bookings/43',
    ]);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('customerRef'), 'standalone-id');
    expect(prefs.getKeys(), {'customerRef'});
  });

  test('public event requests do not use the host session', () async {
    var reads = 0;
    await ticketing.Config.init(getToken: () async {
      reads++;
      return 'host-value';
    });
    final api = ApiClient(client: MockClient((req) async {
      expect(req.headers['Authorization'], isNull);
      return http.Response(
          switch (req.url.path) {
            '/api/events/available' => '[]',
            '/api/events/7' => '{}',
            '/api/events/7/seats' => '{"eventId":7}',
            _ => throw StateError('Unexpected event route'),
          },
          200);
    }));
    addTearDown(api.close);
    await api.availableEvents();
    await api.eventDetail(7);
    await api.seatMap(7);
    expect(reads, 0);
  });

  test('a signed-out host never reuses the previous user or standalone bearer',
      () async {
    String? token;
    await ticketing.Config.init(getToken: () async => token);
    final headers = <String?>[];
    final api = ApiClient(client: MockClient((request) async {
      headers.add(request.headers['Authorization']);
      return http.Response('[]', 200);
    }));
    addTearDown(api.close);
    for (final value in <String?>['first', null, '  ', 'Bearer ', 'second']) {
      token = value;
      await api.myBookings();
    }
    expect(headers, ['Bearer first', null, null, null, 'Bearer second']);
  });

  test('a failed token lookup cannot leak details or change ownership',
      () async {
    await ticketing.Config.init(
        getToken: () async => throw StateError('sensitive'));
    var sent = false;
    final api = ApiClient(client: MockClient((req) async {
      sent = true;
      return http.Response('[]', 200);
    }));
    addTearDown(api.close);
    await expectLater(
        api.myBookings(),
        throwsA(isA<StateError>().having((e) => e.message, 'reason',
            'Could not read the booking session.')));
    expect(sent, isFalse);
  });
}
