/// What kind of change a [StorageEvent] describes.
enum StorageEventType {
  /// A key that did not exist was written.
  created,

  /// An existing key was written.
  updated,

  /// A key was removed.
  removed,

  /// The whole store was cleared. Emitted once, after the per-key
  /// [removed] events. Its [StorageEvent.key] is `null`.
  cleared,

  /// The store's data and key were deleted on request and a new, empty store
  /// started. Its [StorageEvent.key] is `null`.
  reset,

  /// Events were missed and could not be replayed one by one (history was
  /// trimmed, or the store was reset elsewhere). Re-read what you display.
  /// Its [StorageEvent.key] is `null`.
  resynced,

  /// The store was re-encrypted under a new data key. Values are unchanged.
  /// Its [StorageEvent.key] is `null`.
  keyRotated,

  /// A migration into this store committed. Per-key `created` / `updated`
  /// events for the migrated keys precede it. Its [StorageEvent.key] is
  /// `null`.
  migrationCompleted,
}

/// A change to the store. Never contains values or key material.
class StorageEvent {
  /// The affected key, or `null` for store-wide events such as
  /// [StorageEventType.cleared].
  final String? key;

  /// What happened.
  final StorageEventType type;

  /// The store revision after this change. Increases by one per mutation.
  final int revision;

  /// Where the change came from, if known.
  final String? origin;

  const StorageEvent({
    required this.key,
    required this.type,
    required this.revision,
    this.origin,
  });

  @override
  String toString() =>
      'StorageEvent(key: $key, type: ${type.name}, revision: $revision)';
}

/// Receives every mutation made through a backend.
///
/// [notify] mirrors the `notify` argument of the call that made the change.
/// Backends that keep a persistent revision pass it as [revision]; otherwise
/// the receiver counts mutations itself.
typedef StorageChangeCallback = void Function(
    String? key, StorageEventType type, bool notify,
    [int? revision, String? origin]);
