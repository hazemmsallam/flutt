import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:http/http.dart' as http;

import '../models/seat_map.dart';
import 'viewer_manifest.dart';

/// Only presentation files from the configured API origin. No customer headers,
/// redirects, persistent cookies or booking endpoints in the WebView.
class ViewerAssets {
  ViewerAssets(this.baseUrl, this.entry,
      {http.Client? client, this.trust = const ViewerTrust()})
      : _client = client ?? http.Client();

  final String baseUrl, entry;
  final http.Client _client;
  final ViewerTrust trust;
  Future<ViewerManifest?>? _release;
  static const manifestPath = '/viewer/v1/manifest.json';

  Future<ViewerManifest?> _loadRelease() async {
    if (!trust.configured) {
      _reject('missing-viewer-key');
      return null;
    }
    final data = await _fetch(Uri.parse(baseUrl).resolve(manifestPath), 65536);
    if (data == null) return null;
    if (kDebugMode) _networkBytes += data.length;
    try {
      return await trust.verify(data);
    } catch (_) {
      _reject('untrusted-release');
      return null;
    }
  }

  Future<Uint8List?> _verifiedFile(String path) async {
    final manifest = await (_release ??= _loadRelease());
    if (manifest == null) return null;
    final expectedSize = manifest.sizeOf(path);
    if (expectedSize == null) return _reject('unsigned-path');
    final bytes = await _fetch(Uri.parse(baseUrl).resolve(path), expectedSize);
    if (bytes == null) return null;
    if (!manifest.accepts(path, bytes)) return _reject('integrity');
    return bytes;
  }

  // Summarize once at the viewer boundary. Never log paths or response data.
  int _loaded = 0, _pending = 0;
  String? _firstError;
  int _networkBytes = 0;
  int get networkBytes => _networkBytes;

  String get debugSummary =>
      'filesLoaded=$_loaded pending=$_pending firstFileError=${_firstError ?? 'none'}';

  Uint8List? _reject(String reason) {
    if (kDebugMode) _firstError ??= reason;
    return null;
  }

  static final _entry = RegExp(r'^/viewer/v1/index\.html$');
  static final _path = RegExp(
      r'^/viewer/v[1-9][0-9]{0,5}/(?:[a-zA-Z0-9_-]+/)*[a-zA-Z0-9_.-]+\.(?:js|mjs|json|png|webp|jpg|jpeg|css)$');
  static const maxBytes = 4 * 1024 * 1024;

  static bool _trusted(String baseUrl) {
    final uri = Uri.tryParse(baseUrl);
    return uri != null &&
        uri.hasAuthority &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        (uri.path.isEmpty || uri.path == '/') &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        (uri.scheme == 'https' ||
            (uri.scheme == 'http' &&
                const {'127.0.0.1', 'localhost'}.contains(uri.host)));
  }

  static bool supports(SeatMap map, String baseUrl) =>
      (map.seatMap3d || map.viewerConfig != null) &&
      map.viewerVersion == 1 &&
      _entry.hasMatch(map.viewerUrl ?? '') &&
      _trusted(baseUrl);

  Future<Uint8List?> read(String path) async {
    if (!_trusted(baseUrl) ||
        !_entry.hasMatch(entry) ||
        !path.startsWith(entry.substring(0, entry.lastIndexOf('/') + 1)) ||
        path.contains('..') ||
        (path != entry && !_path.hasMatch(path))) {
      return _reject('blocked-path');
    }
    if (kDebugMode) _pending++;
    try {
      final bytes =
          await _verifiedFile(path).timeout(const Duration(seconds: 12));
      if (kDebugMode && bytes != null) {
        _loaded++;
        _networkBytes += bytes.length;
      }
      return bytes;
    } on TimeoutException {
      return _reject('timeout-12s');
    } on http.ClientException {
      return _reject('network');
    } catch (_) {
      return _reject('read-error');
    } finally {
      if (kDebugMode) _pending--;
    }
  }

  Future<Uint8List?> _fetch(Uri uri, int limit) async {
    final req = http.Request('GET', uri)..followRedirects = false;
    final response = await _client.send(req);
    final mime = response.headers['content-type']?.split(';').first.trim();
    final allowed = switch (uri.path.split('.').last) {
      'html' => mime == 'text/html',
      'js' ||
      'mjs' =>
        mime == 'application/javascript' || mime == 'text/javascript',
      'css' => mime == 'text/css',
      'png' => mime == 'image/png',
      'webp' => mime == 'image/webp',
      'jpg' || 'jpeg' => mime == 'image/jpeg',
      'json' => mime == 'application/json',
      _ => false,
    };
    if (!allowed ||
        response.statusCode != 200 ||
        (response.contentLength ?? 0) > limit) {
      await response.stream.listen(null).cancel();
      if (response.statusCode != 200) {
        return _reject('http-${response.statusCode}');
      }
      return _reject(allowed ? 'too-large' : 'unexpected-type');
    }
    final buffer = BytesBuilder(copy: false);
    await for (final data in response.stream) {
      if (buffer.length + data.length > limit) return _reject('too-large');
      buffer.add(data);
    }
    return buffer.isEmpty ? _reject('empty') : buffer.takeBytes();
  }

  void close() => _client.close();
}
