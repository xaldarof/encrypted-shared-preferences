import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/digests/sha256.dart';

import '../core/errors.dart';

/// The type of a stored value. Persisted as a one-letter tag.
enum ValueType {
  string('s'),
  integer('i'),
  decimal('d'),
  boolean('b'),
  stringList('l'),

  /// A value migrated from 1.x without a type hint. 1.x stored every scalar
  /// as an encrypted string, so the type is unknown; typed getters coerce it
  /// exactly as 1.x did (`int.parse`, `double.parse`, `== "true"`).
  legacyString('g');

  final String tag;

  const ValueType(this.tag);

  static ValueType fromTag(String tag) {
    for (final type in values) {
      if (type.tag == tag) return type;
    }
    throw StorageFormatException('unknown value type "$tag"');
  }
}

/// One stored value with its type and the revision of its last change.
///
/// [value] is a `String` for scalar types (numbers and booleans in their
/// `toString()` form, so no precision is lost on any platform) and a
/// `List<String>` for [ValueType.stringList].
class StoredEntry {
  final ValueType type;
  final Object value;
  final int revision;

  const StoredEntry(this.type, this.value, this.revision);

  /// Builds an entry from a Dart value, or throws [ArgumentError] for a type
  /// the store cannot hold.
  factory StoredEntry.of(Object value, int revision) {
    return switch (value) {
      String() => StoredEntry(ValueType.string, value, revision),
      int() => StoredEntry(ValueType.integer, value.toString(), revision),
      double() => StoredEntry(ValueType.decimal, value.toString(), revision),
      bool() => StoredEntry(ValueType.boolean, value.toString(), revision),
      List<String>() =>
        StoredEntry(ValueType.stringList, List<String>.of(value), revision),
      _ => throw ArgumentError.value(value.runtimeType, 'value',
          'must be String, int, double, bool or List<String>'),
    };
  }

  /// Same type and value, ignoring revision.
  bool sameContent(StoredEntry other) {
    if (other.type != type) return false;
    if (type == ValueType.stringList) {
      final a = value as List<String>, b = other.value as List<String>;
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
      }
      return true;
    }
    return value == other.value;
  }

  /// The value as the Dart type it was written with.
  Object get dartValue => switch (type) {
        ValueType.string => value as String,
        ValueType.integer => int.parse(value as String),
        ValueType.decimal => double.parse(value as String),
        ValueType.boolean => value == 'true',
        ValueType.stringList => List<String>.of(value as List<String>),
        ValueType.legacyString => value as String,
      };
}

/// Encodes and decodes the plaintext inside an envelope: UTF-8 JSON of the
/// form `{"v":1,"e":{"<key>":{"t":"s","v":"...","r":3}}}`.
///
/// Readers reject an unknown payload version or value type instead of
/// skipping it, so data written by a newer release is never dropped and
/// overwritten.
class PayloadCodec {
  PayloadCodec._();

  static const int version = 1;

  static Uint8List encode(Map<String, StoredEntry> entries) {
    final json = <String, Object>{
      'v': version,
      'e': {
        for (final MapEntry(:key, value: entry) in entries.entries)
          key: {'t': entry.type.tag, 'v': entry.value, 'r': entry.revision},
      },
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(json)));
  }

  static Map<String, StoredEntry> decode(Uint8List bytes) {
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const StorageCorruptedException('payload is not valid JSON');
    }
    if (json is! Map<String, dynamic>) {
      throw const StorageCorruptedException('payload is not an object');
    }
    if (json['v'] != version) {
      throw StorageFormatException(
          'payload version ${json['v']} is not supported by this release');
    }
    final entries = json['e'];
    if (entries is! Map<String, dynamic>) {
      throw const StorageCorruptedException('payload has no entries');
    }
    final result = <String, StoredEntry>{};
    for (final MapEntry(:key, :value) in entries.entries) {
      if (value is! Map<String, dynamic>) {
        throw const StorageCorruptedException('malformed entry');
      }
      final tag = value['t'];
      final raw = value['v'];
      final revision = value['r'];
      if (tag is! String || revision is! int) {
        throw const StorageCorruptedException('malformed entry');
      }
      final type = ValueType.fromTag(tag);
      final Object entryValue;
      if (type == ValueType.stringList) {
        if (raw is! List || raw.any((e) => e is! String)) {
          throw const StorageCorruptedException('malformed list entry');
        }
        entryValue = List<String>.from(raw);
      } else {
        if (raw is! String) {
          throw const StorageCorruptedException('malformed entry');
        }
        entryValue = raw;
      }
      result[key] = StoredEntry(type, entryValue, revision);
    }
    return result;
  }
}

/// SHA-256 of a value's canonical form, computed identically in Dart, Kotlin
/// and Swift to verify migrated data: the UTF-8 type tag, a 0 byte, then the
/// UTF-8 scalar, or for a list each item as a 4-byte big-endian length and
/// its UTF-8 bytes. Lower-case hex.
String valueDigest(StoredEntry entry) {
  final bytes = BytesBuilder(copy: false)
    ..add(utf8.encode(entry.type.tag))
    ..addByte(0);
  if (entry.type == ValueType.stringList) {
    for (final item in entry.value as List<String>) {
      final encoded = utf8.encode(item);
      bytes.add((ByteData(4)..setUint32(0, encoded.length)).buffer.asUint8List());
      bytes.add(encoded);
    }
  } else {
    bytes.add(utf8.encode(entry.value as String));
  }
  final hash = SHA256Digest().process(bytes.takeBytes());
  return hash.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}
