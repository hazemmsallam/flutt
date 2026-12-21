import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/seat_map.dart';

/// Only presentation files from the configured API origin. No customer headers,
/// redirects, persistent cookies or booking endpoints in the WebView.
class ViewerAssets {
  ViewerAssets(this.baseUrl, this.entry, {http.Client? client})
      : _client = client ?? http.Client();

  final String baseUrl, entry;
  final http.Client _client;

  static final _entry = RegExp(r'^/viewer/v[1-9][0-9]{0,5}/index\.html$');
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
      map.seatMap3d &&
      map.viewerVersion == 1 &&
      _entry.hasMatch(map.viewerUrl ?? '') &&
      _trusted(baseUrl);

  Future<Uint8List?> read(String path) async {
    if (!_trusted(baseUrl) ||
        !_entry.hasMatch(entry) ||
        !path.startsWith(entry.substring(0, entry.lastIndexOf('/') + 1)) ||
        path.contains('..') ||
        (path != entry && !_path.hasMatch(path))) {
      return null;
    }
    try {
      return await _fetch(Uri.parse(baseUrl).resolve(path))
          .timeout(const Duration(seconds: 12));
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> _fetch(Uri uri) async {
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
        (response.contentLength ?? 0) > maxBytes) {
      await response.stream.listen(null).cancel();
      return null;
    }
    final buffer = BytesBuilder(copy: false);
    await for (final data in response.stream) {
      if (buffer.length + data.length > maxBytes) return null;
      buffer.add(data);
    }
    return buffer.isEmpty ? null : buffer.takeBytes();
  }

  void close() => _client.close();
}
