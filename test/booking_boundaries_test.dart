import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketing_mobile/src/screens/payment_methods_screen.dart';
import 'package:ticketing_mobile/src/api/booking_gateway.dart';
import 'package:ticketing_mobile/src/booking/booking_selection.dart';
import 'package:ticketing_mobile/src/booking/checkout_session.dart';
import 'package:ticketing_mobile/src/booking/hold_coordinator.dart';
import 'package:ticketing_mobile/src/booking/selection_policy.dart';
import 'package:ticketing_mobile/src/models/booking.dart';
import 'package:ticketing_mobile/src/models/seat_map.dart';
import 'package:ticketing_mobile/src/widgets/dynamic_venue.dart';

SeatMap plan({int available = 4}) => SeatMap.fromJson({
      'eventId': 10,
      'maxTicketsPerBooking': 8,
      'sections': [
        {'id': 1, 'price': 20},
        {'id': 2},
        {
          'id': 3,
          'bookingMode': 'GENERAL_ADMISSION',
          'price': 10,
          'capacity': 6,
          'available': available
        },
      ],
      'seats': [
        {'seatId': 1, 'sectionId': 1, 'status': 'AVAILABLE'},
        {'seatId': 2, 'sectionId': 2, 'status': 'AVAILABLE'},
        {'seatId': 3, 'sectionId': 1, 'status': 'RESERVED'},
      ]
    });

class PaymentProbe implements CheckoutGateway {
  int charges = 0, reads = 0;
  @override
  Future<PaymentResult> pay(int id) async {
    charges++;
    return PaymentResult(success: true, status: 'SUCCESS', message: null);
  }

  @override
  Future<Booking> getBooking(int id) async {
    reads++;
    if (reads == 1) throw StateError('offline');
    return Booking.fromJson({'id': id, 'status': 'CONFIRMED'});
  }
}

class HoldProbe implements HoldGateway {
  final updates = <List<int>?>[];
  @override
  Future<Booking> createBooking(int eventId, List<int> seatIds,
          {Map<int, int> seatedSections = const {},
          List<int> tableIds = const [],
          Map<int, int> generalAdmission = const {}}) async =>
      throw StateError('Must reuse existing hold');
  @override
  Future<Booking> changeItems(
      int id, List<int> seatIds, Map<int, int> generalAdmission,
      {List<int>? tableIds}) async {
    updates.add(tableIds);
    return Booking.fromJson({'id': id});
  }
}

void main() {
  testWidgets(
      'checkout retries only the ticket GET through the injected gateway',
      (tester) async {
    final gateway = PaymentProbe();
    final booking = Booking.fromJson({
      'id': 42,
      'quantity': 1,
      'status': 'PENDING_PAYMENT',
      'expiresAt':
          DateTime.now().add(const Duration(minutes: 15)).toIso8601String()
    });
    await tester.pumpWidget(MaterialApp(
        home: PaymentMethodsScreen(booking: booking, api: gateway)));
    await tester.tap(find.text('Credit Card'));
    await tester.pumpAndSettle();
    expect(find.text('Payment succeeded. Try loading your tickets again.'),
        findsOneWidget);
    // Wait for the retry message to clear the bottom of the viewport.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Load tickets'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load tickets'));
    await tester.pumpAndSettle();
    expect(gateway.charges, 1);
    expect(gateway.reads, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
      'signed and native plans apply the same eligibility to unpriced and held seats',
      () {
    final map = plan();
    for (final held in [
      <int>{},
      {2, 3}
    ]) {
      final available = map.seats
          .where((s) => SelectionPolicy.seat(s, map, held))
          .map((s) => s.id)
          .toList();
      expect(available, held.isEmpty ? [1] : [1, 2, 3]);
      expect(jsonDecode(VenueSession().update(map, {}, held))['available'],
          available);
    }
  });

  test('only a snapshot taken after a hold adds the guests back', () {
    final draft = BookingSelection(plan(),
        initial: Booking.fromJson({
          'id': 4,
          'generalAdmission': [
            {'sectionId': 3, 'quantity': 2}
          ]
        }));
    expect(draft.admissionStock[3], 4);
    draft.refresh(plan());
    expect(draft.admissionStock[3], 6);
    draft.admissions[3] = 5;
    draft.refresh(plan(available: 0));
    expect(draft.admissions[3], 2);
    expect(draft.changed, isFalse);
  });

  test(
      'unchanged holds are reused, an empty list releases tables, null leaves them alone',
      () async {
    final probe = HoldProbe();
    final holds = HoldCoordinator(probe);
    for (final tables in [false, true]) {
      final booking = Booking.fromJson({
        'id': 42,
        if (tables)
          'tables': [
            {
              'tableId': 7,
              'sectionId': 1,
              'guestCapacity': 3,
              'ticketMode': 'PER_TABLE'
            }
          ]
      });
      final draft = BookingSelection(plan(), initial: booking);
      expect(await holds.save(10, draft), same(booking));
      draft.tableIds.clear();
      draft.selected.add(1);
      await holds.save(10, draft);
    }
    expect(probe.updates, [null, <int>[]]);
  });

  test(
      'concurrent authorization and retry after failed ticket read charge once',
      () async {
    final probe = PaymentProbe();
    final session = CheckoutSession(5, probe);
    await Future.wait([session.authorize(), session.authorize()]);
    await expectLater(session.loadTickets(), throwsStateError);
    expect(await session.authorize(), isNull);
    expect((await session.loadTickets()).isConfirmed, isTrue);
    expect(probe.charges, 1);
    expect(probe.reads, 2);
  });
}
