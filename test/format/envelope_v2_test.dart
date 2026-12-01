import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt_shared_preferences/provider.dart';
import 'package:encrypt_shared_preferences/src/format/crypto.dart';
import 'package:encrypt_shared_preferences/src/format/envelope_v2.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final key = secureRandomBytes(32);
  final plaintext = Uint8List.fromList(utf8.encode('{"hello":"world"}'));

  Uint8List seal({int revision = 7, String store = 'default'}) =>
      EnvelopeV2.seal(
          key: key,
          keyVersion: 1,
          revision: revision,
          storeName: store,
          plaintext: plaintext);

  OpenedEnvelope open(Uint8List data, {String store = 'default'}) =>
      EnvelopeV2.open(data: data, storeName: store, keyFor: (_) => key);

  test('header layout matches the documented format', () {
    final data = seal(revision: 0x0102030405);
    expect(data.sublist(0, 4), utf8.encode('ESP2'));
    expect(data[4], 2);
    expect(data[5], 1);
    expect(data.sublist(6, 10), [0, 0, 0, 1]);
    expect(data.sublist(10, 18), [0, 0, 0, 1, 2, 3, 4, 5]);
    expect(data.length, 30 + plaintext.length + 16);
  });

  test('round-trips and exposes the revision', () {
    final opened = open(seal(revision: 42));
    expect(opened.plaintext, plaintext);
    expect(opened.header.revision, 42);
    expect(EnvelopeV2.readHeader(seal(revision: 9)).revision, 9);
  });

  test('every seal uses a fresh nonce', () {
    final nonces = {
      for (var i = 0; i < 50; i++) base64Encode(seal().sublist(18, 30))
    };
    expect(nonces, hasLength(50));
  });

  test('any modified byte fails authentication', () {
    final data = seal();
    // Bytes 0-5 are checked before decryption, so they raise format errors.
    for (var i = 6; i < data.length; i++) {
      final copy = Uint8List.fromList(data)..[i] ^= 0x01;
      expect(() => open(copy), throwsA(isA<StorageCorruptedException>()),
          reason: 'byte $i');
    }
  });

  test('an envelope cannot be opened as another store', () {
    expect(() => open(seal(store: 'a'), store: 'b'),
        throwsA(isA<StorageCorruptedException>()));
  });

  test('a wrong key fails authentication', () {
    final other = secureRandomBytes(32);
    expect(
        () => EnvelopeV2.open(
            data: seal(), storeName: 'default', keyFor: (_) => other),
        throwsA(isA<StorageCorruptedException>()));
  });

  test('unknown magic, version or algorithm is a format error', () {
    for (final (index, value) in [(0, 0x00), (4, 3), (5, 2)]) {
      final copy = Uint8List.fromList(seal())..[index] = value;
      expect(() => open(copy), throwsA(isA<StorageFormatException>()),
          reason: 'byte $index');
    }
  });

  test('truncated data is reported as corrupted', () {
    final data = seal();
    expect(() => open(data.sublist(0, 20)),
        throwsA(isA<StorageCorruptedException>()));
    expect(() => open(data.sublist(0, 40)),
        throwsA(isA<StorageCorruptedException>()));
  });
}
