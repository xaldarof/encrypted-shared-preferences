import 'dart:typed_data';

import 'package:encrypt_shared_preferences/src/format/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/api.dart' show InvalidCipherTextException;

Uint8List _hex(String s) => Uint8List.fromList([
      for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)
    ]);

String _toHex(List<int> b) =>
    b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();

void main() {
  test('HKDF-SHA256 matches RFC 5869 test case 1', () {
    final okm = hkdfSha256(
      ikm: _hex('0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b'),
      salt: _hex('000102030405060708090a0b0c'),
      info: _hex('f0f1f2f3f4f5f6f7f8f9'),
      length: 42,
    );
    expect(
        _toHex(okm),
        '3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf'
        '34007208d5b887185865');
  });

  // McGrew & Viega, "The Galois/Counter Mode of Operation", test cases 13-14.
  test('AES-256-GCM matches GCM spec test case 13 (empty plaintext)', () {
    final out = aesGcm(
        encrypt: true,
        key: Uint8List(32),
        nonce: Uint8List(12),
        aad: Uint8List(0),
        data: Uint8List(0));
    expect(_toHex(out), '530f8afbc74536b9a963b4f1c4cb738b');
  });

  test('AES-256-GCM matches GCM spec test case 14', () {
    final out = aesGcm(
        encrypt: true,
        key: Uint8List(32),
        nonce: Uint8List(12),
        aad: Uint8List(0),
        data: Uint8List(16));
    expect(_toHex(out),
        'cea7403d4d606b6e074ec5d3baf39d18' 'd0d1c8a799996bf0265b98b5d48ab919');
  });

  test('AES-256-GCM rejects a modified tag', () {
    final key = secureRandomBytes(32);
    final nonce = secureRandomBytes(12);
    final aad = Uint8List.fromList([1, 2, 3]);
    final sealed = aesGcm(
        encrypt: true, key: key, nonce: nonce, aad: aad, data: Uint8List(5));
    sealed[sealed.length - 1] ^= 1;
    expect(
        () => aesGcm(
            encrypt: false, key: key, nonce: nonce, aad: aad, data: sealed),
        throwsA(isA<InvalidCipherTextException>()));
  });

  test('derived keys differ per store and per secret', () {
    final a = deriveDartBackendKey('a-secret-of-16+chars', 'default');
    final b = deriveDartBackendKey('a-secret-of-16+chars', 'other');
    final c = deriveDartBackendKey('another-secret-16+chars', 'default');
    expect(a, hasLength(32));
    expect(a, isNot(b));
    expect(a, isNot(c));
    expect(deriveDartBackendKey('a-secret-of-16+chars', 'default'), a);
  });
}
