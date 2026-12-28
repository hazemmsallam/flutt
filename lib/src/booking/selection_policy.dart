import '../models/seat_map.dart';
import '../models/table_offer.dart';

/// Eligibility shared by tap handlers, local painters and the signed viewer.
abstract final class SelectionPolicy {
  static bool seat(Seat seat, SeatMap map, Set<int> held) {
    if (held.contains(seat.id)) return true;
    final section = map.sectionById(seat.sectionId);
    return seat.selectable &&
        section != null &&
        !section.isGeneralAdmission &&
        section.price != null;
  }

  static bool table(TableOffer table, Set<int> held) =>
      table.selectable || held.contains(table.id);
}
