import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';

/// Trust anchors are part of the app build. A response can select a pinned
/// public key by its fingerprint, but can never provide a new public key.
class ViewerTrust {
  const ViewerTrust({
    this.current = const String.fromEnvironment('VIEWER_PUBLIC_KEY',
        defaultValue: Config.viewerPublicKey),
    this.next = const String.fromEnvironment('VIEWER_NEXT_PUBLIC_KEY'),
    this.minimumVersion = const int.fromEnvironment('VIEWER_MIN_VERSION',
        defaultValue: Config.viewerMinVersion),
  });

  final String current, next;
  final int minimumVersion;
  bool get configured => current.isNotEmpty && minimumVersion > 0;

  static const _record = 'ticketing.viewer.v1.release';
  static final _path = RegExp(
      r'^/viewer/v1/(?:[a-zA-Z0-9_-]+/)*[a-zA-Z0-9_.-]+\.(html|js|mjs|json|css|webp|png|jpg|jpeg)$');
  static final _hash = RegExp(r'^[a-f0-9]{64}$');
  static Future<void> _queue = Future.value();

  // Serialize concurrent map opens. Persist version and digest together across
  // key rotations. An existing release number may never identify new bytes.
  Future<void> _remember(int version, String digest) {
    final update = _queue.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final last = prefs.getString(_record);
      final value = '$version:$digest';
      if (last == value) return;
      if (last != null) {
        final parts = last.split(':');
        if (parts.length != 2 ||
            !_hash.hasMatch(parts.last) ||
            version <= int.parse(parts.first)) {
          throw const FormatException('viewer rollback');
        }
      }
      if (!await prefs.setString(_record, value)) {
        throw const FormatException('viewer storage');
      }
    });
    _queue = update.catchError((Object _) {});
    return update;
  }

  Future<ViewerManifest> verify(Uint8List bytes) async {
    if (!configured || bytes.length > 65536) {
      throw const FormatException('viewer config');
    }
    final envelope = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final payload = base64.decode(envelope['payload'] as String);
    final signature = base64.decode(envelope['signature'] as String);
    final pin = [current, if (next.isNotEmpty) next]
        .map(base64.decode)
        .firstWhere((key) =>
            key.length == 32 &&
            sha256.convert(key).toString() == envelope['keyId']);
    if (signature.length != 64 ||
        !await Ed25519().verify(payload,
            signature: Signature(signature,
                publicKey: SimplePublicKey(pin, type: KeyPairType.ed25519)))) {
      throw const FormatException('viewer signature');
    }

    // Verify the exact bytes from the signer before parsing any signed fields.
    final data = jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
    final version = data['version'] as int;
    final issued = data['issuedAt'] as int;
    final expires = data['expiresAt'] as int;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final files = data['files'] as Map<String, dynamic>;
    if (data['scope'] != 'ticketing/viewer/v1' ||
        version < minimumVersion ||
        version > 9007199254740991 ||
        issued > now + 300 ||
        expires <= now ||
        expires <= issued ||
        expires - issued > 90 * 86400 ||
        files.length > 64 ||
        !files.containsKey('/viewer/v1/index.html')) {
      throw const FormatException('invalid viewer release');
    }
    final approved = <String, ({int size, String hash})>{};
    for (final item in files.entries) {
      final path = item.key;
      final size = item.value['size'] as int;
      final hash = item.value['sha256'] as String;
      if (!_path.hasMatch(path) ||
          path.contains('..') ||
          path == '/viewer/v1/manifest.json' ||
          size < 1 ||
          size > 4 * 1024 * 1024 ||
          !_hash.hasMatch(hash)) {
        throw const FormatException('invalid viewer file');
      }
      approved[path] = (size: size, hash: hash);
    }
    await _remember(version, sha256.convert(payload).toString());
    return ViewerManifest._(approved, expires);
  }
}

class ViewerManifest {
  ViewerManifest._(this._files, this._expires);
  final Map<String, ({int size, String hash})> _files;
  final int _expires;

  int? sizeOf(String path) => _files[path]?.size;

  bool accepts(String path, Uint8List bytes) {
    final expected = _files[path];
    return expected != null &&
        DateTime.now().millisecondsSinceEpoch ~/ 1000 < _expires &&
        expected.size == bytes.length &&
        expected.hash == sha256.convert(bytes).toString();
  }
}
