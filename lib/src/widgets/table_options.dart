import 'package:flutter/material.dart';

import '../models/table_offer.dart';
import 'ticket_plan.dart';

/// Tables sharing a section can still differ in price, capacity and issuance.
/// Always choose a concrete table ID, never a label or section quantity.
class TableOptions extends StatelessWidget {
  const TableOptions(
      {super.key,
      required this.tables,
      required this.selected,
      required this.remaining,
      required this.currency,
      required this.onToggle,
      this.held = const {},
      this.soldOut = false});

  final List<TableOffer> tables;
  final Set<int> selected, held;
  final int remaining;
  final String currency;
  final ValueChanged<int>? onToggle;
  final bool soldOut;

  @override
  Widget build(BuildContext context) {
    final groups = <(int, int, String, double?, double), List<TableOffer>>{};
    for (final t in tables) {
      groups.putIfAbsent((t.sectionId, t.guests, t.ticketMode, t.price, t.fee),
          () => []).add(t);
    }
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final group in groups.values) _group(group)]);
  }

  Widget _group(List<TableOffer> group) {
    final t = group.first;
    final chosen = group.any((item) => selected.contains(item.id));
    bool free(TableOffer item) =>
        held.contains(item.id) || (!soldOut && item.selectable);
    final overLimit = t.guests > remaining &&
        group.any((item) => free(item) && !selected.contains(item.id));
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
      decoration: BoxDecoration(
          color: const Color(0xff262626),
          border: Border.all(color: chosen ? ticketOrange : Colors.white24),
          borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.table_restaurant_outlined,
              color: ticketOrange, size: 22),
          const SizedBox(width: 8),
          Expanded(
              child: Text(
                  [if (t.sectionName.isNotEmpty) t.sectionName, 'Whole table']
                      .join(' · '),
                  style: const TextStyle(fontWeight: FontWeight.w700))),
          if (t.price != null)
            Text('${amount(t.price!)} $currency',
                style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 5),
        Text(
            '${t.party} · ${t.passes}${t.fee > 0 ? " · +${amount(t.fee)} $currency fee" : ""}',
            style: const TextStyle(fontSize: 13, color: Colors.white70)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, children: [
          for (final item in group)
            FilterChip(
              key: ValueKey('table-${item.id}'),
              selected: selected.contains(item.id),
              selectedColor: ticketOrange.withValues(alpha: .24),
              checkmarkColor: ticketOrange,
              avatar:
                  free(item) ? null : const Icon(Icons.lock_outline, size: 16),
              label: Text('Table ${item.label}'),
              onSelected: onToggle != null &&
                      (selected.contains(item.id) || (free(item) && !overLimit))
                  ? (_) => onToggle!(item.id)
                  : null,
            ),
        ]),
        if (overLimit)
          Text('Needs ${t.guests} places · $remaining left in your limit',
              style: const TextStyle(color: ticketOrange, fontSize: 12))
        else if (!group.any(free))
          const Text('Unavailable',
              style: TextStyle(color: Colors.white70, fontSize: 12)),
      ]),
    );
  }
}
