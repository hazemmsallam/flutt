import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ticketing_mobile/src/widgets/viewer_assets.dart';
import 'package:ticketing_mobile/src/widgets/viewer_manifest.dart';

import 'signed_fixture.dart';

void main() {
  test('unauthorized signing key cannot replace or lock out a trusted viewer',
      () async {
    SharedPreferences.setMockInitialValues({});
    const entry = '/viewer/v1/index.html';
    const script = '/viewer/v1/viewer.js';
    const dir = String.fromEnvironment('VIEWER_TEST_DIR');
    final Uint8List original;
    final ViewerTrust trust;
    final Uint8List html;
    if (dir.isEmpty) {
      final fixture = await signedFiles({entry: 'html', script: 'js'});
      original = fixture.bytes;
      trust = fixture.trust;
      html = utf8.encode('html');
    } else {
      trust = const ViewerTrust();
      original = await File('$dir/manifest.json').readAsBytes();
      html = await File('$dir/index.html').readAsBytes();
    }

    // Use a throwaway key to sign a higher release of the same distribution.
    // Neither the real signing key nor the live service is needed.
    final envelope = jsonDecode(utf8.decode(original));
    final payload = jsonDecode(utf8.decode(base64.decode(envelope['payload'])));
    final key = await Ed25519().newKeyPair();
    final otherId =
        sha256.convert((await key.extractPublicKey()).bytes).toString();
    expect(otherId, isNot(envelope['keyId']));
    payload['version'] += 1;
    final bytes = utf8.encode(jsonEncode(payload));
    final signature = await Ed25519().sign(bytes, keyPair: key);
    expect(await Ed25519().verify(bytes, signature: signature), isTrue);
    final replacement = utf8.encode(jsonEncode({
      'payload': base64.encode(bytes),
      'signature': base64.encode(signature.bytes),
      'keyId': otherId,
    }));

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final paths = <String>[];
    var served = original;
    server.listen((request) async {
      final path = request.uri.path;
      paths.add(path);
      final response = request.response;
      if (path == ViewerAssets.manifestPath) {
        response.headers.contentType = ContentType.json;
        response.add(served);
      } else if (path == entry) {
        response.headers.contentType = ContentType.html;
        response.add(html);
      } else {
        response.statusCode = HttpStatus.notFound;
      }
      await response.close();
    });

    ViewerAssets openMap(Uint8List manifest) {
      paths.clear();
      served = manifest;
      final viewer =
          ViewerAssets('http://127.0.0.1:${server.port}', entry, trust: trust);
      addTearDown(viewer.close);
      return viewer;
    }

    expect(await openMap(original).read(entry), orderedEquals(html));
    expect(paths, [ViewerAssets.manifestPath, entry]);
    final blocked = openMap(replacement);
    expect(await Future.wait([blocked.read(entry), blocked.read(script)]),
        [null, null]);
    expect(paths, [ViewerAssets.manifestPath]);
    expect(blocked.debugSummary, contains('firstFileError=untrusted-release'));
    expect(await openMap(original).read(entry), orderedEquals(html));
    expect(paths, [ViewerAssets.manifestPath, entry]);
  });
}
