import 'dart:async';

import '../core/backend.dart';
import '../core/native_options.dart';
import '../core/storage_event.dart';
import '../format/payload.dart';
import '../native/event_pump.dart';
import '../native/generated/esp_api.g.dart';
import '../native/native_client.dart';
import 'typed_reads.dart';

/// Store name used by the facades until named stores are added.
const String nativeDefaultStore = 'default';

/// A backend holding resources (event subscriptions) that must be released
/// when the facade is initialised again.
abstract interface class ClosableBackend {
  Future<void> close();
}

/// A backend that can re-encrypt its data under a new key.
abstract interface class RotatableBackend {
  Future<NativeRotationResult> rotateKey();
}

Map<String, StoredEntry> _entriesOf(Map<String, Object> values) => {
      for (final MapEntry(:key, :value) in values.entries) key: StoredEntry.of(value, 0),
    };

/// [StorageBackend.native] for the sync facade.
///
/// Synchronous getters need the values in Dart, so this backend keeps a
/// decrypted copy of the store, loaded at open. Local writes update the copy
/// at once; while they are in flight, refreshes never overwrite them. Every
/// observer notification, including for this engine's own writes, comes from
/// the native event stream through [NativeEventPump], so events arrive in
/// revision order, and changes made elsewhere (other engines, native code)
/// refresh the copy before observers hear of them.
class NativeSyncBackend
    implements SyncStorageBackend, ClosableBackend, EventPumpTarget, RotatableBackend {
  final NativeStoreClient _client;
  final StorageChangeCallback? _onChange;
  final Map<String, StoredEntry> _cache;
  final int _initialRevision;
  late final NativeEventPump _pump;

  /// Writes sent but not yet committed, per key. Refreshes skip these keys so
  /// a stale native value never replaces a newer local one.
  final Map<String, int> _pending = {};

  NativeSyncBackend._(this._client, this._onChange, this._cache, this._initialRevision) {
    _pump = NativeEventPump(_client, this, _initialRevision)..start();
  }

  static Future<NativeSyncBackend> open(
      {StorageChangeCallback? onChange, NativeStorageOptions? options}) async {
    final client = NativeStoreClient(nativeDefaultStore);
    final snapshot = await client.open(options);
    return NativeSyncBackend._(
        client,
        onChange,
        {for (final entry in snapshot.entries) entry.key: fromNative(entry)},
        snapshot.revision);
  }

  @override
  int? get initialRevision => _initialRevision;

  @override
  Future<void> synchronize() => _pump.synchronize();

  @override
  Future<void> apply(String? key, NativeEventType type, int revision, String? origin,
      {required bool own, required bool silent}) async {
    final eventType = eventTypeOf(type);
    if (!own && key != null && !_pending.containsKey(key)) {
      if (eventType == StorageEventType.removed) {
        _cache.remove(key);
      } else if (eventType == StorageEventType.created || eventType == StorageEventType.updated) {
        final entry = await _client.get(key);
        if (_pending.containsKey(key)) {
          // A local write started while fetching; it wins.
        } else if (entry == null) {
          _cache.remove(key);
        } else {
          _cache[key] = entry;
        }
      }
    }
    if (eventType == StorageEventType.reset) await _reload();
    _onChange?.call(key, eventType, !silent, revision, origin);
  }

  @override
  Future<void> reloadAll(int revision) async {
    final before = Map.of(_cache);
    await _reload();
    for (final key in {...before.keys, ..._cache.keys}) {
      final old = before[key], now = _cache[key];
      if (now == null) {
        _onChange?.call(key, StorageEventType.removed, true, revision);
      } else if (old == null) {
        _onChange?.call(key, StorageEventType.created, true, revision);
      } else if (!old.sameContent(now)) {
        _onChange?.call(key, StorageEventType.updated, true, revision);
      }
    }
    _onChange?.call(null, StorageEventType.resynced, true, revision);
  }

  Future<void> _reload() async {
    final snapshot = await _client.open();
    final fresh = {for (final entry in snapshot.entries) entry.key: fromNative(entry)};
    for (final key in _pending.keys) {
      // Keep in-flight local values (or their absence).
      final local = _cache[key];
      if (local != null) {
        fresh[key] = local;
      } else {
        fresh.remove(key);
      }
    }
    _cache
      ..clear()
      ..addAll(fresh);
  }

  Future<T> _tracked<T>(Iterable<String> keys, Future<T> Function() write) async {
    final tracked = keys.toList();
    for (final key in tracked) {
      _pending[key] = (_pending[key] ?? 0) + 1;
    }
    try {
      return await write();
    } finally {
      for (final key in tracked) {
        final left = _pending[key]! - 1;
        if (left == 0) {
          _pending.remove(key);
        } else {
          _pending[key] = left;
        }
      }
    }
  }

  Future<bool> _put(Map<String, Object> values, bool notify) {
    final entries = _entriesOf(values);
    _cache.addAll(entries);
    return _tracked(entries.keys, () async {
      await _client.putAll(entries, notify: notify);
      return true;
    });
  }

  Future<bool> _remove(List<String> keys, bool notify, {bool clear = false}) {
    final affected = clear ? _cache.keys.toList() : keys;
    affected.forEach(_cache.remove);
    return _tracked(affected, () async {
      await _client.removeAll(keys, clear: clear, notify: notify);
      return true;
    });
  }

  Future<bool> _set(String key, Object? value, bool notify) =>
      value == null ? _remove([key], notify) : _put({key: value}, notify);

  @override
  Future<NativeRotationResult> rotateKey() => _client.rotateKey();

  /// Deletes the native store and its key, then starts empty. Observers hear
  /// a `reset` event through the event stream.
  Future<void> reset() async {
    _cache.clear();
    await _client.reset();
  }

  @override
  Future<void> close() => _pump.stop();

  @override
  Future<bool> clear({required bool notify}) => _remove(const [], notify, clear: true);

  @override
  Future<bool> removeWhere(
      {required bool notify, required Function(String key, String value) condition}) async {
    final matches = [
      for (final MapEntry(:key, value: entry) in _cache.entries)
        if (entry.type != ValueType.stringList && condition(key, entry.value as String) == true)
          key,
    ];
    return matches.isEmpty ? true : _remove(matches, notify);
  }

  @override
  Future<bool> remove(String key, {required bool notify}) => _remove([key], notify);

  @override
  Set<String> getKeys() => _cache.keys.toSet();

  @override
  String? get(String key, {String? defaultValue}) => stringForm(_cache[key], key, defaultValue);

  @override
  String? getString(String key, {String? defaultValue}) =>
      typedRead(_cache[key], key, ValueType.string, 'a String', defaultValue);

  @override
  int? getInt(String key, {int? defaultValue}) =>
      typedRead(_cache[key], key, ValueType.integer, 'an int', defaultValue);

  @override
  double? getDouble(String key, {double? defaultValue}) =>
      typedRead(_cache[key], key, ValueType.decimal, 'a double', defaultValue);

  @override
  bool? getBool(String key, {bool? defaultValue}) =>
      typedRead(_cache[key], key, ValueType.boolean, 'a bool', defaultValue);

  @override
  List<String>? getStringList(String key) =>
      typedRead(_cache[key], key, ValueType.stringList, 'a List<String>', null);

  @override
  Future<bool> setString(String key, String? value, {required bool notify}) =>
      _set(key, value, notify);

  @override
  Future<bool> setInt(String key, int? value, {required bool notify}) => _set(key, value, notify);

  @override
  Future<bool> setDouble(String key, double? value, {required bool notify}) =>
      _set(key, value, notify);

  @override
  Future<bool> setBool(String key, bool? value, {required bool notify}) =>
      _set(key, value, notify);

  @override
  Future<bool> setStringList(String key, List<String>? value, {required bool notify}) =>
      _set(key, value, notify);

  @override
  Future<void> setMap(Map<String, dynamic> map, {required bool notify}) =>
      _put(checkedMap(map), notify);

  /// Re-reads native storage and reports what changed.
  @override
  Future<void> reload() => synchronize();
}

/// [StorageBackend.native] for the async facade. Holds no copy of the
/// values: every read asks native storage. Notifications come from the
/// native event stream through [NativeEventPump].
class NativeAsyncBackend
    implements AsyncStorageBackend, ClosableBackend, EventPumpTarget, RotatableBackend {
  final NativeStoreClient _client;
  final StorageChangeCallback? _onChange;
  final int _initialRevision;
  late final NativeEventPump _pump;

  NativeAsyncBackend._(this._client, this._onChange, this._initialRevision) {
    _pump = NativeEventPump(_client, this, _initialRevision)..start();
  }

  static Future<NativeAsyncBackend> open(
      {StorageChangeCallback? onChange, NativeStorageOptions? options}) async {
    final client = NativeStoreClient(nativeDefaultStore);
    final snapshot = await client.open(options);
    return NativeAsyncBackend._(client, onChange, snapshot.revision);
  }

  @override
  int? get initialRevision => _initialRevision;

  @override
  Future<void> synchronize() => _pump.synchronize();

  @override
  Future<void> apply(String? key, NativeEventType type, int revision, String? origin,
      {required bool own, required bool silent}) async {
    _onChange?.call(key, eventTypeOf(type), !silent, revision, origin);
  }

  /// No local copy to diff: observers are told to re-read.
  @override
  Future<void> reloadAll(int revision) async {
    _onChange?.call(null, StorageEventType.resynced, true, revision);
  }

  Future<bool> _put(Map<String, Object> values, bool notify) async {
    await _client.putAll(_entriesOf(values), notify: notify);
    return true;
  }

  Future<bool> _remove(List<String> keys, bool notify, {bool clear = false}) async {
    await _client.removeAll(keys, clear: clear, notify: notify);
    return true;
  }

  Future<bool> _set(String key, Object? value, bool notify) =>
      value == null ? _remove([key], notify) : _put({key: value}, notify);

  Future<T?> _read<T>(String key, ValueType type, String expected, T? defaultValue) async =>
      typedRead(await _client.get(key), key, type, expected, defaultValue);

  @override
  Future<NativeRotationResult> rotateKey() => _client.rotateKey();

  /// Deletes the native store and its key, then starts empty. Observers hear
  /// a `reset` event through the event stream.
  Future<void> reset() => _client.reset();

  @override
  Future<void> close() => _pump.stop();

  @override
  Future<bool> clear({required bool notify, Set<String>? allowList}) async {
    if (allowList == null) return _remove(const [], notify, clear: true);
    return _remove(allowList.toList(), notify);
  }

  @override
  Future<bool> removeWhere(
      {required bool notify, required Function(String key) condition}) async {
    final matches = [
      for (final key in await _client.keys())
        if (condition(key) == true) key
    ];
    return matches.isEmpty ? true : _remove(matches, notify);
  }

  @override
  Future<bool> remove(String key, {required bool notify}) => _remove([key], notify);

  @override
  Future<Set<String>> getKeys({Set<String>? allowList}) async {
    final keys = (await _client.keys()).toSet();
    return allowList == null ? keys : keys.intersection(allowList);
  }

  @override
  Future<String?> getString(String key, {String? defaultValue}) =>
      _read(key, ValueType.string, 'a String', defaultValue);

  @override
  Future<int?> getInt(String key, {int? defaultValue}) =>
      _read(key, ValueType.integer, 'an int', defaultValue);

  @override
  Future<double?> getDouble(String key, {double? defaultValue}) =>
      _read(key, ValueType.decimal, 'a double', defaultValue);

  @override
  Future<bool?> getBool(String key, {bool? defaultValue}) =>
      _read(key, ValueType.boolean, 'a bool', defaultValue);

  @override
  Future<List<String>?> getStringList(String key) =>
      _read(key, ValueType.stringList, 'a List<String>', null);

  @override
  Future<bool> setString(String key, String? value, {required bool notify}) =>
      _set(key, value, notify);

  @override
  Future<bool> setInt(String key, int? value, {required bool notify}) => _set(key, value, notify);

  @override
  Future<bool> setDouble(String key, double? value, {required bool notify}) =>
      _set(key, value, notify);

  @override
  Future<bool> setBool(String key, bool? value, {required bool notify}) =>
      _set(key, value, notify);

  @override
  Future<bool> setStringList(String key, List<String>? value, {required bool notify}) =>
      _set(key, value, notify);

  @override
  Future<void> setMap(Map<String, dynamic> map, {required bool notify}) =>
      _put(checkedMap(map), notify);

  @override
  Future<Map<String, dynamic>> getAsMap({Set<String>? allowList}) async {
    final snapshot = await _client.open();
    return {
      for (final entry in snapshot.entries)
        if (allowList == null || allowList.contains(entry.key))
          entry.key: fromNative(entry).dartValue,
    };
  }
}
