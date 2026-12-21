import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ticketing_mobile/src/api/api_client.dart';

void main() {
  test('booking operations forward server failures without local results',
      () async {
    final requests = <String>[];
    final api = ApiClient(client: MockClient((request) async {
      requests.add('${request.method} ${request.url.path}');
      return http.Response('{"message":"Booking service unavailable"}', 503);
    }));
    addTearDown(api.close);

    final rejected =
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 503));
    await expectLater(api.createBooking(2, [17]), rejected);
    await expectLater(api.changeItems(7, [18], {}), rejected);
    await expectLater(api.pay(7), rejected);
    await expectLater(api.getBooking(7), rejected);
    await expectLater(api.myBookings(), rejected);
    await expectLater(api.cancel(7), rejected);
    expect(requests, [
      'POST /api/bookings',
      'PUT /api/bookings/7/items',
      'POST /api/bookings/7/payment',
      'GET /api/bookings/7',
      'GET /api/bookings',
      'DELETE /api/bookings/7',
    ]);
  });

  for (final code in [200, 501]) {
    test('HTML response $code raises a readable API error', () async {
      final api = ApiClient(
          client:
              MockClient((_) async => http.Response('<!DOCTYPE HTML>', code)));
      addTearDown(api.close);
      await expectLater(
          api.availableEvents(),
          throwsA(
              isA<ApiException>().having((e) => e.statusCode, 'status', code)));
    });
  }
  test('preview denial preserves the server message', () async {
    final api = ApiClient(
        client: MockClient(
            (_) async => http.Response('{"message":"Preview only"}', 403)));
    addTearDown(api.close);
    await expectLater(
        api.availableEvents(),
        throwsA(isA<ApiException>()
            .having((e) => e.message, 'message', 'Preview only')));
  });
}
