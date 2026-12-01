import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Length in bytes of an AES-256 key.
const int aes256KeyLength = 32;

/// Length in bytes of an AES-GCM nonce.
const int gcmNonceLength = 12;

/// Length in bytes of an AES-GCM authentication tag.
const int gcmTagLength = 16;

final Random _random = Random.secure();

/// [length] bytes from the platform's cryptographically secure generator.
Uint8List secureRandomBytes(int length) {
  final bytes = Uint8List(length);
  for (var i = 0; i < length; i++) {
    bytes[i] = _random.nextInt(256);
  }
  return bytes;
}

/// HKDF-SHA256 (RFC 5869).
Uint8List hkdfSha256({
  required Uint8List ikm,
  required Uint8List salt,
  required Uint8List info,
  required int length,
}) {
  final kdf = HKDFKeyDerivator(SHA256Digest())
    ..init(HkdfParameters(ikm, length, salt, info));
  final out = Uint8List(length);
  kdf.deriveKey(null, 0, out, 0);
  return out;
}

/// The AES-256 key the `dart` backend uses for [storeName], derived from the
/// developer-supplied [secret]. Different stores get unrelated keys.
Uint8List deriveDartBackendKey(String secret, String storeName) => hkdfSha256(
      ikm: Uint8List.fromList(utf8.encode(secret)),
      salt: Uint8List.fromList(
          utf8.encode('encrypt_shared_preferences/dart-backend/v2')),
      info: Uint8List.fromList(utf8.encode('store:$storeName')),
      length: aes256KeyLength,
    );

/// AES-GCM with a 128-bit tag. Encrypting returns ciphertext followed by the
/// tag. Decrypting checks the tag and throws [InvalidCipherTextException]
/// when it does not match.
Uint8List aesGcm({
  required bool encrypt,
  required Uint8List key,
  required Uint8List nonce,
  required Uint8List aad,
  required Uint8List data,
}) {
  final cipher = GCMBlockCipher(AESEngine())
    ..init(encrypt,
        AEADParameters(KeyParameter(key), gcmTagLength * 8, nonce, aad));
  return cipher.process(data);
}
