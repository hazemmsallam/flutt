import '../api/booking_gateway.dart';
import '../diagnostics/diagnostics_log.dart';
import '../models/booking.dart';
import '../models/seat_map.dart';
import 'booking_selection.dart';

/// Routes a section request or a manual selection to the corresponding API verb.
class HoldCoordinator {
  const HoldCoordinator(this._api);
  final HoldGateway _api;

  Future<Booking> bySection(int eventId, SeatMap map, Map<int, int> quantities,
          List<int> tableIds) =>
      DiagnosticsLog.step(
          'Reserve by section event=$eventId',
          () => _api.createBooking(eventId, const [],
              tableIds: tableIds,
              seatedSections: {
                for (final s in map.sections)
                  if (!s.isGeneralAdmission && quantities.containsKey(s.id))
                    s.id: quantities[s.id]!
              },
              generalAdmission: {
                for (final s in map.sections)
                  if (s.isGeneralAdmission && quantities.containsKey(s.id))
                    s.id: quantities[s.id]!
              }));

  Future<Booking> save(int eventId, BookingSelection draft) async {
    final booking = draft.booking;
    if (booking != null && !draft.changed) {
      DiagnosticsLog.event('Booking unchanged, reusing hold');
      return booking;
    }
    final seats = draft.selected.toList();
    final tables = draft.tableIds.toList();
    final ga = Map.of(draft.admissions);
    if (booking == null) {
      return DiagnosticsLog.step(
          'Reserve event=$eventId tickets=${draft.count}',
          () => _api.createBooking(eventId, seats,
              tableIds: tables, generalAdmission: ga));
    }
    final id = booking.id;
    // [] releases a held table. Omit the field only if no tables are in play.
    return DiagnosticsLog.step(
        'Modify booking=$id tickets=${draft.count}',
        () => _api.changeItems(id, seats, ga,
            tableIds: draft.hasTables ? tables : null));
  }
}
