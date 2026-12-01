import 'dart:async';

import 'package:encrypt_shared_preferences/provider.dart';
import 'package:encrypt_shared_preferences/src/backends/dart_backend.dart';
import 'package:encrypt_shared_preferences/src/native/generated/esp_api.g.dart';
import 'package:encrypt_shared_preferences/src/native/native_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'fake_esp_host_api.dart';

Future<void> _flush() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

String _describe(StorageEvent e) => '${e.key ?? '*'} ${e.type.name} ${e.revision}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeEspHostApi native;

  setUp(() {
    native = FakeEspHostApi();
    NativeStoreClient.debugApiOverride = native;
    NativeStoreClient.debugEventsOverride = native.events.stream;
  });

  tearDown(() {
    NativeStoreClient.debugApiOverride = null;
    NativeStoreClient.debugEventsOverride = null;
  });

  Future<EncryptedSharedPreferences> openSync() async {
    await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
    return EncryptedSharedPreferences.getInstance();
  }

  Future<EncryptedSharedPreferencesAsync> openAsync() async {
    await EncryptedSharedPreferencesAsync.initializeWith(backend: StorageBackend.native);
    return EncryptedSharedPreferencesAsync.getInstance();
  }

  Future<List<StorageEvent>> collect(Stream<StorageEvent> stream, Future<void> Function() action) async {
    final events = <StorageEvent>[];
    final sub = stream.listen(events.add);
    await _flush();
    await action();
    await _flush();
    await sub.cancel();
    return events;
  }

  group('native backend', () {
    test('typed events carry native revisions and origins, never values', () async {
      final prefs = await openSync();
      final events = await collect(prefs.observeEvents(), () async {
        await prefs.setString('a', '1');
        await prefs.setString('a', '2');
        await native.foreignPut('b', 'x');
        await prefs.remove('a');
      });
      expect(events.map(_describe), ['a created 1', 'a updated 2', 'b created 3', 'a removed 4']);
      expect(events[0].origin, startsWith('engine:'));
      expect(events[2].origin, 'native');
      expect(await prefs.revision(), 4);
    });

    test('key filters keep store-wide events', () async {
      final prefs = await openSync();
      final events = await collect(prefs.observeEvents(key: 'a'), () async {
        await prefs.setString('a', '1');
        await prefs.setString('b', '1');
        await prefs.clear();
      });
      expect(events.map(_describe), ['a created 1', 'a removed 3', '* cleared 3']);
    });

    test('notify: false advances the revision without an event', () async {
      final prefs = await openSync();
      final events = await collect(prefs.observeEvents(), () async {
        await prefs.setString('a', '1', notify: false);
        await prefs.setString('b', '1');
      });
      expect(events.map(_describe), ['b created 2']);
    });

    test('duplicate deliveries are dropped', () async {
      final prefs = await openSync();
      final events = await collect(prefs.observeEvents(), () async {
        await native.foreignPut('a', '1');
        native.replay(NativeEvent(
            storeName: 'default', key: 'a', type: NativeEventType.created, revision: 1, origin: 'native'));
      });
      expect(events.map(_describe), ['a created 1']);
    });

    test('a gap is repaired from native history before the next event', () async {
      final prefs = await openSync();
      final events = await collect(prefs.observeEvents(), () async {
        native.sendEvents = false;
        await native.foreignPut('missed1', 'x');
        await native.foreignPut('missed2', 'y');
        await native.removeAll('default', ['missed1'], false, 'native');
        native.sendEvents = true;
        await native.foreignPut('next', 'z');
      });
      expect(events.map(_describe),
          ['missed2 updated 2', 'missed1 removed 3', 'next updated 4']);
      expect(prefs.getString('missed2'), 'y');
      expect(prefs.getString('next'), 'z');
      expect(prefs.getKeys(), {'missed2', 'next'});
    });

    test('subscribing reports changes made while nobody listened', () async {
      final prefs = await openSync();
      native.sendEvents = false;
      await native.foreignPut('k', 'while away');
      native.sendEvents = true;
      final events = await collect(prefs.observeEvents(), () async {});
      expect(events.map(_describe), ['k updated 1']);
      expect(prefs.getString('k'), 'while away');
    });

    test('returning to the foreground reconciles', () async {
      final prefs = await openAsync();
      final events = <StorageEvent>[];
      final sub = prefs.observeEvents().listen(events.add);
      await _flush();
      native.sendEvents = false;
      await native.foreignPut('k', 'v');
      native.sendEvents = true;
      WidgetsBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      WidgetsBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _flush();
      await sub.cancel();
      expect(events.map(_describe), ['k updated 1']);
    });

    test('trimmed history falls back to a full reload with a diff', () async {
      await native.foreignPut('stays', '1');
      await native.foreignPut('changes', '1');
      await native.foreignPut('goes', '1');
      final prefs = await openSync();
      final events = await collect(prefs.observeEvents(), () async {
        native.sendEvents = false;
        await native.foreignPut('changes', '2');
        await native.removeAll('default', ['goes'], false, 'native');
        await native.foreignPut('new', '1');
        native.horizon = native.revision;
        native.sendEvents = true;
        await prefs.synchronize();
      });
      expect(events.map((e) => '${e.key ?? '*'} ${e.type.name}').toSet(),
          {'changes updated', 'goes removed', 'new created', '* resynced'});
      expect(events.last.type, StorageEventType.resynced);
      expect(prefs.getKeys(), {'stays', 'changes', 'new'});
    });

    test('the async facade reports resynced when history is gone', () async {
      final prefs = await openAsync();
      final events = await collect(prefs.observeEvents(), () async {
        native.sendEvents = false;
        await native.foreignPut('k', 'v');
        native.horizon = native.revision;
        native.sendEvents = true;
        await prefs.synchronize();
      });
      expect(events.map(_describe), ['* resynced 1']);
    });

    test('a write in flight is not overwritten by a refresh', () async {
      await native.foreignPut('k', 'old');
      final prefs = await openSync();
      native.gate = Completer<void>();
      final write = prefs.setString('k', 'local');
      native.horizon = 1000; // force the full-reload path
      await prefs.synchronize();
      expect(prefs.getString('k'), 'local');
      native.gate!.complete();
      native.gate = null;
      await write;
      await _flush();
      expect(prefs.getString('k'), 'local');
      expect(native.entries['k']!.value, 'local');
    });

    test('reset is reported to every facade', () async {
      final sync = await openSync();
      final async = await openAsync();
      await sync.setString('a', '1');
      final syncEvents = <StorageEvent>[];
      final asyncEvents = <StorageEvent>[];
      final s1 = sync.observeEvents().listen(syncEvents.add);
      final s2 = async.observeEvents().listen(asyncEvents.add);
      await _flush();
      await EncryptedSharedPreferences.resetNativeStorage();
      await _flush();
      await s1.cancel();
      await s2.cancel();
      expect(syncEvents.last.type, StorageEventType.reset);
      expect(asyncEvents.last.type, StorageEventType.reset);
      expect(sync.getKeys(), isEmpty);
      expect(await async.revision(), native.revision);
    });
  });

  group('dart backend', () {
    const secret = 'a-long-random-secret-for-tests-0123456789';

    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('events carry the persisted revision', () async {
      await EncryptedSharedPreferences.initializeWith(key: secret, backend: StorageBackend.dart);
      final prefs = EncryptedSharedPreferences.getInstance();
      final events = await collect(prefs.observeEvents(), () async {
        await prefs.setString('a', '1');
        await prefs.setString('a', '2');
      });
      expect(events.map(_describe), ['a created 1', 'a updated 2']);
      await EncryptedSharedPreferences.initializeWith(key: secret, backend: StorageBackend.dart);
      expect(await EncryptedSharedPreferences.getInstance().revision(), 2);
    });

    test('synchronize reports what another instance wrote', () async {
      await EncryptedSharedPreferences.initializeWith(key: secret, backend: StorageBackend.dart);
      final prefs = EncryptedSharedPreferences.getInstance();
      await prefs.setString('a', '1');
      await prefs.setString('gone', '1');
      final other = await DartSyncBackend.open(secret: secret);
      await other.setString('a', '2', notify: false);
      await other.remove('gone', notify: false);
      await other.setString('new', '1', notify: false);
      final events = await collect(prefs.observeEvents(), () => prefs.synchronize());
      expect(events.map((e) => '${e.key} ${e.type.name}').toSet(),
          {'a updated', 'gone removed', 'new created'});
      expect(prefs.getString('a'), '2');
    });
  });

  group('legacy backend', () {
    test('typed events for local writes; synchronize is a no-op', () async {
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      await EncryptedSharedPreferences.initialize('1111111111111111');
      final prefs = EncryptedSharedPreferences.getInstance();
      final start = await prefs.revision();
      final events = await collect(prefs.observeEvents(), () async {
        await prefs.setString('a', '1');
        await prefs.setString('a', '1');
        await prefs.synchronize();
      });
      // Legacy notifies on every write, as in 1.x.
      expect(events.map((e) => '${e.key} ${e.type.name} ${e.revision - start}'),
          ['a created 1', 'a updated 2']);
    });
  });
}
