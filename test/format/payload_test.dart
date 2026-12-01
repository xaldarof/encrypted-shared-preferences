import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt_shared_preferences/provider.dart';
import 'package:encrypt_shared_preferences/src/format/payload.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  kotlinCrossCheck();
  swiftCrossCheck();

  test('every supported value round-trips with its type', () {
    final values = <String, Object>{
      'string': 'hello',
      'empty': '',
      'spaces': '   ',
      'unicode': 'Привет, 世界 🙂',
      'int': 42,
      'negative': -7,
      'big': 9007199254740993,
      'double': 1.5,
      'whole double': 2.0,
      'nan': double.nan,
      'infinity': double.infinity,
      'true': true,
      'false': false,
      'list': ['a', '', ' b '],
      'empty list': <String>[],
    };
    final entries = {
      for (final MapEntry(:key, :value) in values.entries)
        key: StoredEntry.of(value, 3),
    };
    final decoded = PayloadCodec.decode(PayloadCodec.encode(entries));
    expect(decoded.keys, values.keys);
    for (final MapEntry(:key, :value) in values.entries) {
      final got = decoded[key]!.dartValue;
      expect(got.runtimeType, value.runtimeType, reason: key);
      if (value is double && value.isNaN) {
        expect((got as double).isNaN, isTrue);
      } else {
        expect(got, value, reason: key);
      }
      expect(decoded[key]!.revision, 3);
    }
  });

  test('unsupported value types are rejected', () {
    expect(() => StoredEntry.of(DateTime(2026), 1), throwsArgumentError);
    expect(() => StoredEntry.of(<int>[1], 1), throwsArgumentError);
  });

  Uint8List json(Object value) =>
      Uint8List.fromList(utf8.encode(jsonEncode(value)));

  test('data from a newer release is refused, not skipped', () {
    expect(() => PayloadCodec.decode(json({'v': 2, 'e': {}})),
        throwsA(isA<StorageFormatException>()));
    expect(
        () => PayloadCodec.decode(json({
              'v': 1,
              'e': {
                'k': {'t': 'x', 'v': '1', 'r': 1}
              }
            })),
        throwsA(isA<StorageFormatException>()));
  });

  test('malformed payloads are reported as corrupted', () {
    for (final bad in [
      Uint8List.fromList(utf8.encode('not json')),
      json([1, 2]),
      json({'v': 1}),
      json({
        'v': 1,
        'e': {
          'k': {'t': 's', 'v': 1, 'r': 1}
        }
      }),
      json({
        'v': 1,
        'e': {
          'k': {
            't': 'l',
            'v': [1],
            'r': 1
          }
        }
      }),
    ]) {
      expect(() => PayloadCodec.decode(bad),
          throwsA(isA<StorageCorruptedException>()));
    }
  });
}

// Produced by `Payload.encode` in the Android engine (see EnvelopeTest.kt):
// different key order and Kotlin's double formatting.
const _kotlinPayload =
    '{"e":{"path":{"r":1,"t":"s","v":"a/b"},"big":{"r":2,"t":"d","v":"1.0E7"},'
    '"n":{"r":2,"t":"i","v":"-7"}},"v":1}';

void kotlinCrossCheck() {
  test('decodes a payload written by the Android engine', () {
    final entries =
        PayloadCodec.decode(Uint8List.fromList(utf8.encode(_kotlinPayload)));
    expect(entries['path']!.dartValue, 'a/b');
    expect(entries['big']!.dartValue, 1.0e7);
    expect(entries['n']!.dartValue, -7);
    expect(entries['n']!.revision, 2);
  });
}

// Shape produced by `Payload.encode` in the iOS engine (JSONSerialization):
// escaped slashes and Swift's double formatting.
const _swiftPayload =
    r'{"e":{"big":{"r":2,"t":"d","v":"1e+16"},"nan":{"r":2,"t":"d","v":"NaN"},'
    r'"path":{"r":1,"t":"s","v":"a\/b"}},"v":1}';

void swiftCrossCheck() {
  test('decodes a payload written by the iOS engine', () {
    final entries =
        PayloadCodec.decode(Uint8List.fromList(utf8.encode(_swiftPayload)));
    expect(entries['path']!.dartValue, 'a/b');
    expect(entries['big']!.dartValue, 1e16);
    expect((entries['nan']!.dartValue as double).isNaN, isTrue);
  });
}
