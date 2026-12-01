import 'package:shared_preferences/shared_preferences.dart';

import '../core/backend.dart';
import '../core/storage_event.dart';
import '../format/crypto.dart';
import '../format/payload.dart';
import 'dart_store_engine.dart';
import 'typed_reads.dart';

/// The `shared_preferences` key that holds a `dart` backend store. Used by
/// migration and tests.
String dartBackendStorageKey(String storeName) =>
    'encrypt_shared_preferences.v2.$storeName';

/// Store name used by the facades until named stores are added.
const String defaultStoreName = 'default';

Future<bool> _set(DartStoreEngine store, String key, Object? value,
        {required bool notify}) =>
    value == null
        ? store.removeAll([key], notify: notify)
        : store.putAll({key: value}, notify: notify);

/// [StorageBackend.dart] for the sync facade, stored in `SharedPreferences`.
class DartSyncBackend implements SyncStorageBackend {
  final SharedPreferences _preferences;
  final DartStoreEngine _store;

  final int _initialRevision;

  DartSyncBackend._(this._preferences, this._store)
      : _initialRevision = _store.revision;

  static Future<DartSyncBackend> open({
    required String secret,
    String storeName = defaultStoreName,
    StorageChangeCallback? onChange,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    final storageKey = dartBackendStorageKey(storeName);
    final store = await DartStoreEngine.open(
      storeName: storeName,
      key: deriveDartBackendKey(secret, storeName),
      read: () async => preferences.getString(storageKey),
      write: (value) => preferences.setString(storageKey, value),
      onChange: onChange,
    );
    return DartSyncBackend._(preferences, store);
  }

  @override
  Future<bool> clear({required bool notify}) =>
      _store.removeAll(_store.keys, notify: notify, cleared: true);

  @override
  Future<bool> removeWhere(
      {required bool notify,
      required Function(String key, String value) condition}) async {
    final matches = <String>[];
    for (final key in _store.keys) {
      final entry = _store[key]!;
      // Lists have no string form; 1.x skipped them too.
      if (entry.type == ValueType.stringList) continue;
      if (condition(key, entry.value as String) == true) matches.add(key);
    }
    if (matches.isEmpty) return true;
    return _store.removeAll(matches, notify: notify);
  }

  @override
  Future<bool> remove(String key, {required bool notify}) =>
      _store.removeAll([key], notify: notify);

  @override
  Set<String> getKeys() => _store.keys;

  @override
  String? get(String key, {String? defaultValue}) =>
      stringForm(_store[key], key, defaultValue);

  @override
  String? getString(String key, {String? defaultValue}) =>
      typedRead(_store[key], key, ValueType.string, 'a String', defaultValue);

  @override
  int? getInt(String key, {int? defaultValue}) =>
      typedRead(_store[key], key, ValueType.integer, 'an int', defaultValue);

  @override
  double? getDouble(String key, {double? defaultValue}) =>
      typedRead(_store[key], key, ValueType.decimal, 'a double', defaultValue);

  @override
  bool? getBool(String key, {bool? defaultValue}) =>
      typedRead(_store[key], key, ValueType.boolean, 'a bool', defaultValue);

  @override
  List<String>? getStringList(String key) =>
      typedRead(_store[key], key, ValueType.stringList, 'a List<String>', null);

  @override
  Future<bool> setString(String key, String? value, {required bool notify}) =>
      _set(_store, key, value, notify: notify);

  @override
  Future<bool> setInt(String key, int? value, {required bool notify}) =>
      _set(_store, key, value, notify: notify);

  @override
  Future<bool> setDouble(String key, double? value, {required bool notify}) =>
      _set(_store, key, value, notify: notify);

  @override
  Future<bool> setBool(String key, bool? value, {required bool notify}) =>
      _set(_store, key, value, notify: notify);

  @override
  Future<bool> setStringList(String key, List<String>? value,
          {required bool notify}) =>
      _set(_store, key, value, notify: notify);

  @override
  Future<void> setMap(Map<String, dynamic> map, {required bool notify}) =>
      _store.putAll(checkedMap(map), notify: notify);

  @override
  int? get initialRevision => _initialRevision;

  @override
  Future<void> synchronize() async {
    await _preferences.reload();
    await _store.synchronize();
  }

  @override
  Future<void> reload() => synchronize();
}

/// [StorageBackend.dart] for the async facade, stored in
/// `SharedPreferencesAsync`.
class DartAsyncBackend implements AsyncStorageBackend {
  final DartStoreEngine _store;

  final int _initialRevision;

  DartAsyncBackend._(this._store) : _initialRevision = _store.revision;

  @override
  int? get initialRevision => _initialRevision;

  @override
  Future<void> synchronize() => _store.synchronize();

  static Future<DartAsyncBackend> open({
    required String secret,
    String storeName = defaultStoreName,
    StorageChangeCallback? onChange,
  }) async {
    final preferences = SharedPreferencesAsync();
    final storageKey = dartBackendStorageKey(storeName);
    final store = await DartStoreEngine.open(
      storeName: storeName,
      key: deriveDartBackendKey(secret, storeName),
      read: () => preferences.getString(storageKey),
      write: (value) async {
        await preferences.setString(storageKey, value);
        return true;
      },
      onChange: onChange,
    );
    return DartAsyncBackend._(store);
  }

  Iterable<String> _select(Set<String>? allowList) =>
      allowList == null ? _store.keys : _store.keys.where(allowList.contains);

  @override
  Future<bool> clear({required bool notify, Set<String>? allowList}) =>
      _store.removeAll(_select(allowList),
          notify: notify, cleared: allowList == null);

  @override
  Future<bool> removeWhere(
      {required bool notify, required Function(String key) condition}) async {
    final matches = _store.keys.where((key) => condition(key) == true).toList();
    if (matches.isEmpty) return true;
    return _store.removeAll(matches, notify: notify);
  }

  @override
  Future<bool> remove(String key, {required bool notify}) =>
      _store.removeAll([key], notify: notify);

  @override
  Future<Set<String>> getKeys({Set<String>? allowList}) async =>
      _select(allowList).toSet();

  @override
  Future<String?> getString(String key, {String? defaultValue}) async =>
      typedRead(_store[key], key, ValueType.string, 'a String', defaultValue);

  @override
  Future<int?> getInt(String key, {int? defaultValue}) async =>
      typedRead(_store[key], key, ValueType.integer, 'an int', defaultValue);

  @override
  Future<double?> getDouble(String key, {double? defaultValue}) async =>
      typedRead(_store[key], key, ValueType.decimal, 'a double', defaultValue);

  @override
  Future<bool?> getBool(String key, {bool? defaultValue}) async =>
      typedRead(_store[key], key, ValueType.boolean, 'a bool', defaultValue);

  @override
  Future<List<String>?> getStringList(String key) async =>
      typedRead(_store[key], key, ValueType.stringList, 'a List<String>', null);

  @override
  Future<bool> setString(String key, String? value, {required bool notify}) =>
      _set(_store, key, value, notify: notify);

  @override
  Future<bool> setInt(String key, int? value, {required bool notify}) =>
      _set(_store, key, value, notify: notify);

  @override
  Future<bool> setDouble(String key, double? value, {required bool notify}) =>
      _set(_store, key, value, notify: notify);

  @override
  Future<bool> setBool(String key, bool? value, {required bool notify}) =>
      _set(_store, key, value, notify: notify);

  @override
  Future<bool> setStringList(String key, List<String>? value,
          {required bool notify}) =>
      _set(_store, key, value, notify: notify);

  @override
  Future<void> setMap(Map<String, dynamic> map, {required bool notify}) =>
      _store.putAll(checkedMap(map), notify: notify);

  @override
  Future<Map<String, dynamic>> getAsMap({Set<String>? allowList}) async => {
        for (final key in _select(allowList)) key: _store[key]!.dartValue,
      };
}
