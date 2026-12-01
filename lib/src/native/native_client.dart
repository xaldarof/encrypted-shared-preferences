import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/errors.dart';
import '../core/native_options.dart';
import '../core/storage_backend.dart';
import '../core/storage_event.dart';
import '../format/payload.dart';
import 'generated/esp_api.g.dart';

/// Talks to the native storage engine for one store over the Pigeon
/// MethodChannel transport, mapping native failures to typed exceptions.
class NativeStoreClient {
  NativeStoreClient(this.storeName,
      {EspHostApi? api, Stream<NativeEvent>? events})
      : origin = 'engine:${_randomId()}',
        _api = api ?? debugApiOverride ?? EspHostApi(),
        _events = events ?? debugEventsOverride ?? _platformEvents;

  /// Test hooks replacing the platform channel.
  @visibleForTesting
  static EspHostApi? debugApiOverride;
  @visibleForTesting
  static Stream<NativeEvent>? debugEventsOverride;

  /// One event channel stream per isolate, shared by every client. Each call
  /// to `storageEvents()` creates another Dart stream on the same channel
  /// name; a second one replaces the first one's message handler, and
  /// cancelling either cancels the native side for both.
  static final Stream<NativeEvent> _platformEvents = storageEvents();

  final String storeName;

  /// Identifies this Dart isolate's writes in native events.
  final String origin;

  final EspHostApi _api;
  final Stream<NativeEvent> _events;

  static String _randomId() {
    final random = Random.secure();
    return List.generate(
        8, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  /// Every event for this store, from every writer, in the order native
  /// committed them. [debugDropEvents] simulates an engine missing events.
  Stream<NativeEvent> get storeEvents =>
      _events.where((event) => event.storeName == storeName && !debugDropEvents);

  /// Test hook: while true, events are dropped as if the engine had missed
  /// them, so reconciliation can be exercised.
  @visibleForTesting
  static bool debugDropEvents = false;

  /// The origin tag sent with writes made with `notify: false`. Its events
  /// still advance the revision but are not emitted.
  String get silentOrigin => '$origin:silent';

  /// Whether [eventOrigin] marks a write made by this client.
  bool isOwn(String? eventOrigin) => eventOrigin == origin || eventOrigin == silentOrigin;

  bool isSilent(String? eventOrigin) => eventOrigin == silentOrigin;

  Future<NativeCapabilities> capabilities() =>
      _call(() => _api.capabilities(storeName));

  Future<NativeSnapshot> open([NativeStorageOptions? options]) =>
      _call(() => _api.open(storeName, _openOptions(options)));

  /// The options sent with the first open; later opens resend them, since
  /// native refuses a store reopened with different options.
  NativeStorageOptions? _options;

  NativeOpenOptions _openOptions(NativeStorageOptions? options) {
    _options = options ?? _options ?? const NativeStorageOptions();
    return NativeOpenOptions(
        accessibility: switch (_options!.iosAccessibility) {
      IosKeychainAccessibility.afterFirstUnlockThisDeviceOnly =>
        NativeAccessibility.afterFirstUnlockThisDeviceOnly,
      IosKeychainAccessibility.afterFirstUnlock =>
        NativeAccessibility.afterFirstUnlock,
    });
  }

  Future<StoredEntry?> get(String key) async {
    final entry = await _call(() => _api.get(storeName, key));
    return entry == null ? null : fromNative(entry);
  }

  Future<List<String>> keys() => _call(() => _api.keys(storeName));

  Future<NativeWriteResult> putAll(Map<String, StoredEntry> entries, {bool notify = true}) =>
      _call(() => _api.putAll(storeName, [for (final e in entries.entries) toNative(e.key, e.value)],
          notify ? origin : silentOrigin));

  Future<NativeWriteResult> removeAll(List<String> keys, {bool clear = false, bool notify = true}) =>
      _call(() => _api.removeAll(storeName, keys, clear, notify ? origin : silentOrigin));

  Future<NativeChanges> changesSince(int revision) =>
      _call(() => _api.changesSince(storeName, revision));

  Future<void> reset() => _call(() => _api.reset(storeName, origin));

  Future<NativeRotationResult> rotateKey() => _call(() => _api.rotateKey(storeName, origin));

  Future<NativeMigrationResult> migrate(NativeMigrationRequest request) =>
      _call(() => _api.migrate(storeName, request, origin));

  static Future<T> _call<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (e) {
      throw mapPlatformException(e);
    } on MissingPluginException {
      throw StorageBackendUnavailableException(StorageBackend.native,
          'no native implementation on ${defaultTargetPlatform.name}');
    }
  }
}

/// Maps a native error code to the package's exception types.
Object mapPlatformException(PlatformException e) {
  final reason = e.message ?? e.code;
  return switch (e.code) {
    'key-unavailable' => StorageKeyUnavailableException(reason),
    'corrupted' => StorageCorruptedException(reason),
    'format' => StorageFormatException(reason),
    'locked' => StorageLockedException(reason),
    'conflict' => MigrationConflictException(reason),
    'verification-failed' => MigrationException(reason),
    'unavailable' =>
      StorageBackendUnavailableException(StorageBackend.native, reason),
    // Pigeon's code when no native handler answers: the plugin is missing
    // on this platform or not registered with this engine.
    'channel-error' => StorageBackendUnavailableException(StorageBackend.native,
        'no native implementation is registered: $reason'),
    _ => e,
  };
}

/// A native event as the Dart event type.
StorageEventType eventTypeOf(NativeEventType type) => switch (type) {
      NativeEventType.created => StorageEventType.created,
      NativeEventType.updated => StorageEventType.updated,
      NativeEventType.removed => StorageEventType.removed,
      NativeEventType.cleared => StorageEventType.cleared,
      NativeEventType.reset => StorageEventType.reset,
      NativeEventType.keyRotated => StorageEventType.keyRotated,
      NativeEventType.migrationCompleted => StorageEventType.migrationCompleted,
    };

NativeEntry toNative(String key, StoredEntry entry) {
  final type = switch (entry.type) {
    ValueType.string => NativeValueType.string,
    ValueType.integer => NativeValueType.integer,
    ValueType.decimal => NativeValueType.decimal,
    ValueType.boolean => NativeValueType.boolean,
    ValueType.stringList => NativeValueType.stringList,
    ValueType.legacyString => NativeValueType.legacyString,
  };
  return entry.type == ValueType.stringList
      ? NativeEntry(
          key: key, type: type, listValue: entry.value as List<String>)
      : NativeEntry(key: key, type: type, value: entry.value as String);
}

StoredEntry fromNative(NativeEntry entry) {
  final type = switch (entry.type) {
    NativeValueType.string => ValueType.string,
    NativeValueType.integer => ValueType.integer,
    NativeValueType.decimal => ValueType.decimal,
    NativeValueType.boolean => ValueType.boolean,
    NativeValueType.stringList => ValueType.stringList,
    NativeValueType.legacyString => ValueType.legacyString,
  };
  final Object value = type == ValueType.stringList
      ? List<String>.of(entry.listValue ?? const [])
      : entry.value ??
          (throw const StorageCorruptedException('native entry has no value'));
  return StoredEntry(type, value, 0);
}
