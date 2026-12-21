import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ticketing_mobile/src/api/api_client.dart';
import 'package:ticketing_mobile/src/config.dart';
import 'package:ticketing_mobile/src/diagnostics/diagnostics_log.dart';
import 'package:ticketing_mobile/src/models/booking.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> messages;

  setUp(() {
    messages = [];
    final previous = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) messages.add(message);
    };
    addTearDown(() => debugPrint = previous);
  });

  test('test bookings use the device reference without a build key', () async {
    const device = 'mobile-1700000000000-1234abcd';
    SharedPreferences.setMockInitialValues({'customerRef': device});
    await Config.init();
    final api = ApiClient(client: MockClient((request) async {
      expect(request.headers['Authorization'], 'Bearer $device');
      expect(request.headers.containsKey('X-Ticket-Build'), isFalse);
      expect(request.method, 'POST');
      expect(request.url.path, '/api/bookings');
      expect(jsonDecode(request.body)['seatIds'], [17]);
      return http.Response(
          jsonEncode({
            'id': 7,
            'status': 'PENDING_PAYMENT',
            'quantity': 1,
            'totalAmount': 65,
            'paymentRef': 'secret-ref',
            'tickets': [
              {'ticketNumber': 'secret-number', 'barcode': 'secret-barcode'}
            ],
          }),
          201);
    }));
    addTearDown(api.close);
    final booking = await DiagnosticsLog.step(
        'Reserve event=1', () => api.createBooking(1, [17]));
    expect(booking.id, 7);
    expect(messages, [
      '[Journey] Reserve event=1 started',
      '[Journey] Reserve event=1 completed booking=7 status=PENDING_PAYMENT quantity=1 amount=65.0 issued=1',
    ]);
  }, skip: Config.demo);

  test('payment and errors preserve the result without printing payloads',
      () async {
    final payment = PaymentResult(
        success: false, status: 'secret-status', message: 'secret-details');
    expect(await DiagnosticsLog.step('Payment', () async => payment),
        same(payment));
    final error = ApiException(403, 'secret-message');
    await expectLater(
        DiagnosticsLog.step<void>('Reserve', () async => throw error),
        throwsA(same(error)));
    expect(messages, [
      '[Journey] Payment started',
      '[Journey] Payment completed accepted=false',
      '[Journey] Reserve started',
      '[Journey] Reserve failed HTTP 403',
    ]);
  });

  test('background seat requests are silent', () async {
    final api = ApiClient(
        client: MockClient(
            (_) async => http.Response('{"eventId":1,"seats":[]}', 200)));
    addTearDown(api.close);
    await api.seatMap(1);
    await api.seatMap(1);
    expect(messages, isEmpty);
  }, skip: Config.demo);
}
