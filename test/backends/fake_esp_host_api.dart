import 'dart:async';

import 'package:encrypt_shared_preferences/src/format/payload.dart';
import 'package:encrypt_shared_preferences/src/native/generated/esp_api.g.dart';
import 'package:encrypt_shared_preferences/src/native/native_client.dart';
import 'package:flutter/services.dart';

/// An in-memory stand-in for the native engine with the same rules: unchanged
/// writes commit nothing, missing keys are skipped on removal, every commit
/// adds one revision, and events carry the writer's origin but no values.
class FakeEspHostApi extends EspHostApi {
  final events = StreamController<NativeEvent>.broadcast(sync: true);
  final Map<String, NativeEntry> entries = {};
  final Map<String, int> entryRevisions = {};
  final Map<String, int> tombstones = {};
  int revision = 0;

  /// `changesSince` older than this is incomplete (trimmed history).
  int horizon = 0;

  /// When set, writes wait for it before committing (a write in flight).
  Completer<void>? gate;

  /// When false, commits send no events (as if the engine missed them).
  bool sendEvents = true;

  /// When set, `open` fails with this native error code.
  String? openError;
  int openCalls = 0;

  void _emit(String? key, NativeEventType type, String origin) {
    if (!sendEvents) return;
    events.add(NativeEvent(
        storeName: 'default', key: key, type: type, revision: revision, origin: origin));
  }

  /// Sends an event again, as a duplicate delivery would.
  void replay(NativeEvent event) => events.add(event);

  static bool _same(NativeEntry? a, NativeEntry b) =>
      a != null &&
      a.type == b.type &&
      a.value == b.value &&
      (a.listValue?.join('\u0000') == b.listValue?.join('\u0000'));

  @override
  Future<NativeCapabilities> capabilities(String storeName) async =>
      NativeCapabilities(available: true, platformVersion: '34', hardwareBackedKey: true);

  final List<NativeOpenOptions> openOptions = [];

  @override
  Future<NativeSnapshot> open(String storeName, NativeOpenOptions options) async {
    openCalls++;
    openOptions.add(options);
    if (openError != null) throw PlatformException(code: openError!, message: 'from fake');
    return NativeSnapshot(revision: revision, entries: entries.values.toList());
  }

  @override
  Future<NativeEntry?> get(String storeName, String key) async => entries[key];

  @override
  Future<List<String>> keys(String storeName) async => entries.keys.toList();

  @override
  Future<NativeWriteResult> putAll(
      String storeName, List<NativeEntry> values, String origin) async {
    await gate?.future;
    final changed = values.where((e) => !_same(entries[e.key], e)).toList();
    if (changed.isEmpty) {
      return NativeWriteResult(revision: revision, changedKeys: [], createdKeys: []);
    }
    revision++;
    final created = [for (final e in changed) if (!entries.containsKey(e.key)) e.key];
    for (final e in changed) {
      entries[e.key] = e;
      entryRevisions[e.key] = revision;
      tombstones.remove(e.key);
    }
    for (final e in changed) {
      _emit(e.key, created.contains(e.key) ? NativeEventType.created : NativeEventType.updated,
          origin);
    }
    return NativeWriteResult(
        revision: revision, changedKeys: [for (final e in changed) e.key], createdKeys: created);
  }

  @override
  Future<NativeWriteResult> removeAll(
      String storeName, List<String> keys, bool clear, String origin) async {
    final removed = clear ? entries.keys.toList() : keys.where(entries.containsKey).toList();
    if (removed.isEmpty && !clear) {
      return NativeWriteResult(revision: revision, changedKeys: [], createdKeys: []);
    }
    revision++;
    for (final key in removed) {
      entries.remove(key);
      entryRevisions.remove(key);
      tombstones[key] = revision;
    }
    for (final key in removed) {
      _emit(key, NativeEventType.removed, origin);
    }
    if (clear) _emit(null, NativeEventType.cleared, origin);
    return NativeWriteResult(revision: revision, changedKeys: removed, createdKeys: []);
  }

  @override
  Future<NativeChanges> changesSince(String storeName, int sinceRevision) async {
    if (sinceRevision < horizon || sinceRevision > revision) {
      return NativeChanges(revision: revision, complete: false, changes: []);
    }
    final changes = [
      for (final MapEntry(:key, value: r) in entryRevisions.entries)
        if (r > sinceRevision) NativeChange(key: key, type: NativeEventType.updated, revision: r),
      for (final MapEntry(:key, value: r) in tombstones.entries)
        if (r > sinceRevision) NativeChange(key: key, type: NativeEventType.removed, revision: r),
    ]..sort((a, b) => a.revision.compareTo(b.revision));
    return NativeChanges(revision: revision, complete: true, changes: changes);
  }

  @override
  Future<void> reset(String storeName, String origin) async {
    entries.clear();
    entryRevisions.clear();
    tombstones.clear();
    openError = null;
    revision++;
    horizon = revision;
    _emit(null, NativeEventType.reset, origin);
  }

  int keyVersion = 1;
  final Map<String, String> migrations = {};

  /// When set, `migrate` corrupts this key's value before verifying, as a
  /// faulty write would.
  String? corruptOnMigrate;

  @override
  Future<NativeRotationResult> rotateKey(String storeName, String origin) async {
    revision++;
    keyVersion++;
    _emit(null, NativeEventType.keyRotated, origin);
    return NativeRotationResult(revision: revision, keyVersion: keyVersion);
  }

  @override
  Future<NativeMigrationResult> migrate(
      String storeName, NativeMigrationRequest request, String origin) async {
    if (migrations.containsKey(request.source) && !request.force) {
      return NativeMigrationResult(
          revision: revision, migratedKeys: [], skippedKeys: [], alreadyMigrated: true);
    }
    if (request.policy == NativeConflictPolicy.fail && entries.isNotEmpty) {
      throw PlatformException(code: 'conflict', message: 'target not empty');
    }
    final migrated = <NativeEntry>[];
    final skipped = <String>[];
    for (final e in request.entries) {
      if (entries.containsKey(e.key) && request.policy == NativeConflictPolicy.keepTarget) {
        skipped.add(e.key);
      } else {
        migrated.add(e.key == corruptOnMigrate
            ? NativeEntry(key: e.key, type: e.type, value: 'corrupted', listValue: e.listValue)
            : e);
      }
    }
    for (final e in migrated) {
      if (valueDigest(fromNative(e)) != request.digests[e.key]) {
        throw PlatformException(code: 'verification-failed', message: 'did not verify');
      }
    }
    revision++;
    final created = [for (final e in migrated) if (!entries.containsKey(e.key)) e.key];
    for (final e in migrated) {
      entries[e.key] = e;
      entryRevisions[e.key] = revision;
      tombstones.remove(e.key);
    }
    migrations[request.source] = request.id;
    for (final e in migrated) {
      _emit(e.key, created.contains(e.key) ? NativeEventType.created : NativeEventType.updated, origin);
    }
    _emit(null, NativeEventType.migrationCompleted, origin);
    return NativeMigrationResult(
        revision: revision,
        migratedKeys: [for (final e in migrated) e.key],
        skippedKeys: skipped,
        alreadyMigrated: false);
  }

  /// Simulates a write by another engine or by native code.
  Future<void> foreignPut(String key, String value, {String origin = 'native'}) =>
      putAll('default', [NativeEntry(key: key, type: NativeValueType.string, value: value)],
          origin);
}
