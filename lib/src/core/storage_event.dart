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

/// Receives every mutation made through a decorator.
///
/// [notify] mirrors the `notify` argument of the call that made the change.
typedef StorageChangeCallback = void Function(
    String? key, StorageEventType type, bool notify);
