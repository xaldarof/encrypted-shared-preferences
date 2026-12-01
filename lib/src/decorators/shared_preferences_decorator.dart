import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/storage_event.dart';
import '../crypto/encryptor.dart';

class SharedPreferencesDecorator implements SharedPreferences {
  final SharedPreferences _preferences;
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

  @override
  Future<bool> clear({bool notify = true}) async {
    final Set<String> keys = getKeys();
    final cleared = await _preferences.clear();
    for (var k in keys) {
      _emit(k, StorageEventType.removed, notify);
    }
    _onChange?.call(null, StorageEventType.cleared, notify);
    return cleared;
  }

  @Deprecated("This method is now a no-op, and should no longer be called.")
  @override
  Future<bool> commit() => Future.value(true);

  @override
  bool containsKey(String key) =>
      _preferences.containsKey(_encryptor.encrypt(_key, key));

  @override
  String? get(String key, {String? defaultValue}) {
    final cacheValue = _preferences.get(_encryptor.encrypt(_key, key));
    if (cacheValue == null) return defaultValue;
    final value = _encryptor.decrypt(_key, cacheValue.toString());
    return value;
  }

  @override
  bool? getBool(String key, {bool? defaultValue}) {
    final value = _preferences.getString(_encryptor.encrypt(_key, key));
    if (value != null) {
      return _encryptor.decrypt(_key, value) == "true";
    } else {
      return defaultValue;
    }
  }

  @override
  double? getDouble(String key, {double? defaultValue}) {
    final value = _preferences.getString(_encryptor.encrypt(_key, key));
    if (value != null) {
      return double.parse(_encryptor.decrypt(_key, value));
    } else {
      return defaultValue;
    }
  }

  @override
  int? getInt(String key, {int? defaultValue}) {
    final value = _preferences.getString(_encryptor.encrypt(_key, key));
    if (value != null) {
      return int.parse(_encryptor.decrypt(_key, value));
    } else {
      return defaultValue;
    }
  }

  @override
  Set<String> getKeys() {
    final set = _preferences.getKeys();
    return set.map((e) => _encryptor.decrypt(_key, e)).toSet();
  }

  @override
  String? getString(String key, {String? defaultValue}) {
    final value = _preferences.getString(_encryptor.encrypt(_key, key));
    if (value != null) {
      return _encryptor.decrypt(_key, value);
    } else {
      return defaultValue;
    }
  }

  @override
  List<String>? getStringList(String key, {List<String>? defaultValue}) {
    final set = _preferences.getStringList(_encryptor.encrypt(_key, key));
    if (set != null) {
      return set.map((e) {
        return _encryptor.decrypt(_key, e);
      }).toList();
    }
    return defaultValue;
  }

  @override
  Future<void> reload() => _preferences.reload();

  /// Returns every key with its decrypted value: `String` for scalar values,
  /// `List<String>` for string lists.
  Map<String, dynamic> getAsMap() {
    Map<String, dynamic> map = {};
    for (final key in getKeys()) {
      final raw = _preferences.get(_encryptor.encrypt(_key, key));
      map[key] = raw is List ? getStringList(key) : get(key);
    }
    return map;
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
    final removed = await _preferences.remove(_encryptor.encrypt(_key, key));
    _emit(key, StorageEventType.removed, notify);
    return removed;
  }

  Future<bool> removeWhere(
      {bool notify = true,
      required Function(String key, String value) condition}) async {
    try {
      await Future.forEach(getKeys(), (key) async {
        try {
          if (condition(key, get(key)!)) {
            await _preferences.remove(_encryptor.encrypt(_key, key));
            _emit(key, StorageEventType.removed, notify);
          }
        } catch (e) {
          debugPrint(e.toString());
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
      bool isSuccess = false;
      var encryptedKey = _encryptor.encrypt(_key, key);
      final existed = _preferences.containsKey(encryptedKey);
      if (value is List<String>) {
        isSuccess = await _preferences.setStringList(encryptedKey,
            value.map((e) => _encryptor.encrypt(_key, e)).toList());
      } else if (value is String && value.isEmpty) {
        isSuccess = await _preferences.setString(encryptedKey, value);
      } else {
        isSuccess = await _preferences.setString(
            encryptedKey, _encryptor.encrypt(_key, value.toString()));
      }
      _emit(key,
          existed ? StorageEventType.updated : StorageEventType.created, notify);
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

  SharedPreferencesDecorator({
    required SharedPreferences preferences,
    required IEncryptor encryptor,
    required String key,
    StorageChangeCallback? onChange,
  })  : _preferences = preferences,
        _encryptor = encryptor,
        _key = key,
        _onChange = onChange;

  Future<void> setMap(Map<String, dynamic> map, {bool notify = true}) async {
    final types = <String, StorageEventType>{};
    await Future.forEach(map.keys.toList(), (element) async {
      final key = _encryptor.encrypt(_key, element);
      final value = _encryptor.encrypt(_key, map[element]);
      types[element] = _preferences.containsKey(key)
          ? StorageEventType.updated
          : StorageEventType.created;
      await _preferences.setString(key, value);
    });
    for (var k in map.keys) {
      _emit(k, types[k]!, notify);
    }
  }
}
