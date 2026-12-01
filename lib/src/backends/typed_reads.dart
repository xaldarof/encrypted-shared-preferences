import '../format/payload.dart';

/// Read rules shared by the `dart` and `native` backends.

Never _wrongType(String key, StoredEntry entry, String expected) =>
    throw StateError(
        'Key "$key" holds a ${entry.type.name} value, not $expected.');

/// The value of [entry] if it has [type]; [defaultValue] if absent.
/// Throws [StateError] on a type mismatch.
T? typedRead<T>(StoredEntry? entry, String key, ValueType type, String expected,
    T? defaultValue) {
  if (entry == null) return defaultValue;
  if (entry.type == ValueType.legacyString && type != ValueType.stringList) {
    return _legacyCoerce(entry.value as String, type) as T;
  }
  if (entry.type != type) _wrongType(key, entry, expected);
  return entry.dartValue as T;
}

/// 1.x's read rules for a value whose type was never stored.
Object _legacyCoerce(String value, ValueType type) => switch (type) {
      ValueType.integer => int.parse(value),
      ValueType.decimal => double.parse(value),
      ValueType.boolean => value == 'true',
      _ => value,
    };

/// The 1.x `get()` view of a value: its string form. Lists have none.
String? stringForm(StoredEntry? entry, String key, String? defaultValue) {
  if (entry == null) return defaultValue;
  if (entry.type == ValueType.stringList) {
    _wrongType(key, entry, 'a scalar value');
  }
  return entry.value as String;
}

/// Checks a `setMap` argument: every value non-null.
Map<String, Object> checkedMap(Map<String, dynamic> map) => {
      for (final MapEntry(:key, :value) in map.entries)
        key: value ??
            (throw ArgumentError.value(
                null, 'map["$key"]', 'must not be null')),
    };
