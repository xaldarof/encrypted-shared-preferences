import 'dart:async';
import 'package:encrypt_shared_preferences/src/backends/dart_backend.dart';
import 'package:encrypt_shared_preferences/src/backends/legacy_backend.dart';
import 'package:encrypt_shared_preferences/src/backends/native_backend.dart';
import 'package:encrypt_shared_preferences/src/core/capabilities.dart';
import 'package:encrypt_shared_preferences/src/native/native_client.dart';
import 'package:encrypt_shared_preferences/src/core/backend.dart';
import 'package:encrypt_shared_preferences/src/core/backend_config.dart';
import 'package:encrypt_shared_preferences/src/core/event_hub.dart';
import 'package:encrypt_shared_preferences/src/core/lifecycle_sync.dart';
import 'package:encrypt_shared_preferences/src/core/storage_event.dart';
import 'package:encrypt_shared_preferences/src/migration/migration.dart';
import 'package:encrypt_shared_preferences/src/migration/migration.dart'
    as migration show deleteMigratedSource;
import 'package:encrypt_shared_preferences/src/core/native_options.dart';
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
  /// [StorageBackend.dart] needs a [key] of at least 16 characters (use a
  /// long random secret) and rejects [encryptor]; it stores data in its own
  /// format, separate from legacy data, and never reads or migrates it.
  /// Reading data written with a different key throws
  /// `StorageCorruptedException` and leaves the data untouched.
  /// [StorageBackend.native] (Android API 23+, iOS 13+) takes neither: the
  /// key is generated on the device, protected by the Android Keystore or the
  /// iOS Keychain, and never reaches Dart. [nativeOptions] configures it
  /// (iOS Keychain accessibility). [transport] applies only to it. Check [capabilities] first. A
  /// native store whose key was lost throws `StorageKeyUnavailableException`;
  /// see [resetNativeStorage].
  /// An invalid combination throws [ArgumentError] and an unavailable backend
  /// throws `StorageBackendUnavailableException`, both before any state
  /// changes. The package never falls back to another backend.
  static Future<void> initializeWith({
    String? key,
    IEncryptor? encryptor,
    StorageBackend backend = StorageBackend.legacy,
    NativeTransport? transport,
    NativeStorageOptions? nativeOptions,
  }) async {
    validateBackendConfig(
      backend: backend,
      key: key,
      encryptor: encryptor,
      transport: transport,
      nativeOptions: nativeOptions,
    );
    final next = switch (backend) {
      StorageBackend.legacy =>
        LegacyAsyncBackend(SharedPreferencesDecoratorAsync(
          encryptor: encryptor ?? AESEncryptor(),
          key: key!,
          onChange: _hub.record,
        )),
      StorageBackend.dart =>
        await DartAsyncBackend.open(secret: key!, onChange: _hub.record),
      StorageBackend.native => await NativeAsyncBackend.open(
          onChange: _hub.record, options: nativeOptions),
    };
    final previous = _backend;
    _backend = next;
    if (previous case final ClosableBackend closable) await closable.close();
    final revision = next.initialRevision;
    if (revision != null) _hub.seed(revision);
    _hub.onSubscribe ??= _synchronizeQuietly;
    if (backend != StorageBackend.legacy) {
      LifecycleSync.instance.register('EncryptedSharedPreferencesAsync', _synchronizeQuietly);
    }
  }

  /// Reconciliation started by a subscription or the app lifecycle. Errors
  /// (for example a locked device) surface on the next explicit call.
  static Future<void> _synchronizeQuietly() async {
    try {
      await _backend?.synchronize();
    } catch (_) {}
  }

  /// Typed change events for [key], for [keys], or for every key when both
  /// are null. Store-wide events (`cleared`, `reset`, `resynced`) reach every
  /// subscriber. Events never carry values: read the latest value after
  /// receiving one.
  ///
  /// With [StorageBackend.native], events come from native storage and
  /// include changes made by other Flutter engines and by native code.
  /// Subscribing reconciles first, so changes made while nothing was
  /// listening are reported too. Events are not a durable queue: anything
  /// missed is recovered by reconciliation. Reconciled events report
  /// `updated` for keys that were created or updated, and carry no origin; a
  /// `resynced` event means individual changes could not be replayed.
  ///
  /// With [StorageBackend.legacy], events cover writes made through this
  /// instance only, as in 1.x.
  Stream<StorageEvent> observeEvents({String? key, Set<String>? keys}) =>
      _hub.observeEvents(key: key, keys: keys);

  /// The store's latest revision, after reconciling. It increases by one
  /// for every committed change. With [StorageBackend.legacy] it counts the
  /// changes made through this instance since it was initialised.
  Future<int> revision() async {
    await synchronize();
    return _hub.revision;
  }

  /// Re-encrypts the native store under a newly generated data key and
  /// retires the old key once every value has moved. Values, revisions of
  /// individual keys and observers are unaffected; observers receive a
  /// `keyRotated` event. Safe against interruption: a crash at any step
  /// leaves the store readable, and the next open finishes or undoes the
  /// rotation. Only [StorageBackend.native] supports rotation.
  Future<KeyRotationResult> rotateEncryptionKey() async {
    final backend = _store;
    if (backend is! RotatableBackend) {
      throw UnsupportedError('rotateEncryptionKey() requires StorageBackend.native');
    }
    final result = await (backend as RotatableBackend).rotateKey();
    return KeyRotationResult(keyVersion: result.keyVersion, revision: result.revision);
  }

  /// Copies data from [from] into [to] (only [StorageBackend.native] in this
  /// release) in one verified commit, and records the migration so it is not
  /// repeated. It never runs by itself: choosing a backend in
  /// [initializeWith] never migrates.
  ///
  /// The source is read with the same code that wrote it, including a custom
  /// `IEncryptor`, and is left untouched; delete it afterwards with
  /// [deleteMigratedSource]. 1.x stored every scalar as a string, so values
  /// migrate as untyped strings that typed getters read as 1.x did; give
  /// [typeHints] (`{'count': int}`) to store real types. [keys] limits the
  /// migration to those names.
  ///
  /// Native writes the merged store to a staging file, decrypts it again and
  /// checks every value against a SHA-256 digest computed from the source
  /// before committing with one atomic rename. A crash at any point leaves
  /// the target as it was. Entries that cannot be read are reported in
  /// [MigrationReport.failedKeys], or abort the migration with
  /// [failOnUnreadable]. A target that already holds data throws
  /// [MigrationConflictException] unless [conflictPolicy] allows merging.
  static Future<MigrationReport> migrate({
    required MigrationSource from,
    StorageBackend to = StorageBackend.native,
    ConflictPolicy conflictPolicy = ConflictPolicy.fail,
    Map<String, Type> typeHints = const {},
    Set<String>? keys,
    bool failOnUnreadable = false,
    bool force = false,
  }) =>
      runMigration(
          source: from,
          to: to,
          conflictPolicy: conflictPolicy,
          typeHints: typeHints,
          keys: keys,
          failOnUnreadable: failOnUnreadable,
          force: force);

  /// Removes from the source exactly the entries [report] migrated. Failed,
  /// skipped and unreadable entries are kept. Call it only after checking
  /// the report.
  static Future<void> deleteMigratedSource(MigrationReport report) =>
      migration.deleteMigratedSource(report);

  /// Reconciles with storage now and reports missed changes to observers.
  /// Runs automatically when a listener subscribes, when the app returns to
  /// the foreground, and when a gap in events is detected. A no-op with
  /// [StorageBackend.legacy].
  Future<void> synchronize() => _store.synchronize();

  /// What this device supports, including whether [StorageBackend.native]
  /// can be initialised and why not.
  static Future<StorageCapabilities> capabilities() => queryCapabilities();

  /// Deletes the native store's data and encryption key and starts an empty
  /// store. This is the only way out of `StorageKeyUnavailableException`.
  /// All native data is lost; observers receive a `reset` event.
  static Future<void> resetNativeStorage() async {
    final backend = _backend;
    if (backend is NativeAsyncBackend) {
      await backend.reset();
    } else {
      await NativeStoreClient(nativeDefaultStore).reset();
    }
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
