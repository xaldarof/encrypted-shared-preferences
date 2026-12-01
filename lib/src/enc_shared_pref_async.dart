import 'dart:async';
import 'package:encrypt_shared_preferences/src/backends/legacy_backend.dart';
import 'package:encrypt_shared_preferences/src/core/backend.dart';
import 'package:encrypt_shared_preferences/src/core/backend_config.dart';
import 'package:encrypt_shared_preferences/src/core/event_hub.dart';
import 'package:encrypt_shared_preferences/src/core/storage_backend.dart';
import 'package:encrypt_shared_preferences/src/crypto/aes.dart';
import 'package:encrypt_shared_preferences/src/crypto/encryptor.dart';
import 'package:encrypt_shared_preferences/src/decorators/shared_preferences_async_decorator.dart';

class EncryptedSharedPreferencesAsync {
  EncryptedSharedPreferencesAsync._();

  static AsyncStorageBackend? _backend;

  /// Outlives re-initialisation, so existing observers keep receiving events.
  static final EventHub _hub = EventHub();

  static final EncryptedSharedPreferencesAsync _instance =
      EncryptedSharedPreferencesAsync._();

  static AsyncStorageBackend get _store {
    final backend = _backend;
    if (backend == null) {
      throw StateError(
          'EncryptedSharedPreferencesAsync.initialize() must be called first.');
    }
    return backend;
  }

  static EncryptedSharedPreferencesAsync getInstance() {
    assert(_backend != null);
    return _instance;
  }

  /// Stream that emits a new value whenever the SharedPreferences data changes.
  Stream<String> get stream => _hub.keys;

  /// Initialize the EncryptedSharedPreferences with the provided encryption key.
  ///
  /// Behaves exactly as in 1.x: uses [StorageBackend.legacy] with [key] and,
  /// when given, a custom [encryptor].
  static Future<void> initialize(String key, {IEncryptor? encryptor}) =>
      initializeWith(key: key, encryptor: encryptor);

  /// Initialize with an explicit [backend].
  ///
  /// [StorageBackend.legacy] needs [key] and accepts [encryptor].
  /// [StorageBackend.native] takes neither; [transport] applies only to it.
  /// An invalid combination throws [ArgumentError] and an unavailable backend
  /// throws `StorageBackendUnavailableException`, both before any state
  /// changes. The package never falls back to another backend.
  static Future<void> initializeWith({
    String? key,
    IEncryptor? encryptor,
    StorageBackend backend = StorageBackend.legacy,
    NativeTransport? transport,
  }) async {
    validateBackendConfig(
      backend: backend,
      key: key,
      encryptor: encryptor,
      transport: transport,
    );
    _backend = LegacyAsyncBackend(SharedPreferencesDecoratorAsync(
      encryptor: encryptor ?? AESEncryptor(),
      key: key!,
      onChange: _hub.record,
    ));
  }

  /// Clear all key-valure pairs from SharedPreferences.
  /// [allowList] holds plain key names.
  Future<bool> clear({bool notify = true, Set<String>? allowList}) async {
    return _store.clear(notify: notify, allowList: allowList);
  }

  /// Remove by checking condition.
  Future<bool> removeWhere(
      {bool notify = true, required Function(String key) condition}) async {
    return _store.removeWhere(condition: condition, notify: notify);
  }

  /// Remove the value associated with the specified key from SharedPreferences.
  Future<bool> remove(String key, {bool notify = true}) async {
    _store.remove(key, notify: notify);
    return true;
  }

  /// Get the set of all keys stored in SharedPreferences.
  /// [allowList] holds plain key names.
  Future<Set<String>> getKeys({Set<String>? allowList}) async {
    return _store.getKeys(allowList: allowList);
  }

  /// Set the string value for the specified key in SharedPreferences.
  Future<bool> setString(String dataKey, String? dataValue,
      {bool notify = true}) async {
    return _store.setString(dataKey, dataValue, notify: notify);
  }

  /// Set the integer value for the specified key in SharedPreferences.
  Future<bool> setInt(String dataKey, int? dataValue,
      {bool notify = true}) async {
    return _store.setInt(dataKey, dataValue, notify: notify);
  }

  /// Set the double value for the specified key in SharedPreferences.
  Future<bool> setDouble(String dataKey, double? dataValue,
      {bool notify = true}) async {
    return _store.setDouble(dataKey, dataValue, notify: notify);
  }

  /// Set the boolean value for the specified key in SharedPreferences.
  Future<bool> setBoolean(String dataKey, bool? dataValue,
      {bool notify = true}) async {
    return _store.setBool(dataKey, dataValue, notify: notify);
  }

  /// Set the boolean value for the specified key in SharedPreferences.
  /// Added for better integration with SharedPreferences
  Future<bool> setBool(String dataKey, bool? dataValue,
      {bool notify = true}) async {
    return _store.setBool(dataKey, dataValue, notify: notify);
  }

  /// Get the string value associated with the specified key.
  Future<String?> getString(String key, {String? defaultValue}) {
    return _store.getString(key, defaultValue: defaultValue);
  }

  /// Get the integer value associated with the specified key.
  Future<int?> getInt(String key, {int? defaultValue}) {
    return _store.getInt(key, defaultValue: defaultValue);
  }

  /// Get the double value associated with the specified key.
  Future<double?> getDouble(String key, {double? defaultValue}) {
    return _store.getDouble(key, defaultValue: defaultValue);
  }

  /// Get the boolean value associated with the specified key.
  Future<bool?> getBoolean(String key, {bool? defaultValue}) {
    return _store.getBool(key, defaultValue: defaultValue);
  }

  /// Get the boolean value associated with the specified key.
  /// Added for better integration with SharedPreferences
  Future<bool?> getBool(String key, {bool? defaultValue}) async {
    return _store.getBool(key, defaultValue: defaultValue);
  }

  /// Set the List<String> value for the specified key in SharedPreferences.
  Future<bool> setStringList(String dataKey, List<String>? dataValue,
      {bool notify = true}) async {
    return _store.setStringList(dataKey, dataValue, notify: notify);
  }

  /// Get the List<String> value for the specified key in SharedPreferences.
  Future<List<String>?> getStringList(String key,
      {String? defaultValue}) async {
    return _store.getStringList(key);
  }

  /// Observe changes to the value associated with the specified key in SharedPreferences.
  Stream<String> observe({String? key}) {
    return _hub.observe(key: key);
  }

  /// Observe changes to the values associated with the specified set of keys in SharedPreferences.
  Stream<String> observeSet({required Set<String> keys}) {
    return _hub.observeSet(keys: keys);
  }

  /// @deprecated Use the observe() instead.
  @Deprecated('Use the observe() instead.')
  Stream<String> listen({String? key}) {
    return _hub.observe(key: key);
  }

  /// @deprecated Use the observeSet() instead.
  @Deprecated('Use the observeSet() instead.')
  Stream<String> listenSet({required Set<String> keys}) {
    return _hub.observeSet(keys: keys);
  }

  ///Save map
  Future<void> setMap(Map<String, dynamic> map, {bool notify = true}) =>
      _store.setMap(map, notify: notify);

  ///Get all values as map, limited to [allowList] (plain key names).
  Future<Map<String, dynamic>> getAsMap({required Set<String> allowList}) =>
      _store.getAsMap(allowList: allowList);
}
