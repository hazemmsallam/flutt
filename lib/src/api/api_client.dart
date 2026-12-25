import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:http/http.dart' as http;

import '../config.dart';
import '../models/booking.dart';
import '../models/event_summary.dart';
import '../models/event_detail.dart';
import '../models/seat_map.dart';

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

  final http.Client _http;

  Uri _uri(String path) => Uri.parse('${Config.baseUrl}$path');

  static const _headers = {'Content-Type': 'application/json'};

  // Read the current session for each request, including checkout and ticket
  // lookups made by a different screen. Public event and viewer calls omit it.
  Future<Map<String, String>> _bookingHeaders() async {
    final String? value;
    try {
      value = await Config.bookingToken();
    } catch (_) {
      // Reader exceptions may contain sensitive details from the host app.
      throw StateError('Could not read the booking session.');
    }
    final token = value
        ?.trim()
        .replaceFirst(RegExp(r'^Bearer(?:\s+|$)', caseSensitive: false), '');
    return {
      ..._headers,
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  // ---- events -------------------------------------------------------------

  Future<List<EventSummary>> availableEvents() async {
    final res =
        await _http.get(_uri('/api/events/available'), headers: _headers);
    final list = _ok(res) as List;
    return list
        .map((e) => EventSummary.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  // The last answer to each seat map request, for the polls: the server replies
  // 304 without a body while nothing changed.
  final _maps = <String, (String, SeatMap)>{};

  /// With [seats] false the server leaves the chairs and drawn shapes out. That is
  /// all the prices need, and a stadium's full answer is a hundred times larger.
  /// An older server sends everything anyway, so check [SeatMap.complete].
  Future<SeatMap> seatMap(int eventId, {bool seats = true}) async {
    final path = '/api/events/$eventId/seats${seats ? '' : '?seats=false'}';
    final last = _maps[path];
    final res = await _http.get(_uri(path), headers: {
      ..._headers,
      if (last != null) 'If-None-Match': last.$1,
    });
    if (last != null && res.statusCode == 304) return last.$2;
    // Reading megabytes on the UI thread would freeze the screen at every poll.
    final map = res.bodyBytes.length > 256 * 1024
        ? await compute(_readSeatMap, (res.statusCode, res.bodyBytes))
        : _readSeatMap((res.statusCode, res.bodyBytes));
    final tag = res.headers['etag'];
    if (tag != null) _maps[path] = (tag, map);
    return map;
  }

  static SeatMap _readSeatMap((int, List<int>) answer) =>
      SeatMap.fromJson(_read(answer.$1, answer.$2) as Map<String, dynamic>);

  Future<EventDetail> eventDetail(int eventId) async {
    final res =
        await _http.get(_uri('/api/events/$eventId'), headers: _headers);
    return EventDetail.fromJson(_ok(res) as Map<String, dynamic>);
  }

  // ---- bookings -----------------------------------------------------------

  Future<Booking> createBooking(int eventId, List<int> seatIds,
      {Map<int, int> seatedSections = const {},
      List<int> tableIds = const [],
      Map<int, int> generalAdmission = const {}}) async {
    final res = await _http.post(
      _uri('/api/bookings'),
      headers: await _bookingHeaders(),
      body: jsonEncode({
        'eventId': eventId,
        'seatIds': seatIds,
        if (tableIds.isNotEmpty) 'tableIds': tableIds,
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
      int id, List<int> seatIds, Map<int, int> generalAdmission,
      {List<int>? tableIds}) async {
    final res = await _http.put(_uri('/api/bookings/$id/items'),
        headers: await _bookingHeaders(),
        body: jsonEncode({
          'seatIds': seatIds,
          if (tableIds != null) 'tableIds': tableIds,
          'generalAdmission': [
            for (final e in generalAdmission.entries)
              {'sectionId': e.key, 'quantity': e.value}
          ]
        }));
    return Booking.fromJson(_ok(res) as Map<String, dynamic>);
  }

  Future<Booking> getBooking(int id) async {
    final res = await _http.get(_uri('/api/bookings/$id'),
        headers: await _bookingHeaders());
    return Booking.fromJson(_ok(res) as Map<String, dynamic>);
  }

  Future<List<Booking>> myBookings() async {
    final res = await _http.get(_uri('/api/bookings'),
        headers: await _bookingHeaders());
    final list = _ok(res) as List;
    return list
        .map((e) => Booking.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  // One hold per customer. Always use the current session, including after
  // the host app has switched accounts or the user has paid elsewhere.
  Future<Booking?> activeHold() async {
    final bookings = await myBookings().timeout(const Duration(seconds: 8));
    for (final booking in bookings) {
      if (booking.eventId != null && booking.hasActiveHold) return booking;
    }
    return null;
  }

  Future<PaymentResult> pay(int id) async {
    final res = await _http.post(_uri('/api/bookings/$id/payment'),
        headers: await _bookingHeaders());
    return PaymentResult.fromJson(_ok(res) as Map<String, dynamic>);
  }

  Future<Booking> cancel(int id) async {
    final res = await _http.delete(_uri('/api/bookings/$id'),
        headers: await _bookingHeaders());
    return Booking.fromJson(_ok(res) as Map<String, dynamic>);
  }

  // ---- helpers ------------------------------------------------------------

  static dynamic _ok(http.Response res) => _read(res.statusCode, res.bodyBytes);

  static dynamic _read(int status, List<int> bytes) {
    dynamic body;
    try {
      if (bytes.isNotEmpty) {
        body = jsonDecode(utf8.decode(bytes));
      }
    } on FormatException {
      throw ApiException(status,
          'Unexpected server response ($status). Please try again later.');
    }
    if (status >= 200 && status < 300) {
      return body;
    }
    String message = 'Request failed ($status)';
    if (body is Map && body['message'] is String) {
      message = body['message'] as String;
    }
    throw ApiException(status, message);
  }

  void close() => _http.close();
}
