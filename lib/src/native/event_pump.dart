import 'dart:async';

import 'generated/esp_api.g.dart';
import 'native_client.dart';

/// What the pump asks its backend to do.
abstract interface class EventPumpTarget {
  /// Applies one committed change: refresh any cached value, then emit.
  /// [own] is true for this client's writes, [silent] for those made with
  /// `notify: false`.
  Future<void> apply(String? key, NativeEventType type, int revision, String? origin,
      {required bool own, required bool silent});

  /// History is unavailable: reload everything and report what differs.
  Future<void> reloadAll(int revision);
}

/// Orders the native event stream for one store and repairs gaps.
///
/// Native commits each change with a revision one higher than the last and
/// dispatches its events in that order; several events can share a revision
/// (one commit, several keys). The pump therefore:
///
/// * drops events at or below the last fully seen revision (duplicates);
/// * applies events at the next revision, remembering which it has seen;
/// * on a gap (a revision more than one ahead), and whenever [synchronize]
///   is called, asks native for `changesSince` and replays them, or reloads
///   everything when history was trimmed or the store was reset.
///
/// Events are not a durable queue: anything missed while an engine was
/// paused or detached is recovered by reconciliation, not redelivered.
class NativeEventPump {
  NativeEventPump(this._client, this._target, int revision) : _last = revision;

  final NativeStoreClient _client;
  final EventPumpTarget _target;
  StreamSubscription<NativeEvent>? _subscription;
  Future<void> _queue = Future<void>.value();

  int _last;

  /// True when every event at [_last] has been handled.
  bool _complete = true;
  final Set<String> _seenAtLast = {};

  int get revision => _last;

  void start() {
    _subscription = _client.storeEvents.listen((event) => _enqueue(() => _handle(event)));
  }

  Future<void> stop() async => _subscription?.cancel();

  Future<void> _enqueue(Future<void> Function() task) {
    final done = Completer<void>();
    _queue = _queue.then((_) async {
      try {
        await task();
        done.complete();
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    });
    return done.future;
  }

  /// Reconciles with native storage; completes once missed changes have been
  /// applied.
  Future<void> synchronize() => _enqueue(_reconcile);

  /// Identifies an event within one revision. Created and updated count as
  /// the same kind, because `changesSince` reports both as updated.
  static String _id(String? key, NativeEventType type) {
    final kind = switch (type) {
      NativeEventType.created || NativeEventType.updated => 'set',
      _ => type.name,
    };
    return '$kind:${key ?? ''}';
  }

  Future<void> _handle(NativeEvent event) async {
    final revision = event.revision;
    final id = _id(event.key, event.type);
    if (revision < _last) return;
    if (revision == _last) {
      if (_complete || !_seenAtLast.add(id)) return;
    } else if (revision == _last + 1 || (revision > _last && event.type == NativeEventType.reset)) {
      // A reset starts a new history right after the old one; it is applied
      // directly instead of being treated as a gap.
      _last = revision;
      _complete = false;
      _seenAtLast
        ..clear()
        ..add(id);
    } else {
      await _reconcile();
      return;
    }
    await _target.apply(event.key, event.type, revision, event.origin,
        own: _client.isOwn(event.origin), silent: _client.isSilent(event.origin));
  }

  Future<void> _reconcile() async {
    // When the last commit was only partly seen, ask from the one before it
    // and skip what was already applied.
    final since = _complete ? _last : _last - 1;
    final changes = await _client.changesSince(since);
    if (!changes.complete) {
      await _target.reloadAll(changes.revision);
    } else {
      for (final change in changes.changes) {
        if (change.revision == _last && _seenAtLast.contains(_id(change.key, change.type))) {
          continue;
        }
        await _target.apply(change.key, change.type, change.revision, null,
            own: false, silent: false);
      }
    }
    _last = changes.revision;
    _complete = true;
    _seenAtLast.clear();
  }
}
