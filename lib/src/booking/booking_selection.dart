import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mapEquals;

import '../models/booking.dart';
import '../models/seat_map.dart';
import '../models/table_offer.dart';
import 'selection_policy.dart';

/// Draft plus last server hold, independent of navigation and polling.
class BookingSelection {
  BookingSelection(this.map,
      {Booking? initial,
      Map<int, int> quantities = const {},
      List<int> initialTableIds = const [],
      bool resuming = false})
      : _afterHold = resuming {
    admissions.addAll(_admissionOnly(quantities));
    if (initial == null) {
      tableIds.addAll(initialTableIds);
    } else {
      acceptHold(initial);
      _afterHold = resuming;
    }
  }

  SeatMap map;
  Booking? booking;
  Set<int> held = {};
  final Set<int> selected = {};
  Map<int, TableOffer> heldTables = {};
  final Set<int> tableIds = {};
  bool get hasTables => map.offers.isNotEmpty || heldTables.isNotEmpty;
  // Kept items retain their actual hold price even if the catalog changes.
  TableOffer? table(int id) => heldTables[id] ?? map.offersById[id];
  Iterable<TableOffer> get selectedTables =>
      tableIds.map(table).whereType<TableOffer>();
  Set<int> _ids(Booking? booking) =>
      booking?.seats.map((s) => s.seatId).whereType<int>().toSet() ?? <int>{};
  // The pricing screen's snapshot predates the hold. Only a later map
  // excludes our tickets from the server's available count.
  bool _afterHold;
  Map<int, int> _heldGa = {};
  final Map<int, int> admissions = {};

  Map<int, int> _admissionOnly(Map<int, int> amounts) => {
        for (final section in map.sections)
          if (section.isGeneralAdmission && (amounts[section.id] ?? 0) > 0)
            section.id: amounts[section.id]!,
      };

  Map<int, int> _bookingAdmission(Booking booking, Map<int, int> fallback) {
    final lines = <int, int>{};
    for (final line in booking.generalAdmission) {
      final id = line.sectionId;
      if (id != null) lines[id] = (lines[id] ?? 0) + line.quantity;
    }
    return _admissionOnly(lines.isEmpty ? fallback : lines);
  }

  void acceptHold(Booking booking) {
    this.booking = booking;
    heldTables = {for (final t in booking.tables) t.id: t};
    tableIds
      ..clear()
      ..addAll(heldTables.keys);
    held = _ids(booking);
    selected
      ..clear()
      ..addAll(held);
    _heldGa = _bookingAdmission(booking, admissions);
    admissions
      ..clear()
      ..addAll(_heldGa);
    _afterHold = false;
  }

  int stock(VenueSection section) {
    final own = _heldGa[section.id] ?? 0;
    if (section.price == null) return own;
    final available = math.max(0, section.available);
    final stock = _afterHold ? available + own : math.max(available, own);
    return section.capacity > 0 ? math.min(stock, section.capacity) : stock;
  }

  Map<int, int> get admissionStock => {
        for (final section in map.sections)
          if (section.isGeneralAdmission) section.id: stock(section)
      };

  bool get hasGa => map.sections.any((s) => s.isGeneralAdmission);

  Map<int, int> get counts {
    final counts = Map.of(admissions);
    for (final seat in map.seats) {
      final sectionId = seat.sectionId;
      if (sectionId != null && selected.contains(seat.id)) {
        counts.update(sectionId, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    return counts;
  }

  int get limit => map.maxTicketsPerBooking ?? 0;
  int get count =>
      selected.length +
      admissions.values.fold<int>(0, (a, b) => a + b) +
      selectedTables.guests;
  bool get changed =>
      heldTables.length != tableIds.length ||
      !tableIds.containsAll(heldTables.keys) ||
      !mapEquals(_heldGa, admissions) ||
      held.length != selected.length ||
      !held.containsAll(selected);

  void refresh(SeatMap next) {
    if (next.eventId != map.eventId) return;
    final available = {
      for (final s in next.seats)
        if (selected.contains(s.id) &&
            !next.tableBySeat.containsKey(s.id) &&
            SelectionPolicy.seat(s, next, held))
          s.id,
    };
    map = next;
    _afterHold = true;
    tableIds.removeWhere((id) =>
        !heldTables.containsKey(id) && map.offersById[id]?.selectable != true);
    selected.retainAll(available);
    for (final id in admissions.keys.toList()) {
      final section = next.sectionById(id);
      final stock = section != null && section.isGeneralAdmission
          ? this.stock(section)
          : 0;
      if (stock == 0) {
        admissions.remove(id);
      } else if (admissions[id]! > stock) {
        admissions[id] = stock;
      }
    }
  }
}
