import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Public viewer traffic uses an isolated client. Each response is bounded as
/// it arrives, including chunked responses with no content length.
class ViewerTransport {
  ViewerTransport(this._client);
  final http.Client _client;

  Future<Uint8List?> fetch(
      Uri uri, int limit, Uint8List? Function(String) reject) async {
    final req = http.Request('GET', uri)..followRedirects = false;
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
        return reject('http-${response.statusCode}');
      }
      return reject(allowed ? 'too-large' : 'unexpected-type');
    }
    final buffer = BytesBuilder(copy: false);
    await for (final data in response.stream) {
      if (buffer.length + data.length > limit) return reject('too-large');
      buffer.add(data);
    }
    return buffer.isEmpty ? reject('empty') : buffer.takeBytes();
  }

  void close() => _client.close();
}
