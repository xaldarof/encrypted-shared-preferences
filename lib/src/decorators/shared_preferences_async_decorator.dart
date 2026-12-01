import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/storage_event.dart';
import '../crypto/encryptor.dart';

class SharedPreferencesDecoratorAsync extends SharedPreferencesAsync {
  final IEncryptor _encryptor;
  final String _key;
  final StorageChangeCallback? _onChange;
  final StreamController<String> listenable =
      StreamController<String>.broadcast();

  Stream<String> listen({String? key}) {
    if (key != null) {
      return listenable.stream.where((event) => event == key);
    }
    return listenable.stream;
  }

  Stream<String> listenSet({required Set<String> keys}) {
    assert(keys.isNotEmpty);
    return listenable.stream.where((event) => keys.contains(event));
  }

  Set<String>? _encryptAllowList(Set<String>? allowList) =>
      allowList?.map((k) => _encryptor.encrypt(_key, k)).toSet();

  /// Clears the store, or only the keys in [allowList] when it is given.
  /// [allowList] holds plain key names.
  @override
  Future<bool> clear({bool notify = true, Set<String>? allowList}) async {
    try {
      final keys = await getKeys(allowList: allowList);
      await super.clear(allowList: _encryptAllowList(allowList));
      for (var k in keys) {
        _emit(k, StorageEventType.removed, notify);
      }
      if (allowList == null) {
        _onChange?.call(null, StorageEventType.cleared, notify);
      }
      return true;
    } catch (e) {
      return false;
    }
  }

  @override
  Future<bool> containsKey(String key) =>
      super.containsKey(_encryptor.encrypt(_key, key));

  @override
  Future<bool?> getBool(String key, {bool? defaultValue}) async {
    final value = await super.getString(_encryptor.encrypt(_key, key));
    if (value != null) {
      return _encryptor.decrypt(_key, value) == "true";
    } else {
      return defaultValue;
    }
  }

  @override
  Future<double?> getDouble(String key, {double? defaultValue}) async {
    final value = await super.getString(_encryptor.encrypt(_key, key));
    if (value != null) {
      return double.parse(_encryptor.decrypt(_key, value));
    } else {
      return defaultValue;
    }
  }

  @override
  Future<int?> getInt(String key, {int? defaultValue}) async {
    final value = await super.getString(_encryptor.encrypt(_key, key));
    if (value != null) {
      return int.parse(_encryptor.decrypt(_key, value));
    } else {
      return defaultValue;
    }
  }

  /// Returns the decrypted key names, limited to [allowList] (plain key
  /// names) when it is given. Entries that cannot be decrypted are skipped.
  @override
  Future<Set<String>> getKeys({Set<String>? allowList}) async {
    final set = await super.getKeys();
    final filtered = <String>{};

    for (final key in set) {
      try {
        final decrypted = _encryptor.decrypt(_key, key);
        if (allowList != null && !allowList.contains(decrypted)) continue;
        filtered.add(decrypted);
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Skipping an entry that could not be decrypted');
        }
      }
    }

    return filtered;
  }

  @override
  Future<String?> getString(String key, {String? defaultValue}) async {
    final value = await super.getString(_encryptor.encrypt(_key, key));
    if (value != null) {
      return _encryptor.decrypt(_key, value);
    } else {
      return defaultValue;
    }
  }

  @override
  Future<List<String>?> getStringList(String key) async {
    final set = await super.getStringList(_encryptor.encrypt(_key, key));
    return set?.map((e) => _encryptor.decrypt(_key, e)).toList();
  }

  _notify(String key, bool notify) {
    if (notify) listenable.add(key);
  }

  void _emit(String key, StorageEventType type, bool notify) {
    _notify(key, notify);
    _onChange?.call(key, type, notify);
  }

  @override
  Future<bool> remove(String key, {bool notify = true}) async {
    try {
      await super.remove(_encryptor.encrypt(_key, key));
      _emit(key, StorageEventType.removed, notify);
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<bool> removeWhere(
      {bool notify = true, required Function(String key) condition}) async {
    try {
      await Future.forEach(await getKeys(), (key) async {
        if (condition(key)) {
          await super.remove(_encryptor.encrypt(_key, key));
          _emit(key, StorageEventType.removed, notify);
        }
      });
      return true;
    } catch (e) {
      return false;
    }
  }

  @override
  Future<bool> setBool(String key, bool? value, {bool notify = true}) {
    return save(key, value, notify: notify);
  }

  @override
  Future<bool> setDouble(String key, double? value, {bool notify = true}) {
    return save(key, value, notify: notify);
  }

  @override
  Future<bool> setInt(String key, int? value, {bool notify = true}) {
    return save(key, value, notify: notify);
  }

  @override
  Future<bool> setString(String key, String? value, {bool notify = true}) {
    return save(key, value, notify: notify);
  }

  Future<bool> save(String key, dynamic value, {required bool notify}) async {
    if (value != null) {
      var encryptedKey = _encryptor.encrypt(_key, key);
      bool isSuccess = false;
      if (value is List<String>) {
        await super.setStringList(encryptedKey,
            value.map((e) => _encryptor.encrypt(_key, e)).toList());
        isSuccess = true;
      } else if (value is String && value.isEmpty) {
        await super.setString(encryptedKey, value);
        isSuccess = true;
      } else {
        await super.setString(
            encryptedKey, _encryptor.encrypt(_key, value.toString()));
        isSuccess = true;
      }
      // Reported as `updated` whether or not the key existed: checking first
      // would need an await before the write, and 1.x starts the write
      // synchronously (callers may read without awaiting the set).
      _emit(key, StorageEventType.updated, notify);
      return isSuccess;
    } else {
      return remove(key, notify: notify);
    }
  }

  @override
  Future<bool> setStringList(String key, List<String>? value,
      {bool notify = true}) {
    return save(key, value, notify: notify);
  }

  SharedPreferencesDecoratorAsync({
    required IEncryptor encryptor,
    required String key,
    StorageChangeCallback? onChange,
  })  : _encryptor = encryptor,
        _key = key,
        _onChange = onChange;

  Future<void> setMap(Map<String, dynamic> map, {bool notify = true}) async {
    await Future.forEach(map.keys.toList(), (element) async {
      final key = _encryptor.encrypt(_key, element);
      final value = _encryptor.encrypt(_key, map[element]);
      await super.setString(key, value);
    });
    for (var k in map.keys) {
      _emit(k, StorageEventType.updated, notify);
    }
  }

  /// Returns the decrypted entries, limited to [allowList] (plain key names)
  /// when it is given: `String` for scalar values, `List<String>` for string
  /// lists. Entries that cannot be decrypted are skipped.
  Future<Map<String, dynamic>> getAsMap({Set<String>? allowList}) async {
    final raw = await super.getAll(allowList: _encryptAllowList(allowList));
    final map = <String, dynamic>{};
    for (final entry in raw.entries) {
      try {
        final name = _encryptor.decrypt(_key, entry.key);
        final value = entry.value;
        if (value is List) {
          map[name] =
              value.map((e) => _encryptor.decrypt(_key, e as String)).toList();
        } else if (value is String) {
          map[name] = _encryptor.decrypt(_key, value);
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Skipping an entry that could not be decrypted');
        }
      }
    }
    return map;
  }
}
