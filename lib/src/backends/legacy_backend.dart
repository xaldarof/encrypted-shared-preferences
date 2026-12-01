import '../core/backend.dart';
import '../decorators/shared_preferences_async_decorator.dart';
import '../decorators/shared_preferences_decorator.dart';

/// [StorageBackend.legacy] for the sync facade: the 1.x decorator, unchanged
/// on disk.
class LegacySyncBackend implements SyncStorageBackend {
  // 1.x events are in-process only and no revision is stored.
  @override
  int? get initialRevision => null;

  @override
  Future<void> synchronize() async {}

  final SharedPreferencesDecorator _decorator;

  LegacySyncBackend(this._decorator);

  @override
  Future<bool> clear({required bool notify}) =>
      _decorator.clear(notify: notify);

  @override
  Future<bool> removeWhere(
          {required bool notify,
          required Function(String key, String value) condition}) =>
      _decorator.removeWhere(notify: notify, condition: condition);

  @override
  Future<bool> remove(String key, {required bool notify}) =>
      _decorator.remove(key, notify: notify);

  @override
  Set<String> getKeys() => _decorator.getKeys();

  @override
  String? get(String key, {String? defaultValue}) =>
      _decorator.get(key, defaultValue: defaultValue);

  @override
  String? getString(String key, {String? defaultValue}) =>
      _decorator.getString(key, defaultValue: defaultValue);

  @override
  int? getInt(String key, {int? defaultValue}) =>
      _decorator.getInt(key, defaultValue: defaultValue);

  @override
  double? getDouble(String key, {double? defaultValue}) =>
      _decorator.getDouble(key, defaultValue: defaultValue);

  @override
  bool? getBool(String key, {bool? defaultValue}) =>
      _decorator.getBool(key, defaultValue: defaultValue);

  @override
  List<String>? getStringList(String key) => _decorator.getStringList(key);

  @override
  Future<bool> setString(String key, String? value, {required bool notify}) =>
      _decorator.setString(key, value, notify: notify);

  @override
  Future<bool> setInt(String key, int? value, {required bool notify}) =>
      _decorator.setInt(key, value, notify: notify);

  @override
  Future<bool> setDouble(String key, double? value, {required bool notify}) =>
      _decorator.setDouble(key, value, notify: notify);

  @override
  Future<bool> setBool(String key, bool? value, {required bool notify}) =>
      _decorator.setBool(key, value, notify: notify);

  @override
  Future<bool> setStringList(String key, List<String>? value,
          {required bool notify}) =>
      _decorator.setStringList(key, value, notify: notify);

  @override
  Future<void> setMap(Map<String, dynamic> map, {required bool notify}) =>
      _decorator.setMap(map, notify: notify);

  @override
  Future<void> reload() => _decorator.reload();
}

/// [StorageBackend.legacy] for the async facade: the 1.x decorator,
/// unchanged on disk.
class LegacyAsyncBackend implements AsyncStorageBackend {
  // 1.x events are in-process only and no revision is stored.
  @override
  int? get initialRevision => null;

  @override
  Future<void> synchronize() async {}

  final SharedPreferencesDecoratorAsync _decorator;

  LegacyAsyncBackend(this._decorator);

  @override
  Future<bool> clear({required bool notify, Set<String>? allowList}) =>
      _decorator.clear(notify: notify, allowList: allowList);

  @override
  Future<bool> removeWhere(
          {required bool notify, required Function(String key) condition}) =>
      _decorator.removeWhere(notify: notify, condition: condition);

  @override
  Future<bool> remove(String key, {required bool notify}) =>
      _decorator.remove(key, notify: notify);

  @override
  Future<Set<String>> getKeys({Set<String>? allowList}) =>
      _decorator.getKeys(allowList: allowList);

  @override
  Future<String?> getString(String key, {String? defaultValue}) =>
      _decorator.getString(key, defaultValue: defaultValue);

  @override
  Future<int?> getInt(String key, {int? defaultValue}) =>
      _decorator.getInt(key, defaultValue: defaultValue);

  @override
  Future<double?> getDouble(String key, {double? defaultValue}) =>
      _decorator.getDouble(key, defaultValue: defaultValue);

  @override
  Future<bool?> getBool(String key, {bool? defaultValue}) =>
      _decorator.getBool(key, defaultValue: defaultValue);

  @override
  Future<List<String>?> getStringList(String key) =>
      _decorator.getStringList(key);

  @override
  Future<bool> setString(String key, String? value, {required bool notify}) =>
      _decorator.setString(key, value, notify: notify);

  @override
  Future<bool> setInt(String key, int? value, {required bool notify}) =>
      _decorator.setInt(key, value, notify: notify);

  @override
  Future<bool> setDouble(String key, double? value, {required bool notify}) =>
      _decorator.setDouble(key, value, notify: notify);

  @override
  Future<bool> setBool(String key, bool? value, {required bool notify}) =>
      _decorator.setBool(key, value, notify: notify);

  @override
  Future<bool> setStringList(String key, List<String>? value,
          {required bool notify}) =>
      _decorator.setStringList(key, value, notify: notify);

  @override
  Future<void> setMap(Map<String, dynamic> map, {required bool notify}) =>
      _decorator.setMap(map, notify: notify);

  @override
  Future<Map<String, dynamic>> getAsMap({Set<String>? allowList}) =>
      _decorator.getAsMap(allowList: allowList);
}
