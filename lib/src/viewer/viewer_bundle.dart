import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;

import 'viewer_manifest.dart';

/// V1 pack reader. Only returns files after authenticating the manifest and
/// validating every member. No network, UI, session cache or booking context.
abstract final class ViewerBundle {
  static Future<Map<String, Uint8List>> decode(
      Uint8List raw, ViewerTrust trust) async {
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
    // Hash large scenes off the UI thread. Publish nothing until the entire
    // pack passes verification, including textures that load after first paint.
    final args = (raw, manifest);
    return raw.length > 256 * 1024
        ? await compute(_unpack, args)
        : _unpack(args);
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
}
