import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config.dart';
import '../models/booking.dart';
import '../models/event_summary.dart';
import '../models/event_detail.dart';
import '../models/seat_map.dart';
part 'demo_bookings.dart';

/// Error carrying the API's user-facing message (backend returns `{ "message": ... }`).
class ApiException implements Exception {
  ApiException(this.statusCode, this.message);
  final int statusCode;
  final String message;
  @override
  String toString() => message;
}

/// Thin wrapper over the event-ticketing REST API.
class ApiClient {
  ApiClient({http.Client? client}) : _http = client ?? http.Client();

  static final _demo = _DemoBookings();
  final http.Client _http;

  Uri _uri(String path) => Uri.parse('${Config.baseUrl}$path');

  /// The server derives the buyer from this header alone — identity is never sent in a body,
  /// so it cannot be rotated per request to dodge the per-user hold quota or rate limit.
  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${Config.customerRef}',
        if (Config.buildAccess.isNotEmpty) 'X-Ticket-Build': Config.buildAccess,
      };

  // ---- events -------------------------------------------------------------

  Future<List<EventSummary>> availableEvents() async {
    final res =
        await _http.get(_uri('/api/events/available'), headers: _headers);
    final list = _ok(res) as List;
    final events = list
        .map((e) => EventSummary.fromJson(e as Map<String, dynamic>))
        .toList();
    if (Config.demo) {
      for (final e in events) {
        _demo.events[e.id] = e;
      }
    }
    return events;
  }

  Future<SeatMap> seatMap(int eventId) async {
    final res =
        await _http.get(_uri('/api/events/$eventId/seats'), headers: _headers);
    final data = _ok(res) as Map<String, dynamic>;
    if (Config.demo) {
      _demo.maps[eventId] = data;
      return _demo.inventory(eventId);
    }
    return SeatMap.fromJson(data);
  }

  Future<EventDetail> eventDetail(int eventId) async {
    final res =
        await _http.get(_uri('/api/events/$eventId'), headers: _headers);
    return EventDetail.fromJson(_ok(res) as Map<String, dynamic>);
  }

  // ---- bookings -----------------------------------------------------------

  Future<Booking> createBooking(int eventId, List<int> seatIds,
      {Map<int, int> seatedSections = const {},
      Map<int, int> generalAdmission = const {}}) async {
    if (Config.demo) {
      return _demo.save(eventId, seatIds, seatedSections, generalAdmission);
    }
    final res = await _http.post(
      _uri('/api/bookings'),
      headers: _headers,
      body: jsonEncode({
        'eventId': eventId,
        'seatIds': seatIds,
        if (seatedSections.isNotEmpty)
          'seatedSections': seatedSections.entries
              .map((e) => {'sectionId': e.key, 'quantity': e.value})
              .toList(),
        'generalAdmission': generalAdmission.entries
            .map((e) => {'sectionId': e.key, 'quantity': e.value})
            .toList(),
      }),
    );
    return Booking.fromJson(_ok(res) as Map<String, dynamic>);
  }

  Future<Booking> changeItems(
      int id, List<int> seatIds, Map<int, int> generalAdmission) async {
    if (Config.demo) {
      return _demo.save(
          _demo.pending(id)['eventId'] as int, seatIds, {}, generalAdmission,
          edit: id);
    }
    final res = await _http.put(_uri('/api/bookings/$id/items'),
        headers: _headers,
        body: jsonEncode({
          'seatIds': seatIds,
          'generalAdmission': [
            for (final e in generalAdmission.entries)
              {'sectionId': e.key, 'quantity': e.value}
          ]
        }));
    return Booking.fromJson(_ok(res) as Map<String, dynamic>);
  }

  Future<Booking> getBooking(int id) async {
    if (Config.demo) return Booking.fromJson(_demo.record(id));
    final res = await _http.get(_uri('/api/bookings/$id'), headers: _headers);
    return Booking.fromJson(_ok(res) as Map<String, dynamic>);
  }

  Future<List<Booking>> myBookings() async {
    if (Config.demo) {
      return [
        for (final id in _demo.records.keys.toList().reversed)
          Booking.fromJson(_demo.record(id))
      ];
    }
    final res = await _http.get(_uri('/api/bookings'), headers: _headers);
    final list = _ok(res) as List;
    return list
        .map((e) => Booking.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<PaymentResult> pay(int id) async {
    if (Config.demo) return _demo.pay(id);
    final res =
        await _http.post(_uri('/api/bookings/$id/payment'), headers: _headers);
    return PaymentResult.fromJson(_ok(res) as Map<String, dynamic>);
  }

  Future<Booking> cancel(int id) async {
    if (Config.demo) {
      final r = _demo.pending(id);
      r['status'] = 'CANCELLED';
      return Booking.fromJson(r);
    }
    final res =
        await _http.delete(_uri('/api/bookings/$id'), headers: _headers);
    return Booking.fromJson(_ok(res) as Map<String, dynamic>);
  }

  // ---- helpers ------------------------------------------------------------

  dynamic _ok(http.Response res) {
    dynamic body;
    try {
      if (res.bodyBytes.isNotEmpty) {
        body = jsonDecode(utf8.decode(res.bodyBytes));
      }
    } on FormatException {
      throw ApiException(res.statusCode,
          'Unexpected server response (${res.statusCode}). Please try again later.');
    }
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return body;
    }
    String message = 'Request failed (${res.statusCode})';
    if (body is Map && body['message'] is String) {
      message = body['message'] as String;
    }
    throw ApiException(res.statusCode, message);
  }

  void close() => _http.close();
}
