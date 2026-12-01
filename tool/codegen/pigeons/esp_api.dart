// Messages between the Dart native backend and the native storage engine.
//
// Values cross this channel only for reads and writes the app itself makes.
// Events never carry values, and key material never crosses it.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(PigeonOptions(
  dartPackageName: 'encrypt_shared_preferences',
  dartOut: '../../lib/src/native/generated/esp_api.g.dart',
  kotlinOut:
      '../../android/src/main/kotlin/io/github/xaldarof/encrypt_shared_preferences/EspApi.g.kt',
  kotlinOptions: KotlinOptions(
    package: 'io.github.xaldarof.encrypt_shared_preferences',
    errorClassName: 'EspFlutterError',
  ),
  swiftOut: '../../ios/Classes/EspApi.g.swift',
  swiftOptions: SwiftOptions(errorClassName: 'EspFlutterError'),
))

/// The type of a stored value; mirrors the payload type tags.
/// `legacyString` is a value migrated from 1.x without a type hint, read
/// with 1.x's coercions. New values are appended so raw indexes never change.
enum NativeValueType { string, integer, decimal, boolean, stringList, legacyString }

/// What a [NativeEvent] reports.
enum NativeEventType { created, updated, removed, cleared, reset, keyRotated, migrationCompleted }

/// One stored value. [value] holds scalars in their string form;
/// [listValue] holds string lists.
class NativeEntry {
  NativeEntry({
    required this.key,
    required this.type,
    this.value,
    this.listValue,
  });

  String key;
  NativeValueType type;
  String? value;
  List<String>? listValue;
}

/// When the iOS Keychain lets the store's key be read. Ignored on Android.
enum NativeAccessibility {
  /// After the first unlock following a restart; never leaves this device.
  afterFirstUnlockThisDeviceOnly,

  /// After the first unlock; travels with encrypted backups to a new device.
  afterFirstUnlock,
}

/// Options fixed when a store is first opened in a process.
class NativeOpenOptions {
  NativeOpenOptions({required this.accessibility});

  NativeAccessibility accessibility;
}

/// Every entry of a store and the store's revision.
class NativeSnapshot {
  NativeSnapshot({required this.revision, required this.entries});

  int revision;
  List<NativeEntry> entries;
}

/// Whether the native backend can run on this device.
class NativeCapabilities {
  NativeCapabilities({
    required this.available,
    required this.platformVersion,
    this.unavailableReason,
    this.hardwareBackedKey,
  });

  bool available;

  /// Android API level or iOS version.
  String platformVersion;
  String? unavailableReason;

  /// Null until the store's key exists.
  bool? hardwareBackedKey;
}

/// The outcome of a write. Keys whose value did not change are in neither
/// list and produce no event.
class NativeWriteResult {
  NativeWriteResult({
    required this.revision,
    required this.changedKeys,
    required this.createdKeys,
  });

  int revision;

  /// Keys created, updated or removed by the write.
  List<String> changedKeys;

  /// The subset of [changedKeys] that did not exist before.
  List<String> createdKeys;
}

/// One change reported by `changesSince`. Never contains values.
class NativeChange {
  NativeChange({required this.key, required this.type, required this.revision});

  String key;

  /// `updated` for keys that exist (created and updated are not told apart),
  /// `removed` for removed keys.
  NativeEventType type;
  int revision;
}

/// What changed after a revision. When [complete] is false, history was
/// trimmed (or the store was reset) and the caller must reload everything.
class NativeChanges {
  NativeChanges({required this.revision, required this.complete, required this.changes});

  int revision;
  bool complete;
  List<NativeChange> changes;
}

/// The outcome of a key rotation.
class NativeRotationResult {
  NativeRotationResult({required this.revision, required this.keyVersion});

  int revision;
  int keyVersion;
}

enum NativeConflictPolicy { fail, keepTarget, overwrite }

/// A migration into a native store. [digests] hold the SHA-256 of each
/// value's canonical form as the source read it.
class NativeMigrationRequest {
  NativeMigrationRequest({
    required this.id,
    required this.source,
    required this.entries,
    required this.digests,
    required this.policy,
    required this.force,
  });

  String id;
  String source;
  List<NativeEntry> entries;
  Map<String, String> digests;
  NativeConflictPolicy policy;
  bool force;
}

class NativeMigrationResult {
  NativeMigrationResult({
    required this.revision,
    required this.migratedKeys,
    required this.skippedKeys,
    required this.alreadyMigrated,
  });

  int revision;
  List<String> migratedKeys;
  List<String> skippedKeys;
  bool alreadyMigrated;
}

/// A committed change. Never contains values.
class NativeEvent {
  NativeEvent({
    required this.storeName,
    required this.type,
    required this.revision,
    this.key,
    this.origin,
  });

  String storeName;
  String? key;
  NativeEventType type;
  int revision;
  String? origin;
}

@HostApi()
abstract class EspHostApi {
  NativeCapabilities capabilities(String storeName);

  /// Opens (creating on first use) [storeName] and returns its entries.
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  NativeSnapshot open(String storeName, NativeOpenOptions options);

  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  NativeEntry? get(String storeName, String key);

  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  List<String> keys(String storeName);

  /// Writes [entries] in one atomic commit.
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  NativeWriteResult putAll(String storeName, List<NativeEntry> entries, String origin);

  /// Removes [keys] in one atomic commit; with [clear], every key and a
  /// store-wide cleared event.
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  NativeWriteResult removeAll(
      String storeName, List<String> keys, bool clear, String origin);

  /// Changes committed after [sinceRevision], oldest first.
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  NativeChanges changesSince(String storeName, int sinceRevision);

  /// Re-encrypts the store under a new data key and retires the old one.
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  NativeRotationResult rotateKey(String storeName, String origin);

  /// Imports a verified migration in one atomic commit.
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  NativeMigrationResult migrate(
      String storeName, NativeMigrationRequest request, String origin);

  /// Deletes the store's data and key. The only way out of a lost-key state.
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  void reset(String storeName, String origin);
}

@EventChannelApi()
abstract class EspEventApi {
  NativeEvent storageEvents();
}
