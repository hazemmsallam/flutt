import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

/// App-wide configuration and the persisted per-device customer reference.
class Config {
  Config._();
  static const buildAccess = String.fromEnvironment('TICKET_BUILD_ACCESS');
  static const demo = bool.fromEnvironment('DEMO_BOOKING');

  /// Base URL of the event-ticketing API.
  ///
  /// Android USB: adb reverse tcp:8082 tcp:8082
  /// Override with --dart-define=API_BASE_URL=... for a remote server.
  static const String baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8082',
  );

  static const _customerRefKey = 'customerRef';
  static String? _customerRef;

  /// The X-Customer-Ref sent with booking calls. Generated once per install and
  /// persisted so booking history survives app restarts.
  static String get customerRef => _customerRef ?? 'anonymous';

  static Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    var ref = prefs.getString(_customerRefKey);
    if (ref == null || ref.isEmpty) {
      ref = _generateRef();
      await prefs.setString(_customerRefKey, ref);
    }
    _customerRef = ref;
  }

  static String _generateRef() {
    final rnd = Random();
    final suffix = List.generate(8, (_) => rnd.nextInt(16).toRadixString(16)).join();
    return 'mobile-${DateTime.now().millisecondsSinceEpoch}-$suffix';
  }
}
