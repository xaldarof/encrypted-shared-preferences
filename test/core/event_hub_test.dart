import 'package:encrypt_shared_preferences/src/core/event_hub.dart';
import 'package:encrypt_shared_preferences/src/core/storage_event.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('revision advances on every mutation, events only when notified',
      () async {
    final hub = EventHub();
    final events = <StorageEvent>[];
    final sub = hub.events.listen(events.add);
    hub.record('a', StorageEventType.created, true);
    hub.record('a', StorageEventType.updated, false);
    hub.record('a', StorageEventType.removed, true);
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(hub.revision, 3);
    expect(events.map((e) => (e.key, e.type, e.revision)), [
      ('a', StorageEventType.created, 1),
      ('a', StorageEventType.removed, 3),
    ]);
  });

  test('store-wide events are not emitted as key names', () async {
    final hub = EventHub();
    final keys = <String>[];
    final sub = hub.keys.listen(keys.add);
    hub.record('a', StorageEventType.removed, true);
    hub.record(null, StorageEventType.cleared, true);
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(keys, ['a']);
  });

  test('observe and observeSet filter key names', () async {
    final hub = EventHub();
    final one = <String>[];
    final set = <String>[];
    final s1 = hub.observe(key: 'a').listen(one.add);
    final s2 = hub.observeSet(keys: {'a', 'b'}).listen(set.add);
    for (final k in ['a', 'b', 'c']) {
      hub.record(k, StorageEventType.updated, true);
    }
    await Future<void>.delayed(Duration.zero);
    await s1.cancel();
    await s2.cancel();
    expect(one, ['a']);
    expect(set, ['a', 'b']);
  });
}
