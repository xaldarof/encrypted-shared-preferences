import 'dart:async';

import 'storage_event.dart';

/// Turns store mutations into [StorageEvent]s and key-name notifications.
///
/// One hub lives for the lifetime of each facade class, independent of
/// `initialize`, so subscriptions made before a re-initialisation keep
/// receiving events afterwards.
class EventHub {
  final StreamController<StorageEvent> _events =
      StreamController<StorageEvent>.broadcast();

  int _revision = 0;

  /// The number of mutations recorded so far.
  int get revision => _revision;

  /// Every event, in revision order.
  Stream<StorageEvent> get events => _events.stream;

  /// Key names of per-key events, in the shape of the 1.x `observe()` API.
  Stream<String> get keys => _events.stream
      .where((event) => event.key != null)
      .map((event) => event.key!);

  /// Key names, filtered to [key] when it is given.
  Stream<String> observe({String? key}) {
    if (key == null) return keys;
    return keys.where((event) => event == key);
  }

  /// Key names, filtered to [keys].
  Stream<String> observeSet({required Set<String> keys}) {
    assert(keys.isNotEmpty);
    return this.keys.where(keys.contains);
  }

  /// Records a mutation. The revision always advances; an event is emitted
  /// only when [notify] is true.
  void record(String? key, StorageEventType type, bool notify) {
    _revision++;
    if (notify) {
      _events.add(StorageEvent(key: key, type: type, revision: _revision));
    }
  }
}
