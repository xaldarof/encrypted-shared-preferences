// Regression tests for the 1.x behaviour fixes made in 2.0 (B5-B10 in the
// design document) and for the event information the decorators report.
import 'package:encrypt_shared_preferences/provider.dart';
import 'package:encrypt_shared_preferences/src/core/storage_event.dart';
import 'package:encrypt_shared_preferences/src/crypto/aes.dart';
import 'package:encrypt_shared_preferences/src/decorators/shared_preferences_decorator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _key = '1111111111111111';

Future<void> _flush() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<List<String>> _collect(
    Stream<String> stream, Future<void> Function() action) async {
  final events = <String>[];
  final sub = stream.listen(events.add);
  await action();
  await _flush();
  await sub.cancel();
  return events;
}

void main() {
  late EncryptedSharedPreferences sync;
  late EncryptedSharedPreferencesAsync async;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    await EncryptedSharedPreferences.initialize(_key);
    await EncryptedSharedPreferencesAsync.initialize(_key);
    sync = EncryptedSharedPreferences.getInstance();
    async = EncryptedSharedPreferencesAsync.getInstance();
  });

  group('B5: async remove notifies only the removed key', () {
    test('async', () async {
      await async.setString('a', '1');
      await async.setString('b', '2');
      final events = await _collect(async.observe(), () => async.remove('a'));
      expect(events, ['a']);
      expect(await async.getString('b'), '2');
    });
  });

  group('setting null removes the key with exactly one event', () {
    test('sync', () async {
      await sync.setString('n', 'x');
      final events =
          await _collect(sync.observe(), () => sync.setString('n', null));
      expect(events, ['n']);
      expect(sync.getString('n'), isNull);
    });

    test('async', () async {
      await async.setString('n', 'x');
      final events =
          await _collect(async.observe(), () => async.setString('n', null));
      expect(events, ['n']);
      expect(await async.getString('n'), isNull);
    });

    test('notify: false is respected', () async {
      await sync.setString('n', 'x');
      await async.setString('n', 'x');
      expect(
          await _collect(
              sync.observe(), () => sync.setString('n', null, notify: false)),
          isEmpty);
      expect(
          await _collect(
              async.observe(), () => async.setString('n', null, notify: false)),
          isEmpty);
    });
  });

  test('B6: sync remove notifies after the value is gone', () async {
    await sync.setString('r', 'x');
    String? seen = 'not called';
    final sub = sync.observe(key: 'r').listen((_) => seen = sync.getString('r'));
    await sync.remove('r');
    await _flush();
    await sub.cancel();
    expect(seen, isNull);
  });

  group('B7: setMap passes notify through', () {
    test('sync', () async {
      expect(
          await _collect(
              sync.observe(), () => sync.setMap({'m': 'v'}, notify: false)),
          isEmpty);
      expect(sync.getString('m'), 'v');
    });

    test('async', () async {
      expect(
          await _collect(
              async.observe(), () => async.setMap({'m': 'v'}, notify: false)),
          isEmpty);
      expect(await async.getString('m'), 'v');
    });
  });

  group('B8: getAsMap returns decrypted values', () {
    test('sync decorator', () async {
      final decorator = SharedPreferencesDecorator(
          preferences: await SharedPreferences.getInstance(),
          encryptor: AESEncryptor(),
          key: _key);
      await decorator.setString('s', 'v');
      await decorator.setInt('i', 7);
      await decorator.setStringList('l', ['x', 'y']);
      expect(decorator.getAsMap(), {
        's': 'v',
        'i': '7',
        'l': ['x', 'y'],
      });
    });

    test('async facade honours allowList', () async {
      await async.setString('a', '1');
      await async.setStringList('l', ['x']);
      await async.setString('b', '2');
      expect(await async.getAsMap(allowList: {'a', 'l'}), {
        'a': '1',
        'l': ['x'],
      });
    });
  });

  group('B9: async allowList uses plain key names', () {
    test('getKeys', () async {
      await async.setString('a', '1');
      await async.setString('b', '2');
      expect(await async.getKeys(allowList: {'a'}), {'a'});
    });

    test('clear', () async {
      await async.setString('a', '1');
      await async.setString('b', '2');
      final events = await _collect(
          async.observe(), () => async.clear(allowList: {'a'}));
      expect(events, ['a']);
      expect(await async.getString('a'), isNull);
      expect(await async.getString('b'), '2');
    });
  });

  group('B10: observers survive re-initialisation', () {
    test('sync', () async {
      final events = <String>[];
      final sub = sync.observe(key: 'k').listen(events.add);
      await EncryptedSharedPreferences.initialize(_key);
      await EncryptedSharedPreferences.getInstance().setString('k', 'v');
      await _flush();
      await sub.cancel();
      expect(events, ['k']);
    });

    test('async', () async {
      final events = <String>[];
      final sub = async.observe(key: 'k').listen(events.add);
      await EncryptedSharedPreferencesAsync.initialize(_key);
      await EncryptedSharedPreferencesAsync.getInstance().setString('k', 'v');
      await _flush();
      await sub.cancel();
      expect(events, ['k']);
    });
  });

  test('clear still notifies every key', () async {
    await sync.setString('a', '1');
    await sync.setString('b', '2');
    final events = await _collect(sync.observe(), () => sync.clear());
    expect(events..sort(), ['a', 'b']);
  });

  test('sync decorator reports event types', () async {
    final changes = <(String?, StorageEventType, bool)>[];
    final decorator = SharedPreferencesDecorator(
      preferences: await SharedPreferences.getInstance(),
      encryptor: AESEncryptor(),
      key: _key,
      onChange: (key, type, notify) => changes.add((key, type, notify)),
    );
    await decorator.setString('t', '1');
    await decorator.setString('t', '2', notify: false);
    await decorator.remove('t');
    await decorator.setString('u', '1');
    await decorator.clear();
    expect(changes, [
      ('t', StorageEventType.created, true),
      ('t', StorageEventType.updated, false),
      ('t', StorageEventType.removed, true),
      ('u', StorageEventType.created, true),
      ('u', StorageEventType.removed, true),
      (null, StorageEventType.cleared, true),
    ]);
  });
}
