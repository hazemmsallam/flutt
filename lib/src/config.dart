import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

/// Shared booking identity for every ticketing screen and API client.
class Config {
  Config._();
  static const liveTest = bool.fromEnvironment('LIVE_TEST_PAYMENT');

  /// Manual viewer settings for an Android host or a local build.
  /// Paste the release owner's base64 Ed25519 public key and minimum version.
  /// Keep local values out of Git. Build defines override these defaults.
  static const String viewerPublicKey = '';
  static const int viewerMinVersion = 1;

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
  static Future<void>? _initializing;
  static Future<String?> Function()? _getToken;

  /// Call once when wiring the feature into a host app. Keep the reader, never
  /// the access token. The standalone entry point uses its own device identity.
  static Future<void> init({Future<String?> Function()? getToken}) async {
    _getToken = getToken;
    if (getToken == null) await _initStandalone();
  }

  static Future<String?> bookingToken() async {
    final read = _getToken;
    if (read != null) return read();

    await _initStandalone();
    return customerRef;
  }

  /// The bearer reference sent with booking calls. Generated once per install and
  /// persisted so booking history survives app restarts.
  static String get customerRef =>
      _customerRef ?? (throw StateError('Device reference not initialized.'));

  // Startup and booking calls may race on a fresh install. Share one read/write
  // until it finishes, allowing a retry if preferences are unavailable.
  static Future<void> _initStandalone() =>
      _initializing ??= _loadReference().whenComplete(() {
        _initializing = null;
      });

  static Future<void> _loadReference() async {
    final prefs = await SharedPreferences.getInstance();
    var ref = prefs.getString(_customerRefKey);
    if (ref == null ||
        ref.trim().isEmpty ||
        ref.trim().toLowerCase() == 'anonymous') {
      ref = _generateRef();
      await prefs.setString(_customerRefKey, ref);
    }
    _customerRef = ref;
  }

  static String _generateRef() {
    final rnd = Random.secure();
    final suffix =
        List.generate(8, (_) => rnd.nextInt(16).toRadixString(16)).join();
    return 'mobile-${DateTime.now().millisecondsSinceEpoch}-$suffix';
  }
}
