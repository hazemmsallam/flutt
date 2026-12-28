import 'package:flutter/material.dart';

import '../../booking/booking_selection.dart';
import '../../models/seat_map.dart';
import '../../models/table_offer.dart';
import '../../widgets/section_map_view.dart' show sectionColor;
import '../../widgets/ticket_plan.dart';

/// A fixed height keeps the zoomed viewport anchored when the first chair
/// is picked or the last one is removed.
class SeatSelectionRail extends StatelessWidget {
  const SeatSelectionRail({
    super.key,
    required this.draft,
    required this.counts,
    required this.enabled,
    required this.onChooseTable,
    required this.onRemoveTable,
    required this.onChooseAdmission,
    required this.onRemoveSeat,
  });

  final BookingSelection draft;
  final Map<int, int> counts;
  final bool enabled;
  final VoidCallback onChooseTable;
  final ValueChanged<int> onRemoveTable;
  final ValueChanged<VenueSection> onChooseAdmission;
  final ValueChanged<Seat> onRemoveSeat;

  @override
  Widget build(BuildContext context) {
    final map = draft.map;
    return SizedBox(
      height: 48,
      child: counts.isEmpty && !draft.hasGa && !draft.hasTables
          ? const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Pinch to zoom, then tap a chair or search by number.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            )
          : ListView(
              scrollDirection: Axis.horizontal,
              children: [
                if (draft.hasTables)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ActionChip(
                      avatar: const Icon(Icons.table_restaurant_outlined,
                          color: ticketOrange),
                      label: Text('Tables × ${draft.tableIds.length}'),
                      onPressed: enabled ? onChooseTable : null,
                    ),
                  ),
                for (final t in draft.selectedTables)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InputChip(
                      label: Text('${t.name} · ${t.party}'),
                      onDeleted: () => onRemoveTable(t.id),
                    ),
                  ),
                for (final section in [
                  ...map.sections.where((s) => counts.containsKey(s.id)),
                  ...map.sections.where(
                      (s) => s.isGeneralAdmission && !counts.containsKey(s.id))
                ])
                  if (section.isGeneralAdmission)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        avatar: Icon(
                          (counts[section.id] ?? 0) > 0
                              ? Icons.check_circle
                              : Icons.add_circle_outline,
                          color: sectionColor(section),
                        ),
                        label: Text(
                          '${map.sectionLabel(section)} × ${counts[section.id] ?? 0}',
                        ),
                        onPressed:
                            !enabled ? null : () => onChooseAdmission(section),
                      ),
                    )
                  else
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: Text(
                          '${map.sectionLabel(section)} × ${counts[section.id]}',
                          style: TextStyle(
                            color: sectionColor(section),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                for (final s in map.seats)
                  if (draft.selected.contains(s.id))
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        label: Text(map.labels.seat(s.sectionId, s.label)),
                        onDeleted: () => onRemoveSeat(s),
                      ),
                    ),
              ],
            ),
    );
  }
}

/// A preview can start an empty selection. With an existing hold, use its
/// accepted total until the customer changes the selection.
class SeatSelectionFooter extends StatelessWidget {
  const SeatSelectionFooter({
    super.key,
    required this.draft,
    required this.counts,
    required this.currency,
    required this.busy,
    required this.waiting,
    required this.onChooseTable,
    required this.onChooseAdmission,
    required this.onFindSeat,
    required this.onContinue,
  });

  final BookingSelection draft;
  final Map<int, int> counts;
  final String currency;
  final bool busy, waiting;
  final VoidCallback onChooseTable, onFindSeat;
  final ValueChanged<VenueSection> onChooseAdmission;
  final VoidCallback? onContinue;

  void _chooseFirstAdmission() {
    final sections = draft.map.sections.where((s) => s.isGeneralAdmission);
    if (sections.isEmpty) return;
    onChooseAdmission(sections.firstWhere(
      (s) => draft.stock(s) > 0,
      orElse: () => sections.first,
    ));
  }

  (String, VoidCallback?) get _action {
    if (busy) return ('Please wait…', null);
    if (draft.count > 0) return ('Continue', onContinue);
    if (draft.hasTables) {
      return ('Find a table', waiting ? null : onChooseTable);
    }
    if (draft.map.hasIndividualSeats) {
      return ('Find a seat', waiting ? null : onFindSeat);
    }
    return ('Choose tickets', waiting ? null : _chooseFirstAdmission);
  }

  @override
  Widget build(BuildContext context) {
    final booking = draft.booking;
    final total = booking != null && !draft.changed
        ? booking.totalAmount
        : totalDue(draft.map, counts) + draft.selectedTables.cost;
    if (booking != null) {
      return TicketTotal(
        total: total,
        currency: currency,
        busy: busy,
        onContinue: onContinue,
      );
    }
    final (label, onPressed) = _action;
    final empty = draft.count == 0;
    final unit = draft.hasTables
        ? 'guests'
        : draft.hasGa
            ? 'tickets'
            : 'seats';
    final prompt = draft.hasTables || !draft.map.hasIndividualSeats
        ? 'Select tickets'
        : 'Select seats';
    return Material(
      color: const Color(0xff262626),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 76,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${draft.count} / ${draft.limit} $unit',
                          style: const TextStyle(fontSize: 12),
                        ),
                        Text(
                          empty ? prompt : '${amount(total)} $currency',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 20,
                            color: empty ? Colors.white : ticketOrange,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 46),
                      backgroundColor: ticketOrange,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: onPressed,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(label),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
