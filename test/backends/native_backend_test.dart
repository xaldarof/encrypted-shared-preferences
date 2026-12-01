import 'package:encrypt_shared_preferences/provider.dart';
import 'package:encrypt_shared_preferences/src/native/generated/esp_api.g.dart';
import 'package:encrypt_shared_preferences/src/native/native_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_esp_host_api.dart';

Future<void> _flush() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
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

  group('sync facade', () {
    test('typed values go to native and are readable synchronously', () async {
      final prefs = await openSync();
      prefs.setInt('count', 3); // not awaited: the cache answers at once
      expect(prefs.getInt('count'), 3);
      await prefs.setStringList('tags', ['a']);
      await prefs.setString('blank', ' ');
      await _flush();
      expect(native.entries['count']!.value, '3');
      expect(native.entries['tags']!.listValue, ['a']);
      expect(native.entries['blank']!.value, ' ');
      expect(() => prefs.getString('count'), throwsStateError);
    });

    test('opens with what native already holds', () async {
      await native.foreignPut('token', 'abc');
      final prefs = await openSync();
      expect(prefs.getString('token'), 'abc');
      expect(prefs.getKeys(), {'token'});
    });

    test('own writes notify once; unchanged writes do not notify', () async {
      final prefs = await openSync();
      final events = <String>[];
      final sub = prefs.observe().listen(events.add);
      await prefs.setString('a', '1');
      await prefs.setString('a', '1');
      await prefs.setString('a', '2', notify: false);
      await prefs.remove('a');
      await _flush();
      await sub.cancel();
      expect(events, ['a', 'a']);
    });

    test('a foreign change refreshes the value before observers hear', () async {
      final prefs = await openSync();
      String? seen;
      final sub = prefs.observe(key: 'k').listen((_) => seen = prefs.getString('k'));
      await native.foreignPut('k', 'from native');
      await _flush();
      await sub.cancel();
      expect(seen, 'from native');
    });

    test('foreign removal and clear update the cache', () async {
      await native.foreignPut('a', '1');
      await native.foreignPut('b', '2');
      final prefs = await openSync();
      await native.removeAll('default', ['a'], false, 'engine:other');
      await _flush();
      expect(prefs.getKeys(), {'b'});
      await native.removeAll('default', [], true, 'engine:other');
      await _flush();
      expect(prefs.getKeys(), isEmpty);
    });

    test('clear and removeWhere commit once', () async {
      final prefs = await openSync();
      await prefs.setMap({'a': 'x', 'b': 'y', 'c': 1});
      final before = native.revision;
      await prefs.removeWhere(condition: (key, value) => value == 'x' || value == '1');
      expect(native.revision, before + 1);
      expect(prefs.getKeys(), {'b'});
      await prefs.clear();
      expect(native.entries, isEmpty);
    });

    test('re-initialising does not duplicate events', () async {
      final prefs = await openSync();
      await openSync();
      final events = <String>[];
      final sub = prefs.observe().listen(events.add);
      await native.foreignPut('k', 'v');
      await _flush();
      await sub.cancel();
      expect(events, ['k']);
    });
  });

  group('async facade', () {
    test('reads go to native every time', () async {
      final prefs = await openAsync();
      await prefs.setDouble('d', 0.5);
      await native.foreignPut('s', 'native');
      expect(await prefs.getDouble('d'), 0.5);
      expect(await prefs.getString('s'), 'native');
      expect(await prefs.getKeys(allowList: {'s'}), {'s'});
      expect(await prefs.getAsMap(allowList: {'d'}), {'d': 0.5});
    });

    test('foreign events reach observers', () async {
      final prefs = await openAsync();
      final events = <String>[];
      final sub = prefs.observe().listen(events.add);
      await native.foreignPut('x', '1', origin: 'engine:other');
      await _flush();
      await sub.cancel();
      expect(events, ['x']);
    });
  });

  group('errors and recovery', () {
    test('key loss is a typed error and keeps the previous instance', () async {
      SharedPreferences.setMockInitialValues({});
      await EncryptedSharedPreferences.initialize('1111111111111111');
      final legacy = EncryptedSharedPreferences.getInstance();
      await legacy.setString('kept', 'yes');
      native.openError = 'key-unavailable';
      await expectLater(openSync(), throwsA(isA<StorageKeyUnavailableException>()));
      expect(legacy.getString('kept'), 'yes');
    });

    test('corrupted and format errors are typed', () async {
      native.openError = 'corrupted';
      await expectLater(openAsync(), throwsA(isA<StorageCorruptedException>()));
      native.openError = 'format';
      await expectLater(openAsync(), throwsA(isA<StorageFormatException>()));
      native.openError = 'unavailable';
      await expectLater(openAsync(), throwsA(isA<StorageBackendUnavailableException>()));
    });

    test('resetNativeStorage is the way out of key loss', () async {
      native.openError = 'key-unavailable';
      await expectLater(openSync(), throwsA(isA<StorageKeyUnavailableException>()));
      await EncryptedSharedPreferences.resetNativeStorage();
      final prefs = await openSync();
      expect(prefs.getKeys(), isEmpty);
    });

    test('reset through an open instance clears its cache and native data',
        () async {
      final prefs = await openSync();
      await prefs.setString('a', '1');
      await EncryptedSharedPreferences.resetNativeStorage();
      expect(prefs.getKeys(), isEmpty);
      expect(native.entries, isEmpty);
    });

    test('a locked device is a retryable typed error', () async {
      native.openError = 'locked';
      await expectLater(openSync(), throwsA(isA<StorageLockedException>()));
    });

    test('iOS accessibility is sent on open and kept for reloads', () async {
      await EncryptedSharedPreferences.initializeWith(
          backend: StorageBackend.native,
          nativeOptions: const NativeStorageOptions(
              iosAccessibility: IosKeychainAccessibility.afterFirstUnlock));
      // A full reload (history unavailable) opens again with the same options.
      native.horizon = 1000;
      await EncryptedSharedPreferences.getInstance().reload();
      expect(native.openOptions.map((o) => o.accessibility),
          everyElement(NativeAccessibility.afterFirstUnlock));
      expect(native.openOptions, hasLength(2));
    });

    test('the default accessibility never leaves the device', () async {
      await openAsync();
      expect(native.openOptions.single.accessibility,
          NativeAccessibility.afterFirstUnlockThisDeviceOnly);
    });

    test('nativeOptions are rejected for other backends', () async {
      await expectLater(
          EncryptedSharedPreferences.initializeWith(
              key: '1111111111111111', nativeOptions: const NativeStorageOptions()),
          throwsArgumentError);
    });

    test('directInterop needs the interop package', () async {
      await expectLater(
          EncryptedSharedPreferences.initializeWith(
              backend: StorageBackend.native, transport: NativeTransport.directInterop),
          throwsA(isA<StorageBackendUnavailableException>()));
    });

    test('capabilities come from native', () async {
      final caps = await EncryptedSharedPreferences.capabilities();
      expect(caps.isAvailable(StorageBackend.native), isTrue);
      expect(caps.transports, {NativeTransport.methodChannel});
      expect(caps.hardwareBackedKey, isTrue);
      expect(caps.platformVersion, '34');
    });
  });
}
