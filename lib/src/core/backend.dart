/// Internal contracts between the facades and their storage backends.
///
/// Not exported. The facades ([EncryptedSharedPreferences] and
/// [EncryptedSharedPreferencesAsync]) keep the public 1.x signatures and
/// delegate every operation to one of these.
library;

/// Operations behind [EncryptedSharedPreferences]: synchronous reads,
/// asynchronous writes.
abstract interface class SyncStorageBackend {
  /// The store's revision when it was opened, or null when the backend keeps
  /// none (legacy).
  int? get initialRevision;

  /// Reconciles with storage and reports what changed since this backend
  /// last looked, through its change callback. A no-op for backends whose
  /// events are in-process only (legacy).
  Future<void> synchronize();

  Future<bool> clear({required bool notify});

  Future<bool> removeWhere(
      {required bool notify,
      required Function(String key, String value) condition});

  Future<bool> remove(String key, {required bool notify});

  Set<String> getKeys();

  String? get(String key, {String? defaultValue});

  String? getString(String key, {String? defaultValue});

  int? getInt(String key, {int? defaultValue});

  double? getDouble(String key, {double? defaultValue});

  bool? getBool(String key, {bool? defaultValue});

  List<String>? getStringList(String key);

  Future<bool> setString(String key, String? value, {required bool notify});

  Future<bool> setInt(String key, int? value, {required bool notify});

  Future<bool> setDouble(String key, double? value, {required bool notify});

  Future<bool> setBool(String key, bool? value, {required bool notify});

  Future<bool> setStringList(String key, List<String>? value,
      {required bool notify});

  Future<void> setMap(Map<String, dynamic> map, {required bool notify});

  Future<void> reload();
}

/// Operations behind [EncryptedSharedPreferencesAsync].
abstract interface class AsyncStorageBackend {
  /// The store's revision when it was opened, or null when the backend keeps
  /// none (legacy).
  int? get initialRevision;

  /// Reconciles with storage and reports what changed since this backend
  /// last looked, through its change callback. A no-op for backends whose
  /// events are in-process only (legacy).
  Future<void> synchronize();

  Future<bool> clear({required bool notify, Set<String>? allowList});

  Future<bool> removeWhere(
      {required bool notify, required Function(String key) condition});

  Future<bool> remove(String key, {required bool notify});

  Future<Set<String>> getKeys({Set<String>? allowList});

  Future<String?> getString(String key, {String? defaultValue});

  Future<int?> getInt(String key, {int? defaultValue});

  Future<double?> getDouble(String key, {double? defaultValue});

  Future<bool?> getBool(String key, {bool? defaultValue});

  Future<List<String>?> getStringList(String key);

  Future<bool> setString(String key, String? value, {required bool notify});

  Future<bool> setInt(String key, int? value, {required bool notify});

  Future<bool> setDouble(String key, double? value, {required bool notify});

  Future<bool> setBool(String key, bool? value, {required bool notify});

  Future<bool> setStringList(String key, List<String>? value,
      {required bool notify});

  Future<void> setMap(Map<String, dynamic> map, {required bool notify});

  Future<Map<String, dynamic>> getAsMap({Set<String>? allowList});
}
