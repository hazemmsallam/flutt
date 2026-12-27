import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ticketing_mobile/src/widgets/viewer_assets.dart';
import 'package:ticketing_mobile/src/models/seat_map.dart';
import 'signed_fixture.dart';

const entry = '/viewer/v1/index.html';
const bridge = '/viewer/v1/bridge.js';
const styles = '/viewer/v1/viewer.css';
const files = {entry: 'html', styles: 'css', bridge: 'javascript'};

Uint8List pack(Uint8List manifest, List<String> paths) {
  final output = BytesBuilder();
  final header = ByteData(10)
    ..setUint32(0, 0x54564231)
    ..setUint32(4, manifest.length)
    ..setUint16(8, paths.length);
  output.add(header.buffer.asUint8List());
  output.add(manifest);
  for (final path in paths) {
    final name = utf8.encode(path);
    output.add((ByteData(2)..setUint16(0, name.length)).buffer.asUint8List());
    output.add(name);
    output.add(utf8.encode(files[path] ?? 'unknown'));
  }
  return output.takeBytes();
}

http.Response response(Uint8List raw) => http.Response.bytes(raw, 200,
    headers: {'content-type': 'application/octet-stream'});

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('price preview carries profile before the seats arrive', () {
    final map = SeatMap.fromJson({
      'eventId': 6,
      'hallName': 'Test',
      'seats': null,
      'viewerBundle': 'stadium',
      'seatMap3d': true,
      'totalSeats': 0,
      'availableCount': 0,
      'reservedCount': 0,
      'bookedCount': 0,
      'sections': []
    });
    expect(map.complete, isFalse);
    expect(map.viewerBundle, 'stadium');
  });
  test(
      'a preloaded pack satisfies concurrent and repeated reads with one GET per session',
      () async {
    final signed = await signedFiles(files,
        version:
            const int.fromEnvironment('VIEWER_MIN_VERSION', defaultValue: 1));
    final raw = pack(signed.bytes, files.keys.toList());
    var calls = 0;
    for (var session = 1; session <= 2; session++) {
      final loader = ViewerAssets('https://example.org', entry,
          bundle: 'plan', trust: signed.trust, client: MockClient((req) async {
        calls++;
        expect(req.url.path, '/viewer/v1/bundles/plan.bin');
        expect(req.method, 'GET');
        expect(req.headers['Authorization'], isNull);
        return response(raw);
      }));
      loader.preload();
      final reads = await Future.wait([
        for (final path in [...files.keys, entry]) loader.read(path)
      ]);
      expect(reads.map((b) => utf8.decode(b!)), [...files.values, 'html']);
      expect(await loader.read('/viewer/v1/viewer.js'), isNull);
      expect(calls, session);
      expect(loader.networkBytes, raw.length);
      loader.close();
      expect(await loader.read(entry), isNull);
    }
  });
  test(
      'reject the whole bundle on late corruption, wrong key, duplicate, truncation or unsigned content',
      () async {
    final signed = await signedFiles(files,
        version:
            const int.fromEnvironment('VIEWER_MIN_VERSION', defaultValue: 1));
    final raw = pack(signed.bytes, files.keys.toList());
    final changed = Uint8List.fromList(raw);
    changed.last ^= 1;
    for (final invalid in [
      changed,
      pack(
          (await signedFiles(files,
                  version: const int.fromEnvironment('VIEWER_MIN_VERSION',
                      defaultValue: 1)))
              .bytes,
          files.keys.toList()),
      pack(signed.bytes, [...files.keys, styles]),
      pack(signed.bytes, [...files.keys, '/viewer/v1/unsafe.js']),
      raw.sublist(0, raw.length - 1),
      Uint8List.fromList([...raw, 1]),
      Uint8List(0),
      pack(signed.bytes, [entry, bridge])
    ]) {
      var calls = 0;
      final loader = ViewerAssets('https://example.org', entry,
          bundle: 'plan', trust: signed.trust, client: MockClient((req) async {
        calls++;
        return response(invalid);
      }));
      expect(await loader.read(entry), isNull);
      expect(await loader.read(bridge), isNull);
      expect(calls, 1);
      loader.close();
    }
  });
  test('profile cannot inject a new path or query', () async {
    final signed = await signedFiles(files,
        version:
            const int.fromEnvironment('VIEWER_MIN_VERSION', defaultValue: 1));
    var calls = 0;
    final loader = ViewerAssets('https://example.org', entry,
        bundle: '../plan?x', trust: signed.trust, client: MockClient((_) async {
      calls++;
      return response(signed.bytes);
    }));
    expect(await loader.read(entry), isNull);
    expect(calls, 0);
    loader.close();
  });
  const dir = String.fromEnvironment('VIEWER_TEST_DIR');
  if (dir.isNotEmpty) {
    test('decode and authenticate every generated Node release pack', () async {
      for (final profile in [
        'plan',
        'standard',
        'custom',
        'auditorium',
        'roman',
        'ballroom',
        'stadium',
        'custom-stadium',
        'custom-hall'
      ]) {
        final raw = File('$dir/bundles/$profile.bin').readAsBytesSync();
        var calls = 0;
        final loader = ViewerAssets('https://example.org', entry,
            bundle: profile, client: MockClient((req) async {
          calls++;
          return response(raw);
        }));
        for (final path in [
          entry,
          styles,
          bridge,
          if (profile != 'plan') '/viewer/v1/mobile-core.js'
        ]) {
          expect(await loader.read(path),
              File('$dir/${path.split('/').last}').readAsBytesSync(),
              reason: profile);
        }
        expect(calls, 1);
        loader.close();
      }
    });
  }
}
