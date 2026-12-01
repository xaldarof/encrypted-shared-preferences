import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../core/errors.dart';
import '../core/storage_event.dart';
import '../format/envelope_v2.dart';
import '../format/payload.dart';

/// The `dart` backend's store: every entry of one named store, held
/// decrypted in memory and persisted as a single v2 envelope (base64) under
/// one `shared_preferences` key.
///
/// * Mutations change memory immediately, so a read right after an
///   un-awaited write sees the new value, as with 1.x.
/// * Persisting is serialised; each persist writes the latest snapshot, so
///   queued writes coalesce and the stored revision only moves forward.
/// * One envelope per store makes every operation, including `clear` and
///   `setMap`, a single atomic write, and leaves no per-entry ciphertext to
///   swap between keys.
///
/// Writes from another isolate or engine to the same store are not merged:
/// the last persisted snapshot wins. Revision reconciliation arrives with the
/// reactive sync work.
class DartStoreEngine {
  /// The key version written into every envelope. The `dart` backend has a
  /// single key; rotation is a `native` feature.
  static const int keyVersion = 1;

  final String storeName;
  final Uint8List _key;
  final Future<String?> Function() _read;
  final Future<bool> Function(String) _write;
  final StorageChangeCallback? _onChange;

  Map<String, StoredEntry> _entries = {};
  int _revision = 0;
  int _persistedRevision = 0;
  Future<void> _queue = Future<void>.value();

  DartStoreEngine._(
      this.storeName, this._key, this._read, this._write, this._onChange);

  /// Opens the store, decrypting what is already persisted.
  ///
  /// Throws [StorageCorruptedException] or [StorageFormatException] when the
  /// persisted data cannot be read; nothing is written in that case.
  static Future<DartStoreEngine> open({
    required String storeName,
    required Uint8List key,
    required Future<String?> Function() read,
    required Future<bool> Function(String) write,
    StorageChangeCallback? onChange,
  }) async {
    final engine = DartStoreEngine._(storeName, key, read, write, onChange);
    await engine._load();
    return engine;
  }

  /// The revision of the latest mutation.
  int get revision => _revision;

  /// Re-reads the persisted store after pending writes have finished, and
  /// reports every key that differs from what this engine held: written by
  /// another isolate or engine since. If the stored revision went backwards
  /// (the data was replaced), a `resynced` event follows.
  Future<void> synchronize() async {
    await _queue;
    final before = Map.of(_entries);
    final beforeRevision = _revision;
    await _load();
    if (_revision == beforeRevision) return;
    final revision = _revision;
    for (final key in {...before.keys, ..._entries.keys}) {
      final old = before[key], now = _entries[key];
      if (now == null) {
        _onChange?.call(key, StorageEventType.removed, true, revision);
      } else if (old == null) {
        _onChange?.call(key, StorageEventType.created, true, revision);
      } else if (!old.sameContent(now)) {
        _onChange?.call(key, StorageEventType.updated, true, revision);
      }
    }
    if (revision < beforeRevision) {
      _onChange?.call(null, StorageEventType.resynced, true, revision);
    }
  }

  Future<void> _load() async {
    final raw = await _read();
    if (raw == null) {
      _entries = {};
      _revision = 0;
      _persistedRevision = 0;
      return;
    }
    final Uint8List bytes;
    try {
      bytes = base64Decode(raw);
    } on FormatException {
      throw const StorageCorruptedException('stored data is not base64');
    }
    final opened = EnvelopeV2.open(
      data: bytes,
      storeName: storeName,
      keyFor: (version) {
        if (version != keyVersion) {
          throw StorageFormatException('key version $version is unknown');
        }
        return _key;
      },
    );
    _entries = PayloadCodec.decode(opened.plaintext);
    _revision = opened.header.revision;
    _persistedRevision = _revision;
  }

  // ---- reads ---------------------------------------------------------------

  StoredEntry? operator [](String key) => _entries[key];

  Set<String> get keys => _entries.keys.toSet();

  // ---- mutations -----------------------------------------------------------

  /// Writes [values] (each a String, int, double, bool or List<String>) in
  /// one atomic persist. Throws [ArgumentError] before changing anything if a
  /// value has an unsupported type.
  Future<bool> putAll(Map<String, Object> values, {required bool notify}) {
    final revision = _revision + 1;
    final next = {
      for (final MapEntry(:key, :value) in values.entries)
        key: StoredEntry.of(value, revision),
    };
    if (next.isEmpty) return Future.value(true);
    final types = {
      for (final key in next.keys)
        key: _entries.containsKey(key)
            ? StorageEventType.updated
            : StorageEventType.created,
    };
    _revision = revision;
    _entries.addAll(next);
    return _persistThen(() {
      types.forEach((key, type) => _onChange?.call(key, type, notify, revision));
    });
  }

  /// Removes [keys] in one atomic persist. Every key is reported as removed,
  /// whether or not it existed, as in 1.x. With [cleared] a store-wide
  /// cleared event follows.
  Future<bool> removeAll(Iterable<String> keys,
      {required bool notify, bool cleared = false}) {
    final removed = keys.toList();
    final revision = ++_revision;
    for (final key in removed) {
      _entries.remove(key);
    }
    return _persistThen(() {
      for (final key in removed) {
        _onChange?.call(key, StorageEventType.removed, notify, revision);
      }
      if (cleared) {
        _onChange?.call(null, StorageEventType.cleared, notify, revision);
      }
    });
  }

  /// Persists the current snapshot, then runs [afterWrite] (the event
  /// emission) whether or not the write succeeded, because memory has
  /// already changed.
  Future<bool> _persistThen(void Function() afterWrite) {
    final done = Completer<bool>();
    _queue = _queue.then((_) async {
      try {
        done.complete(await _persistLatest());
      } catch (error, stack) {
        done.completeError(error, stack);
      } finally {
        afterWrite();
      }
    });
    return done.future;
  }

  Future<bool> _persistLatest() async {
    if (_persistedRevision == _revision) return true;
    final revision = _revision;
    final sealed = EnvelopeV2.seal(
      key: _key,
      keyVersion: keyVersion,
      revision: revision,
      storeName: storeName,
      plaintext: PayloadCodec.encode(_entries),
    );
    final ok = await _write(base64Encode(sealed));
    if (ok) _persistedRevision = revision;
    return ok;
  }
}
