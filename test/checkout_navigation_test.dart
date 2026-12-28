import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketing_mobile/src/models/booking.dart';
import 'package:ticketing_mobile/src/screens/events_screen.dart';
import 'package:ticketing_mobile/src/screens/bookings_screen.dart';
import 'package:ticketing_mobile/src/screens/payment_confirmation_screen.dart';
import 'package:ticketing_mobile/src/theme/app_theme.dart';
import 'ticket_plan_test.dart' show FakeApi;

class _CheckoutApi extends FakeApi {
  int payments = 0, closed = 0;
  @override
  Future<PaymentResult> pay(int id) async {
    expect(closed, 0);
    status = 'CONFIRMED';
    payments++;
    return PaymentResult.fromJson({'success': true});
  }

  @override
  Booking result() {
    expect(closed, 0);
    if (status != 'CONFIRMED') return super.result();
    return Booking.fromJson({
      'id': 42,
      'eventId': 1,
      'eventName': 'Live',
      'status': 'CONFIRMED',
      'quantity': 1,
      'tickets': [
        {'ticketNumber': 'T1', 'seatLabel': 'S0', 'sectionName': 'VIP'}
      ]
    });
  }

  @override
  void close() {
    closed++;
    super.close();
  }
}

void main() {
  for (final viaHistory in [true, false]) {
    testWidgets(
        'embedded checkout returns to My Tickets, preserving owner (via history $viaHistory)',
        (t) async {
      t.view.physicalSize = const Size(400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = _CheckoutApi();
      addTearDown(api.close);
      if (viaHistory) api.ids = [1];
      Future<void> press(Finder f) async {
        expect(f, findsOneWidget);
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () => Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                              builder: (_) => EventsScreen(api: api))),
                      child: const Text('Open'))))));
      await press(find.text('Open'));
      await t.drag(find.byType(CustomScrollView), const Offset(0, 360));
      await t.pumpAndSettle();
      if (viaHistory) {
        await press(find.byTooltip('My tickets'));
        await press(find.text('Live'));
        await press(find.text('Proceed to Payment'));
      } else {
        await press(find.text('Live'));
        await press(find.byTooltip('Add VIP'));
        await press(find.text('Continue'));
        await press(find.text('Continue'));
      }
      await press(find.text('Credit Card'));
      expect(find.byType(PaymentConfirmationScreen), findsOneWidget);
      await press(find.text('My Tickets'));
      expect(find.byType(BookingsScreen), findsOneWidget);
      expect(find.text('1 Seat'), findsOneWidget);
      expect(api.payments, 1);
      expect(api.closed, 0);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(EventsScreen), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Open'), findsOneWidget);
      expect(api.closed, 0);
    });
  }
}
