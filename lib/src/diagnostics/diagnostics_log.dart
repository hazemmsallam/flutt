import 'package:flutter/foundation.dart';

import '../api/api_exception.dart';
import '../models/booking.dart';
import '../models/event_detail.dart';
import '../models/seat_map.dart';

/// Debug console only. Pass fixed journey steps and numeric IDs/counts here.
/// Never print raw responses, exception messages, tokens or ticket contents.
abstract final class DiagnosticsLog {
  static void event(String message) {
    if (kDebugMode) debugPrint('[Journey] $message');
  }

  /// Wrap user actions only, never background polls or widget builds.
  static Future<T> step<T>(String name, Future<T> Function() run) async {
    if (!kDebugMode) return run();
    event('$name started');
    try {
      final result = await run();
      event('$name completed${_summary(result)}');
      return result;
    } catch (error) {
      final reason = error is ApiException
          ? 'HTTP ${error.statusCode}${_reason(error.message)}'
          : '${error.runtimeType}';
      event('$name failed $reason');
      rethrow;
    }
  }

  static String _reason(String message) {
    if (message.startsWith('Unexpected server response')) {
      return ' invalid response';
    }
    return switch (message) {
      'Booking requires the private test build.' => ' private build required',
      'A valid mobile device reference is required.' => ' device missing',
      'Both test devices are already registered.' => ' device limit',
      'Booking tests are paused.' => ' test paused',
      _ => '',
    };
  }

  static String _summary(Object? result) {
    if (result is Booking) {
      const states = {
        'PENDING',
        'PENDING_PAYMENT',
        'CONFIRMED',
        'CANCELLED',
        'EXPIRED'
      };
      final status = states.contains(result.status) ? result.status : 'UNKNOWN';
      return ' booking=${result.id} status=$status quantity=${result.quantity}'
          ' amount=${result.totalAmount} issued=${result.tickets.length}';
    }
    if (result is PaymentResult) return ' accepted=${result.success}';
    if (result is SeatMap) {
      return ' sections=${result.sections.length} available=${result.availableCount}'
          ' limit=${result.maxTicketsPerBooking}';
    }
    if (result is EventDetail) return ' prices=${result.pricing.length}';
    if (result is List) return ' count=${result.length}';
    return '';
  }
}
