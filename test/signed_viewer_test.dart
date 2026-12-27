import 'dart:convert';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ticketing_mobile/src/widgets/viewer_assets.dart';
import 'package:ticketing_mobile/src/widgets/viewer_manifest.dart';
import 'signed_fixture.dart';

void main() {
  const index = '/viewer/v1/index.html', script = '/viewer/v1/viewer.js';
  const files = {index: 'index', script: 'script'};
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
      'reject invalid signatures and untrusted or missing keys before any HTML',
      () async {
    final valid = await signedFiles(files);
    final other = await signedFiles(files);
    for (final field in ['signature', 'payload', 'key', 'missing']) {
      final envelope = jsonDecode(utf8.decode(valid.bytes));
      if (field == 'signature' || field == 'payload') {
        final changed = base64.decode(envelope[field]);
        changed[0] ^= 1;
        envelope[field] = base64.encode(changed);
      }
      final requests = <String>[];
      final viewer = ViewerAssets('https://venue.example', index,
          trust: field == 'key'
              ? other.trust
              : field == 'missing'
                  ? const ViewerTrust(current: '')
                  : valid.trust, client: MockClient((req) async {
        requests.add(req.url.path);
        return http.Response(jsonEncode(envelope), 200,
            headers: {'content-type': 'application/json'});
      }));
      addTearDown(viewer.close);
      expect(await viewer.read(index), isNull);
      expect(requests, field == 'missing' ? [] : [ViewerAssets.manifestPath]);
    }
  });

  test(
      'concurrent assets use one manifest and reject changed or unsigned content',
      () async {
    final signed = await signedFiles(files);
    final requests = <String>[];
    final viewer = ViewerAssets('https://venue.example', index,
        trust: signed.trust, client: MockClient((req) async {
      final path = req.url.path;
      requests.add(path);
      if (path == ViewerAssets.manifestPath) return signed.response;
      return http.Response(path == index ? 'index' : 'scripT', 200, headers: {
        'content-type': path == index ? 'text/html' : 'text/javascript'
      });
    }));
    addTearDown(viewer.close);
    final results = await Future.wait([
      viewer.read(index),
      viewer.read(script),
      viewer.read('/viewer/v1/extra.js')
    ]);
    expect(utf8.decode(results.first!), 'index');
    expect(results.skip(1), everyElement(isNull));
    expect(requests, [ViewerAssets.manifestPath, index, script]);
  });

  test('rotation preserves the release floor and rejects equivocation',
      () async {
    final oldKey = await Ed25519().newKeyPair();
    final old = await signedFiles(files, signer: oldKey);
    final newer = await signedFiles(files, version: 2);
    final trust = ViewerTrust(current: old.pin, next: newer.pin);
    await trust.verify(old.bytes);
    await trust.verify(newer.bytes);
    await newer.trust.verify(newer.bytes);
    await expectLater(old.trust.verify(old.bytes), throwsFormatException);
    final clash =
        await signedFiles({index: 'changed'}, version: 2, signer: oldKey);
    await expectLater(trust.verify(clash.bytes), throwsFormatException);
    await trust.verify(newer.bytes);
  });

  test(
      'block expired, wrong scope, malformed and pre-install downgrade releases',
      () async {
    final old = await signedFiles(files);
    await expectLater(
        ViewerTrust(current: old.pin, minimumVersion: 2).verify(old.bytes),
        throwsFormatException);
    for (final bad in [
      await signedFiles(files, expiresAt: 1),
      await signedFiles(files, scope: 'other'),
      await signedFiles({...files, '/viewer/v1/../wrong.js': 'unsafe'})
    ]) {
      await expectLater(bad.trust.verify(bad.bytes), throwsFormatException);
    }
    await expectLater(
        old.trust.verify(Uint8List(65537)), throwsFormatException);
  });
}
