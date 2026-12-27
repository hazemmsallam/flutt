import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;
import 'package:ticketing_mobile/src/widgets/viewer_manifest.dart';

class SignedFixture {
  SignedFixture(this.pin, this.bytes);
  final String pin;
  final Uint8List bytes;
  ViewerTrust get trust => ViewerTrust(current: pin);
  http.Response get response => http.Response.bytes(bytes, 200,
      headers: {'content-type': 'application/json'});
}

Future<SignedFixture> signedFiles(Map<String, String> files,
    {int version = 1,
    SimpleKeyPair? signer,
    int? expiresAt,
    String scope = 'ticketing/viewer/v1'}) async {
  final algorithm = Ed25519();
  final pair = signer ?? await algorithm.newKeyPair();
  final public = (await pair.extractPublicKey()).bytes;
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final payload = utf8.encode(jsonEncode({
    'scope': scope,
    'version': version,
    'issuedAt': now - 60,
    'expiresAt': expiresAt ?? now + 86400,
    'files': files.map((path, text) {
      final bytes = utf8.encode(text);
      return MapEntry(path,
          {'size': bytes.length, 'sha256': sha256.convert(bytes).toString()});
    })
  }));
  final signature = await algorithm.sign(payload, keyPair: pair);
  return SignedFixture(
      base64.encode(public),
      utf8.encode(jsonEncode({
        'keyId': sha256.convert(public).toString(),
        'payload': base64.encode(payload),
        'signature': base64.encode(signature.bytes)
      })));
}
