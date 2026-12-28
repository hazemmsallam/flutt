import '../api/booking_gateway.dart';
import '../diagnostics/diagnostics_log.dart';
import '../models/booking.dart';

/// Scoped to one open checkout. After success only the ticket GET may be retried.
class CheckoutSession {
  CheckoutSession(this.bookingId, this._api);

  final int bookingId;
  final CheckoutGateway _api;
  bool _accepted = false;
  bool get accepted => _accepted;
  Future<String?>? _pending;

  /// Null means accepted. A declined payment returns the reason for the user.
  Future<String?> authorize() async {
    if (_accepted) return null;
    return _pending ??= _submit().whenComplete(() => _pending = null);
  }

  Future<String?> _submit() async {
    final result = await DiagnosticsLog.step(
        'Payment booking=$bookingId', () => _api.pay(bookingId));
    if (!result.success) return result.message ?? 'Payment failed. Try again.';
    _accepted = true;
    return null;
  }

  Future<Booking> loadTickets() {
    if (!_accepted) throw StateError('Payment not accepted');
    return DiagnosticsLog.step(
        'Load tickets booking=$bookingId', () => _api.getBooking(bookingId));
  }
}
