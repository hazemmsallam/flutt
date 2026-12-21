import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ticketing_mobile/src/api/api_client.dart';
import 'package:ticketing_mobile/src/config.dart';

void main() {
  test(
      'demo journey reads inventory only and simulates holds, payment and tickets',
      () async {
    final api = ApiClient(client: MockClient((r) async {
      expect(r.method, 'GET');
      expect(r.url.path, '/api/events/2/seats');
      return http.Response(
          jsonEncode({
            'eventId': 2,
            'maxTicketsPerBooking': 2,
            'sections': [
              {
                'id': 1,
                'name': 'A',
                'available': 3,
                'price': 10,
                'serviceFeePerTicket': 1
              },
              {
                'id': 2,
                'name': 'GA',
                'bookingMode': 'GENERAL_ADMISSION',
                'available': 1,
                'serviceFeePerTicket': 0,
                'price': 4
              }
            ],
            'seats': [
              for (int i = 1; i <= 3; i++)
                {
                  'seatId': i,
                  'sectionId': 1,
                  'label': 'A-$i',
                  'status': 'AVAILABLE'
                }
            ]
          }),
          200);
    }));
    addTearDown(api.close);
    await api.seatMap(2);
    final b = await api.createBooking(2, [], seatedSections: {1: 2});
    expect(b.totalAmount, 22);
    expect(b.seats.length, 2);
    await expectLater(
        api.changeItems(b.id, [1, 2, 3], {}), throwsA(isA<ApiException>()));
    final edited = await api.changeItems(b.id, [3], {2: 1});
    expect(edited.totalAmount, 15);
    expect(edited.expiresAt, b.expiresAt);
    expect((await api.pay(b.id)).success, isTrue);
    final done = await api.getBooking(b.id);
    expect(done.isConfirmed, isTrue);
    expect(done.tickets.length, 2);
    expect(done.tickets.first.number, startsWith('DEMO-'));
    expect((await api.seatMap(2)).seats.last.selectable, isFalse);
    await expectLater(api.createBooking(2, [3]), throwsA(isA<ApiException>()));
    final next = await api.createBooking(2, [1]);
    await api.cancel(next.id);
    expect((await api.seatMap(2)).seats.first.selectable, isTrue);
    expect((await api.myBookings()).length, 2);
  }, skip: !Config.demo);
}
