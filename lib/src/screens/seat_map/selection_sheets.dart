import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../booking/booking_selection.dart';
import '../../booking/selection_policy.dart';
import '../../models/seat_map.dart';
import '../../widgets/section_map_view.dart' show sectionColor;
import '../../widgets/table_options.dart';
import '../../widgets/ticket_plan.dart';

/// Sheets return an ID or quantity. The screen checks it against the latest
/// poll and hold before making a change to the booking.
Future<int?> showAdmissionSheet(
  BuildContext context, {
  required BookingSelection draft,
  required VenueSection section,
  required String currency,
}) {
  final id = section.id;
  final label = draft.map.sectionLabel(section);
  var quantity = draft.admissions[id] ?? 0;
  return showModalBottomSheet<int>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: const Color(0xff202024),
    showDragHandle: true,
    builder: (sheet) => StatefulBuilder(
      builder: (context, update) {
        final current = draft.map.sectionById(id);
        final stock = current == null ? 0 : draft.stock(current);
        final limit = draft.limit - draft.count + (draft.admissions[id] ?? 0);
        final price = (section.price ?? 0) + section.serviceFeePerTicket;
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 21,
                  ),
                ),
                const SizedBox(height: 6),
                const Text('General admission · No assigned seat'),
                const SizedBox(height: 6),
                Text(
                  stock == 0
                      ? 'Unavailable'
                      : '${amount(price)} ${section.currency ?? currency} per ticket · $stock available to you',
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton.filledTonal(
                      tooltip: 'Remove $label',
                      onPressed:
                          quantity > 0 ? () => update(() => quantity--) : null,
                      icon: const Icon(Icons.remove),
                    ),
                    SizedBox(
                      width: 86,
                      child: Text(
                        '$quantity',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 26,
                        ),
                      ),
                    ),
                    IconButton.filledTonal(
                      tooltip: 'Add $label',
                      onPressed: quantity < math.min(limit, stock)
                          ? () => update(() => quantity++)
                          : null,
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
                if (quantity >= limit)
                  Text(
                      'Maximum ${draft.limit} ${draft.hasTables ? "guests" : "tickets"} per booking.'),
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 48),
                    backgroundColor: ticketOrange,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () => Navigator.pop(sheet, quantity),
                  child: const Text('Apply quantity'),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

Future<int?> showTableSheet(
  BuildContext context, {
  required BookingSelection draft,
  required String currency,
}) {
  return showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: planBackground,
    builder: (sheet) => FractionallySizedBox(
      heightFactor: .74,
      child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          children: [
            Text('Choose a table · ${draft.count}/${draft.limit} guests',
                style: Theme.of(sheet).textTheme.titleLarge),
            const SizedBox(height: 12),
            TableOptions(
              tables: {...draft.map.offersById, ...draft.heldTables}
                  .values
                  .toList(),
              selected: draft.tableIds,
              held: draft.heldTables.keys.toSet(),
              remaining: math.max(0, draft.limit - draft.count),
              currency: currency,
              onToggle: (id) => Navigator.pop(sheet, id),
            )
          ]),
    ),
  );
}

Future<int?> showSeatSearchSheet(
  BuildContext context, {
  required BookingSelection draft,
}) {
  var search = '';
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: planBackground,
    builder: (sheet) => StatefulBuilder(
      builder: (context, update) {
        final map = draft.map;
        final matches = map.seats
            .where((seat) => !map.tableBySeat.containsKey(seat.id))
            .where(
              (seat) => '${map.seatSectionLabel(seat)} ${seat.label}'
                  .toLowerCase()
                  .contains(search),
            )
            .toList();
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: FractionallySizedBox(
            heightFactor: .8,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Section or seat number',
                    ),
                    onChanged: (text) =>
                        update(() => search = text.trim().toLowerCase()),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: matches.length,
                    itemBuilder: (context, index) {
                      final seat = matches[index];
                      return _SearchResult(
                        map: map,
                        seat: seat,
                        chosen: draft.selected.contains(seat.id),
                        held: draft.held,
                        onTap: () => Navigator.pop(sheet, seat.id),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _SearchResult extends StatelessWidget {
  const _SearchResult({
    required this.map,
    required this.seat,
    required this.chosen,
    required this.held,
    required this.onTap,
  });

  final SeatMap map;
  final Seat seat;
  final bool chosen;
  final Set<int> held;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final section = map.sectionById(seat.sectionId);
    final available = chosen || SelectionPolicy.seat(seat, map, held);
    return ListTile(
      enabled: available,
      leading: Icon(
        chosen ? Icons.check_circle : Icons.event_seat,
        color: chosen
            ? ticketOrange
            : available && section != null
                ? sectionColor(section)
                : Colors.grey,
      ),
      title: Text(seat.label),
      subtitle: Text(map.seatSectionLabel(seat)),
      trailing: Text(
        available && section != null
            ? '${amount(section.price ?? seat.price)} ${section.currency ?? "JOD"}'
            : 'Unavailable',
      ),
      onTap: onTap,
    );
  }
}
