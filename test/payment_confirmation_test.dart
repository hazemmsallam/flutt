import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketing_mobile/src/models/booking.dart';
import 'package:ticketing_mobile/src/screens/payment_confirmation_screen.dart';

void main() {
  test('missing and blank barcode values use the legacy ticket number', () {
    for (final value in [null, '', '   ']) {
      final ticket = AdmissionTicket.fromJson(
          {'ticketNumber': 'TK-901', 'barcode': value});
      expect(ticket.barcodePayload, 'TK-901');
    }
  });

  testWidgets('ticket prints the ID and encodes the exact external barcode',
      (tester) async {
    final payload = '0004 A-b/9'.padRight(47, 'x') + ' ';
    final booking = Booking.fromJson({
      'id': 72,
      'eventName': 'Live Concert',
      'status': 'CONFIRMED',
      'quantity': 1,
      'tickets': [
        {'ticketNumber': 'TK-901', 'barcode': payload, 'sectionName': 'Floor'},
      ],
    });
    await tester.pumpWidget(MaterialApp(
      home: PaymentConfirmationScreen(booking: booking),
    ));
    await tester.tap(find.text('#TK-901'));
    await tester.pumpAndSettle();
    expect(find.text('Ticket ID'), findsOneWidget);
    expect(find.text('#TK-901'), findsOneWidget);
    expect(find.text(payload), findsNothing);
    expect(tester.widget<BarcodeWidget>(find.byType(BarcodeWidget)).data,
        payload.codeUnits);
  });

  testWidgets('confirmation shows issued seat and general admission tickets',
      (tester) async {
    final booking = Booking.fromJson({
      'id': 42,
      'eventName': 'Live Concert',
      'status': 'CONFIRMED',
      'quantity': 2,
      'tickets': [
        {
          'ticketNumber': 'TK-42-1',
          'seatLabel': 'A13',
          'sectionName': 'Prime 1'
        },
        {'ticketNumber': 'TK-42-2', 'sectionName': 'Standing'},
      ],
    });
    await tester.pumpWidget(MaterialApp(
      home: PaymentConfirmationScreen(booking: booking),
    ));
    expect(find.text('A13 - #TK-42-1'), findsOneWidget);
    expect(find.text('Prime 1'), findsOneWidget);
    expect(find.text('#TK-42-2'), findsOneWidget);
    expect(find.text('Standing'), findsOneWidget);
    await tester.tap(find.text('A13 - #TK-42-1'));
    await tester.pumpAndSettle();
    expect(find.text('Live Concert'), findsOneWidget);
    expect(find.text('Prime 1 - A13'), findsNWidgets(2));
    expect(find.text('#TK-42-1'), findsOneWidget);
    expect(tester.widget<BarcodeWidget>(find.byType(BarcodeWidget)).data,
        'TK-42-1'.codeUnits);
    await tester.scrollUntilVisible(find.text('Share'), 180);
    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
  });
}
