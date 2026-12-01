import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../backends/dart_backend.dart';
import '../backends/dart_store_engine.dart';
import '../backends/native_backend.dart';
import '../core/errors.dart';
import '../core/storage_backend.dart';
import '../crypto/aes.dart';
import '../crypto/encryptor.dart';
import '../format/crypto.dart';
import '../format/payload.dart';
import '../native/generated/esp_api.g.dart';
import '../native/native_client.dart';

/// Which `shared_preferences` store a source lives in. 1.x's
/// `EncryptedSharedPreferences` used [sharedPreferences] and
/// `EncryptedSharedPreferencesAsync` used [sharedPreferencesAsync]; on
/// Android these are separate files, so each is migrated on its own.
enum LegacyStore { sharedPreferences, sharedPreferencesAsync }

/// How a migration treats keys that already exist in the target store.
enum ConflictPolicy {
  /// Refuse to migrate into a store that holds any data.
  fail,

  /// Keep the target's value; the source's is reported as skipped.
  keepTarget,

  /// Replace the target's value with the source's.
  overwrite,
}

/// Where migrated data comes from.
sealed class MigrationSource {
  const MigrationSource();

  /// Data written by 1.x (or by [StorageBackend.legacy]) with [key] and,
  /// when the app used one, its custom [encryptor].
  const factory MigrationSource.legacy({
    required String key,
    IEncryptor? encryptor,
    LegacyStore store,
  }) = LegacyMigrationSource;

  /// Data written by [StorageBackend.dart] with [key].
  const factory MigrationSource.dart({required String key, LegacyStore store}) =
      DartMigrationSource;

  /// Identifies the source in the target's migration record.
  String get id;
}

class LegacyMigrationSource extends MigrationSource {
  final String key;
  final IEncryptor? encryptor;
  final LegacyStore store;

  const LegacyMigrationSource(
      {required this.key, this.encryptor, this.store = LegacyStore.sharedPreferences});

  @override
  String get id => 'legacy:${store.name}';
}

class DartMigrationSource extends MigrationSource {
  final String key;
  final LegacyStore store;

  const DartMigrationSource({required this.key, this.store = LegacyStore.sharedPreferences});

  @override
  String get id => 'dart:${store.name}';
}

/// What a migration did.
class MigrationReport {
  MigrationReport._({
    required this.source,
    required this.revision,
    required this.migratedKeys,
    required this.skippedKeys,
    required this.failedKeys,
    required this.unreadableEntries,
    required this.alreadyMigrated,
    required Map<String, String> rawKeys,
  }) : _rawKeys = rawKeys;

  final MigrationSource source;

  /// The target's revision after the migration.
  final int revision;

  /// Keys now in the target with the source's value.
  final Set<String> migratedKeys;

  /// Keys left as the target had them ([ConflictPolicy.keepTarget]).
  final Set<String> skippedKeys;

  /// Keys whose name decrypted but whose value could not be read or typed,
  /// with the reason. They stay in the source.
  final Map<String, String> failedKeys;

  /// Source entries whose name could not be decrypted with the given key:
  /// data from another library, or written by a pre-1.0 format. Left
  /// untouched.
  final int unreadableEntries;

  /// True when the target already recorded a migration from this source and
  /// `force` was not set; nothing was written.
  final bool alreadyMigrated;

  /// Source storage keys of the migrated entries, for [deleteMigratedSource].
  final Map<String, String> _rawKeys;
}

String _randomId() {
  final random = Random.secure();
  return List.generate(8, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

class _SourceEntry {
  _SourceEntry(this.rawKey, this.entry);
  final String rawKey;
  final StoredEntry entry;
}

class _SourceRead {
  final Map<String, _SourceEntry> entries = {};
  final Map<String, String> failed = {};
  int unreadable = 0;
}

/// The value of a 1.x entry with its type: from [typeHints] when given,
/// otherwise a string list or a [ValueType.legacyString].
StoredEntry _typed(String name, Object decrypted, Map<String, Type> typeHints) {
  if (decrypted is List<String>) return StoredEntry(ValueType.stringList, decrypted, 0);
  final text = decrypted as String;
  final hint = typeHints[name];
  if (hint == null) return StoredEntry(ValueType.legacyString, text, 0);
  if (hint == String) return StoredEntry(ValueType.string, text, 0);
  if (hint == int) {
    final value = int.tryParse(text);
    if (value == null) throw const FormatException('not an int');
    return StoredEntry.of(value, 0);
  }
  if (hint == double) {
    final value = double.tryParse(text);
    if (value == null) throw const FormatException('not a double');
    return StoredEntry.of(value, 0);
  }
  if (hint == bool) {
    if (text != 'true' && text != 'false') throw const FormatException('not a bool');
    return StoredEntry.of(text == 'true', 0);
  }
  throw FormatException('unsupported type hint $hint');
}

Future<Map<String, Object?>> _rawStore(LegacyStore store) async {
  switch (store) {
    case LegacyStore.sharedPreferences:
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      return {for (final key in prefs.getKeys()) key: prefs.get(key)};
    case LegacyStore.sharedPreferencesAsync:
      return SharedPreferencesAsync().getAll();
  }
}

Future<_SourceRead> _readLegacy(
    LegacyMigrationSource source, Map<String, Type> typeHints, Set<String>? only) async {
  final encryptor = source.encryptor ?? AESEncryptor();
  final read = _SourceRead();
  final raw = await _rawStore(source.store);
  for (final MapEntry(key: rawKey, :value) in raw.entries) {
    if (rawKey.startsWith('encrypt_shared_preferences.')) continue; // dart backend data
    // 1.x encrypts names deterministically, so a real entry's name
    // re-encrypts to exactly its storage key.
    String name;
    try {
      name = encryptor.decrypt(source.key, rawKey);
      if (name.isEmpty || encryptor.encrypt(source.key, name) != rawKey) throw const FormatException();
    } catch (_) {
      read.unreadable++;
      continue;
    }
    if (only != null && !only.contains(name)) continue;
    try {
      final Object decrypted = switch (value) {
        // 1.x stored "" unencrypted.
        '' => '',
        String() => encryptor.decrypt(source.key, value),
        List() => [for (final item in value) encryptor.decrypt(source.key, item as String)],
        _ => throw const FormatException('unexpected stored type'),
      };
      read.entries[name] = _SourceEntry(rawKey, _typed(name, decrypted, typeHints));
    } catch (e) {
      read.failed[name] = e is FormatException && e.message.isNotEmpty
          ? e.message
          : 'value cannot be decrypted with this key';
    }
  }
  return read;
}

Future<_SourceRead> _readDart(DartMigrationSource source, Set<String>? only) async {
  final storageKey = dartBackendStorageKey(defaultStoreName);
  final engine = await _openDartEngine(source);
  final read = _SourceRead();
  for (final key in engine.keys) {
    if (only != null && !only.contains(key)) continue;
    read.entries[key] = _SourceEntry(storageKey, engine[key]!);
  }
  return read;
}

Future<DartStoreEngine> _openDartEngine(DartMigrationSource source) async {
  final storageKey = dartBackendStorageKey(defaultStoreName);
  final key = deriveDartBackendKey(source.key, defaultStoreName);
  switch (source.store) {
    case LegacyStore.sharedPreferences:
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      return DartStoreEngine.open(
          storeName: defaultStoreName,
          key: key,
          read: () async => prefs.getString(storageKey),
          write: (value) => prefs.setString(storageKey, value));
    case LegacyStore.sharedPreferencesAsync:
      final prefs = SharedPreferencesAsync();
      return DartStoreEngine.open(
          storeName: defaultStoreName,
          key: key,
          read: () => prefs.getString(storageKey),
          write: (value) async {
            await prefs.setString(storageKey, value);
            return true;
          });
  }
}

/// Runs an explicit migration into [to]. See `EncryptedSharedPreferences.migrate`.
Future<MigrationReport> runMigration({
  required MigrationSource source,
  required StorageBackend to,
  ConflictPolicy conflictPolicy = ConflictPolicy.fail,
  Map<String, Type> typeHints = const {},
  Set<String>? keys,
  bool failOnUnreadable = false,
  bool force = false,
}) async {
  if (to != StorageBackend.native) {
    throw ArgumentError.value(to, 'to', 'only StorageBackend.native is supported as a target');
  }
  final read = switch (source) {
    LegacyMigrationSource() => await _readLegacy(source, typeHints, keys),
    DartMigrationSource() => await _readDart(source, keys),
  };
  if (failOnUnreadable && read.failed.isNotEmpty) {
    throw MigrationException(
        '${read.failed.length} entries could not be read; nothing was migrated');
  }

  final client = NativeStoreClient(nativeDefaultStore);
  await client.open();
  final digests = {
    for (final MapEntry(:key, value: e) in read.entries.entries) key: valueDigest(e.entry)
  };
  final result = await client.migrate(NativeMigrationRequest(
    id: _randomId(),
    source: source.id,
    entries: [for (final e in read.entries.entries) toNative(e.key, e.value.entry)],
    digests: digests,
    policy: switch (conflictPolicy) {
      ConflictPolicy.fail => NativeConflictPolicy.fail,
      ConflictPolicy.keepTarget => NativeConflictPolicy.keepTarget,
      ConflictPolicy.overwrite => NativeConflictPolicy.overwrite,
    },
    force: force,
  ));

  // Native verified the staged data before committing; read it back once
  // more through the same path the app will use.
  for (final key in result.migratedKeys) {
    final stored = await client.get(key);
    if (stored == null || valueDigest(stored) != digests[key]) {
      throw MigrationException('"$key" did not read back as migrated; the source is untouched');
    }
  }

  return MigrationReport._(
    source: source,
    revision: result.revision,
    migratedKeys: result.migratedKeys.toSet(),
    skippedKeys: result.skippedKeys.toSet(),
    failedKeys: read.failed,
    unreadableEntries: read.unreadable,
    alreadyMigrated: result.alreadyMigrated,
    rawKeys: {
      for (final key in result.migratedKeys) key: read.entries[key]!.rawKey,
    },
  );
}

/// Removes exactly the entries [report] migrated from the source store.
/// Failed, skipped and unreadable entries stay. Does nothing for a report of
/// an earlier migration (`alreadyMigrated`).
Future<void> deleteMigratedSource(MigrationReport report) async {
  if (report.alreadyMigrated || report.migratedKeys.isEmpty) return;
  switch (report.source) {
    case LegacyMigrationSource(:final store):
      final rawKeys = report._rawKeys.values.toSet();
      switch (store) {
        case LegacyStore.sharedPreferences:
          final prefs = await SharedPreferences.getInstance();
          for (final rawKey in rawKeys) {
            await prefs.remove(rawKey);
          }
        case LegacyStore.sharedPreferencesAsync:
          await SharedPreferencesAsync().clear(allowList: rawKeys);
      }
    case final DartMigrationSource source:
      final engine = await _openDartEngine(source);
      await engine.removeAll(report.migratedKeys, notify: false);
  }
}

/// The outcome of `rotateEncryptionKey`.
class KeyRotationResult {
  /// The new data-key version.
  final int keyVersion;

  /// The store's revision after the rotation.
  final int revision;

  const KeyRotationResult({required this.keyVersion, required this.revision});
}
