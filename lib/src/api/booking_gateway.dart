import '../models/booking.dart';
import '../models/seat_map.dart';

/// Borrowed capabilities. Only the feature that opened a client may close it.
abstract interface class CheckoutGateway {
  Future<PaymentResult> pay(int id);
  Future<Booking> getBooking(int id);
}

abstract interface class BookingHistoryGateway implements CheckoutGateway {
  Future<List<Booking>> myBookings();
  Future<Booking> cancel(int id);
}

abstract interface class HoldGateway {
  Future<Booking> createBooking(int eventId, List<int> seatIds,
      {Map<int, int> seatedSections = const {},
      List<int> tableIds = const [],
      Map<int, int> generalAdmission = const {}});

  Future<Booking> changeItems(
      int id, List<int> seatIds, Map<int, int> generalAdmission,
      {List<int>? tableIds});
}

abstract interface class SeatMapGateway
    implements HoldGateway, CheckoutGateway {
  Future<SeatMap> seatMap(int eventId, {bool seats = true});
}
