import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'signed_fixture.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ticketing_mobile/src/widgets/viewer_assets.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
      'reopening a map fetches the current viewer and textures from the server',
      () async {
    const entry = '/viewer/v1/index.html';
    const paths = [
      entry,
      '/viewer/v1/viewer.js',
      '/viewer/v1/venue/carpet.webp'
    ];
    final requests = <String>[];
    for (final revision in ['first', 'second']) {
      final fixture = await signedFiles({for (final p in paths) p: revision},
          version: revision == 'first' ? 1 : 2);
      final assets = ViewerAssets('https://example.com', entry,
          trust: fixture.trust, client: MockClient((request) async {
        final path = request.url.path;
        requests.add(path);
        if (path == ViewerAssets.manifestPath) return fixture.response;
        return http.Response.bytes(utf8.encode(revision), 200, headers: {
          'content-type': path == entry
              ? 'text/html'
              : path.endsWith('.js')
                  ? 'application/javascript'
                  : 'image/webp',
        });
      }));
      for (final path in paths) {
        expect(utf8.decode((await assets.read(path))!), revision);
      }
      expect(assets.networkBytes,
          fixture.bytes.length + revision.length * paths.length);
      assets.close();
    }
    expect(requests, [
      ViewerAssets.manifestPath,
      ...paths,
      ViewerAssets.manifestPath,
      ...paths
    ]);
  });
}
