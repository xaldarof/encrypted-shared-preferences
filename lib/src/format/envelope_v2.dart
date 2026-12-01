import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:pointycastle/api.dart' show InvalidCipherTextException;

import '../core/errors.dart';
import 'crypto.dart';

/// Ciphertext format v2, shared by the `dart` and `native` backends.
///
/// ```text
/// offset  bytes  field
///  0      4      magic "ESP2"
///  4      1      format version (2)
///  5      1      algorithm id (1 = AES-256-GCM)
///  6      4      key version, uint32 big-endian
/// 10      8      store revision, uint64 big-endian
/// 18     12      nonce
/// 30      n      ciphertext
/// 30+n   16      GCM tag
/// ```
///
/// The associated data is bytes 0-29 followed by the UTF-8 store name, so the
/// header, the revision and the store identity are all authenticated.
class EnvelopeV2 {
  EnvelopeV2._();

  static const List<int> magic = [0x45, 0x53, 0x50, 0x32]; // "ESP2"
  static const int formatVersion = 2;
  static const int algorithmAesGcm = 1;
  static const int headerLength = 18 + gcmNonceLength;

  /// Encrypts [plaintext] into a v2 envelope with a fresh random nonce.
  ///
  /// [nonceForTesting] fixes the nonce so tests can compare implementations
  /// byte for byte. Never pass it in production code: reusing a nonce with
  /// the same key breaks AES-GCM.
  static Uint8List seal({
    required Uint8List key,
    required int keyVersion,
    required int revision,
    required String storeName,
    required Uint8List plaintext,
    @visibleForTesting Uint8List? nonceForTesting,
  }) {
    final header = Uint8List(headerLength);
    header.setAll(0, magic);
    header[4] = formatVersion;
    header[5] = algorithmAesGcm;
    final view = ByteData.sublistView(header);
    view.setUint32(6, keyVersion);
    _setUint64(view, 10, revision);
    final nonce = nonceForTesting ?? secureRandomBytes(gcmNonceLength);
    if (nonce.length != gcmNonceLength) {
      throw ArgumentError.value(nonce.length, 'nonce length');
    }
    header.setAll(18, nonce);

    final body = aesGcm(
      encrypt: true,
      key: key,
      nonce: Uint8List.sublistView(header, 18, headerLength),
      aad: _aad(header, storeName),
      data: plaintext,
    );
    return Uint8List(headerLength + body.length)
      ..setAll(0, header)
      ..setAll(headerLength, body);
  }

  /// Decrypts a v2 envelope written for [storeName].
  ///
  /// [keyFor] returns the key for the envelope's key version.
  /// Throws [StorageFormatException] when the data is not a supported v2
  /// envelope and [StorageCorruptedException] when authentication fails.
  static OpenedEnvelope open({
    required Uint8List data,
    required String storeName,
    required Uint8List Function(int keyVersion) keyFor,
  }) {
    final header = readHeader(data);
    if (data.length < headerLength + gcmTagLength) {
      throw const StorageCorruptedException('envelope is truncated');
    }
    try {
      final plaintext = aesGcm(
        encrypt: false,
        key: keyFor(header.keyVersion),
        nonce: Uint8List.sublistView(data, 18, headerLength),
        aad: _aad(Uint8List.sublistView(data, 0, headerLength), storeName),
        data: Uint8List.sublistView(data, headerLength),
      );
      return OpenedEnvelope(header, plaintext);
    } on InvalidCipherTextException {
      throw const StorageCorruptedException(
          'authentication failed: wrong key, wrong store or modified data');
    }
  }

  /// Reads the unencrypted header fields without decrypting.
  static EnvelopeHeader readHeader(Uint8List data) {
    if (data.length < headerLength) {
      throw const StorageCorruptedException('envelope is truncated');
    }
    for (var i = 0; i < magic.length; i++) {
      if (data[i] != magic[i]) {
        throw const StorageFormatException('not an ESP2 envelope');
      }
    }
    if (data[4] != formatVersion) {
      throw StorageFormatException(
          'format version ${data[4]} is not supported by this release');
    }
    if (data[5] != algorithmAesGcm) {
      throw StorageFormatException('algorithm ${data[5]} is not supported');
    }
    final view = ByteData.sublistView(data);
    return EnvelopeHeader(
      keyVersion: view.getUint32(6),
      revision: _getUint64(view, 10),
    );
  }

  static Uint8List _aad(Uint8List header, String storeName) {
    final name = utf8.encode(storeName);
    return Uint8List(headerLength + name.length)
      ..setAll(0, Uint8List.sublistView(header, 0, headerLength))
      ..setAll(headerLength, name);
  }

  // Two 32-bit halves: ByteData.setUint64 is not supported on the web.
  static void _setUint64(ByteData view, int offset, int value) {
    if (value < 0) throw ArgumentError.value(value, 'revision');
    view.setUint32(offset, value ~/ 0x100000000);
    view.setUint32(offset + 4, value % 0x100000000);
  }

  static int _getUint64(ByteData view, int offset) =>
      view.getUint32(offset) * 0x100000000 + view.getUint32(offset + 4);
}

/// Header fields readable without the key.
class EnvelopeHeader {
  final int keyVersion;
  final int revision;

  const EnvelopeHeader({required this.keyVersion, required this.revision});
}

/// A decrypted envelope.
class OpenedEnvelope {
  final EnvelopeHeader header;
  final Uint8List plaintext;

  const OpenedEnvelope(this.header, this.plaintext);
}
