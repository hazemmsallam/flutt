import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, kDebugMode;
import 'package:http/http.dart' as http;

import '../models/seat_map.dart';
import 'viewer_manifest.dart';

/// Only presentation files from the configured API origin. No customer headers,
/// redirects, persistent cookies or booking endpoints in the WebView.
class ViewerAssets {
  ViewerAssets(this.baseUrl, this.entry,
      {http.Client? client, this.trust = const ViewerTrust(), this.bundle})
      : _client = client ?? http.Client();

  final String baseUrl, entry;
  final String? bundle;
  static final _profile = RegExp(r'^[a-z][a-z0-9-]{0,47}$');
  static const maxBundleBytes = 8 * 1024 * 1024;
  Future<Map<String, Uint8List>?>? _pack;
  int _requests = 0;
  bool _closed = false;
  final http.Client _client;
  final ViewerTrust trust;
  Future<ViewerManifest?>? _release;
  static const manifestPath = '/viewer/v1/manifest.json';

  void preload() {
    if (bundle != null && !_closed) _pack ??= _loadPack();
  }

  Future<Map<String, Uint8List>?> _loadPack() async {
    if (!trust.configured ||
        !_trusted(baseUrl) ||
        !_entry.hasMatch(entry) ||
        !_profile.hasMatch(bundle!)) {
      _reject('invalid-bundle-config');
      return null;
    }
    try {
      final path = '/viewer/v1/bundles/$bundle.bin';
      final raw = await _fetch(Uri.parse(baseUrl).resolve(path), maxBundleBytes)
          .timeout(const Duration(seconds: 12));
      if (raw == null || _closed) return null;
      if (kDebugMode) _networkBytes += raw.length;
      final header = ByteData.sublistView(raw);
      if (raw.length < 10 || header.getUint32(0) != 0x54564231) {
        throw const FormatException('bundle header');
      }
      final size = header.getUint32(4);
      final count = header.getUint16(8);
      if (size < 1 ||
          size > 65536 ||
          size + 10 > raw.length ||
          count < 3 ||
          count > 64) {
        throw const FormatException('bundle size');
      }
      final manifest =
          await trust.verify(Uint8List.sublistView(raw, 10, 10 + size));
      if (_closed) return null;
      // Hash large scenes off the UI thread. Publish nothing until the entire
      // pack passes verification, including textures that load after first paint.
      final args = (raw, manifest);
      return raw.length > 256 * 1024
          ? await compute(_unpack, args)
          : _unpack(args);
    } on TimeoutException {
      _reject('bundle-timeout');
    } on http.ClientException {
      _reject('bundle-network');
    } catch (_) {
      _reject('untrusted-bundle');
    }
    return null;
  }

  static Map<String, Uint8List> _unpack((Uint8List, ViewerManifest) args) {
    final (raw, manifest) = args;
    final header = ByteData.sublistView(raw);
    final files = <String, Uint8List>{};
    var offset = 10 + header.getUint32(4);
    for (var i = 0; i < header.getUint16(8); i++) {
      final length = header.getUint16(offset);
      offset += 2;
      if (length < 1 || length > 256 || offset + length > raw.length) {
        throw const FormatException('bundle path');
      }
      final path =
          utf8.decode(Uint8List.sublistView(raw, offset, offset + length));
      offset += length;
      final size = manifest.sizeOf(path);
      if (files.containsKey(path) ||
          size == null ||
          offset + size > raw.length) {
        throw const FormatException('bundle item');
      }
      final file = Uint8List.sublistView(raw, offset, offset + size);
      if (!manifest.accepts(path, file)) {
        throw const FormatException('bundle integrity');
      }
      files[path] = file;
      offset += size;
    }
    if (offset != raw.length ||
        !['index.html', 'viewer.css', 'bridge.js']
            .every((name) => files.containsKey('/viewer/v1/$name'))) {
      throw const FormatException('bundle contents');
    }
    return files;
  }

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
    if (bundle != null) {
      final pack = await (_pack ??= _loadPack());
      if (pack == null || _closed) return null;
      return pack[path] ?? _reject('missing-bundle-file');
    }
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

  String get debugSummary => "${bundle == null ? '' : 'requests=$_requests '}"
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
    if (_closed ||
        !_trusted(baseUrl) ||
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
        if (bundle == null) _networkBytes += bytes.length;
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
    if (kDebugMode) _requests++;
    final response = await _client.send(req);
    final mime = response.headers['content-type']?.split(';').first.trim();
    final allowed = switch (uri.path.split('.').last) {
      'bin' => mime == 'application/octet-stream',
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

  void close() {
    _closed = true;
    _pack = null;
    _client.close();
  }
}
