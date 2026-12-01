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

  /// Called when a listener subscribes through [observeEvents], so the
  /// backend can reconcile before events flow.
  void Function()? onSubscribe;

  /// The revision of the latest recorded mutation.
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

  /// Typed events for [key] or [keys] (all keys when both are null).
  /// Store-wide events (cleared, reset, resynced) reach every subscriber,
  /// since they concern every key. Subscribing triggers [onSubscribe].
  Stream<StorageEvent> observeEvents({String? key, Set<String>? keys}) {
    bool matches(StorageEvent event) {
      final eventKey = event.key;
      if (eventKey == null) return true;
      if (key != null && eventKey != key) return false;
      if (keys != null && !keys.contains(eventKey)) return false;
      return true;
    }

    return Stream<StorageEvent>.multi((controller) {
      final subscription = _events.stream.where(matches).listen(
          controller.addSync,
          onError: controller.addErrorSync,
          onDone: controller.closeSync);
      controller.onCancel = subscription.cancel;
      onSubscribe?.call();
    }, isBroadcast: true);
  }

  /// Sets the revision without an event, when a backend opens.
  void seed(int revision) => _revision = revision;

  /// Records a mutation. The revision becomes [revision] when the backend
  /// provides one, and advances by one otherwise. An event is emitted only
  /// when [notify] is true.
  void record(String? key, StorageEventType type, bool notify,
      [int? revision, String? origin]) {
    _revision = revision ?? _revision + 1;
    if (notify) {
      _events.add(StorageEvent(
          key: key, type: type, revision: _revision, origin: origin));
    }
  }
}
