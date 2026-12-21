part of 'api_client.dart';

// Session-only inventory for the explicitly enabled demo build.
class _DemoBookings {
  final records = <int, Map<String, dynamic>>{};
  final events = <int, EventSummary>{};
  final maps = <int, Map<String, dynamic>>{};

  Map<String, dynamic> record(int id) {
    final r = records[id];
    if (r == null) throw ApiException(404, 'Demo booking not found.');
    final b = Booking.fromJson(r);
    if (b.isPending && !b.expiresAt!.isAfter(DateTime.now())) {
      r['status'] = 'EXPIRED';
    }
    return r;
  }

  Map<String, dynamic> pending(int id) {
    final r = record(id);
    if (!Booking.fromJson(r).isPending) {
      throw ApiException(409, 'This booking is no longer pending.');
    }
    return r;
  }

  SeatMap inventory(int eventId, {int? exclude}) {
    final data = maps[eventId];
    if (data == null) throw ApiException(409, 'Reopen the seating plan.');
    final occupied = <int, String>{};
    final counts = <int, int>{};
    void add(int? id, int n) {
      if (id != null) counts[id] = (counts[id] ?? 0) + n;
    }

    for (final id in records.keys) {
      final r = record(id);
      if (id == exclude || r['eventId'] != eventId) continue;
      final b = Booking.fromJson(r);
      if (!b.isPending && !b.isConfirmed) continue;
      for (final s in b.seats) {
        occupied[s.seatId!] = b.isConfirmed ? 'BOOKED' : 'RESERVED';
        add(s.sectionId, 1);
      }
      for (final g in b.generalAdmission) {
        add(g.sectionId, g.quantity);
      }
    }
    return SeatMap.fromJson({
      ...data,
      'seats': [
        for (final s in data['seats'] ?? [])
          <String, dynamic>{
            ...s,
            if (occupied.containsKey(s['seatId']))
              'status': occupied[s['seatId']]
          }
      ],
      'sections': [
        for (final s in data['sections'] ?? [])
          <String, dynamic>{
            ...s,
            'available': ((s['available'] ?? 0) - (counts[s['id']] ?? 0))
                .clamp(0, 2147483647) as int
          }
      ]
    });
  }

  Booking save(
      int eventId, List<int> ids, Map<int, int> assigned, Map<int, int> ga,
      {int? edit}) {
    final old = edit == null ? null : pending(edit);
    final map = inventory(eventId, exclude: edit);
    final event = events[eventId];
    final chosen = ids.toSet();
    final count = ids.length +
        [...assigned.values, ...ga.values].fold<int>(0, (a, b) => a + b);
    if (count < 1 ||
        count >
            (map.maxTicketsPerBooking ??
                map.sections
                    .fold<int>(map.seats.length, (n, s) => n + s.capacity)) ||
        chosen.length != ids.length) {
      throw ApiException(409, 'Check the ticket limit.');
    }
    for (final e in assigned.entries) {
      final pool = map.seats
          .where((s) =>
              s.sectionId == e.key && s.selectable && !chosen.contains(s.id))
          .toList();
      if (e.value < 1 || pool.length < e.value) {
        throw ApiException(409, 'Not enough seats.');
      }
      // Pick neighbours first, favouring seats at the same table or row.
      for (int i = 0; i < e.value; i++) {
        final last = map.seats
            .where((s) => s.sectionId == e.key && chosen.contains(s.id))
            .lastOrNull;
        if (last != null) {
          double distance(Seat s) =>
              (s.rowLabel == last.rowLabel ? 0.0 : 1e12) +
              (s.x - last.x) * (s.x - last.x) +
              (s.y - last.y) * (s.y - last.y);
          pool.sort((a, b) => distance(a).compareTo(distance(b)));
        }
        chosen.add(pool.removeAt(0).id);
      }
    }
    double total = 0, fee = 0;
    final seats = <Map<String, dynamic>>[],
        admissions = <Map<String, dynamic>>[];
    for (final s in map.seats.where((s) => chosen.contains(s.id))) {
      final section = map.sectionById(s.sectionId);
      if (!s.selectable || section?.isGeneralAdmission == true) {
        throw ApiException(409, 'Seat unavailable.');
      }
      final price = section?.price ?? s.price;
      total += price;
      fee += section?.serviceFeePerTicket ?? 0;
      seats.add({
        'seatId': s.id,
        'label': s.label,
        'sectionId': s.sectionId,
        'sectionName': section?.name ?? s.sectionName,
        'price': price,
        'currency': section?.currency ?? 'JOD'
      });
    }
    if (seats.length != chosen.length) {
      throw ApiException(409, 'Seat unavailable.');
    }
    for (final e in ga.entries) {
      final s = map.sectionById(e.key);
      if (s == null ||
          !s.isGeneralAdmission ||
          s.price == null ||
          e.value < 1 ||
          e.value > s.available) {
        throw ApiException(409, 'Admission unavailable.');
      }
      final amount = s.price! * e.value;
      total += amount;
      fee += s.serviceFeePerTicket * e.value;
      admissions.add({
        'sectionId': e.key,
        'sectionName': s.name,
        'quantity': e.value,
        'totalAmount': amount,
        'currency': s.currency ?? 'JOD'
      });
    }
    final id = edit ?? records.length + 1;
    final r = <String, dynamic>{
      'id': id,
      'eventId': eventId,
      'eventName': event?.name ?? map.hallName,
      'eventStartAt': event?.startAt?.toIso8601String(),
      'hallName': map.hallName,
      'eventImageUrl': event?.imageUrl,
      'quantity': count,
      'seats': seats,
      'generalAdmission': admissions,
      'status': 'PENDING_PAYMENT',
      'serviceFee': fee,
      'totalAmount': total + fee,
      'expiresAt': old?['expiresAt'] ??
          DateTime.now().add(const Duration(minutes: 7)).toIso8601String()
    };
    records[id] = r;
    return Booking.fromJson(r);
  }

  PaymentResult pay(int id) {
    final r = pending(id);
    final b = Booking.fromJson(r);
    int n = 0;
    Map<String, dynamic> ticket(int? sectionId, String name, String? label) => {
          'ticketNumber': 'DEMO-$id-${++n}',
          'sectionName': name,
          'sectionId': sectionId,
          'seatLabel': label
        };
    r.addAll({
      'status': 'CONFIRMED',
      'paymentRef': 'DEMO-$id',
      'tickets': [
        for (final s in b.seats) ticket(s.sectionId, s.sectionName, s.label),
        for (final g in b.generalAdmission)
          for (int i = 0; i < g.quantity; i++)
            ticket(g.sectionId, g.sectionName, null)
      ]
    });
    return PaymentResult.fromJson({'success': true, 'status': 'CONFIRMED'});
  }
}
