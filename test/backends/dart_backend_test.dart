import 'dart:convert';

import 'package:encrypt_shared_preferences/provider.dart';
import 'package:encrypt_shared_preferences/src/backends/dart_backend.dart';
import 'package:encrypt_shared_preferences/src/format/envelope_v2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _secret = 'a-long-random-secret-for-tests-0123456789';
final _storageKey = dartBackendStorageKey('default');

Future<void> _flush() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<EncryptedSharedPreferences> _openSync(
    {String secret = _secret}) async {
  await EncryptedSharedPreferences.initializeWith(
      key: secret, backend: StorageBackend.dart);
  return EncryptedSharedPreferences.getInstance();
}

Future<EncryptedSharedPreferencesAsync> _openAsync(
    {String secret = _secret}) async {
  await EncryptedSharedPreferencesAsync.initializeWith(
      key: secret, backend: StorageBackend.dart);
  return EncryptedSharedPreferencesAsync.getInstance();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  group('sync facade', () {
    test('values keep their types, including blank strings', () async {
      final prefs = await _openSync();
      await prefs.setString('s', 'value');
      await prefs.setString('blank', '   ');
      await prefs.setString('empty', '');
      await prefs.setInt('i', 42);
      await prefs.setDouble('d', 1.5);
      await prefs.setBool('b', false);
      await prefs.setStringList('l', ['x', '']);

      expect(prefs.getString('s'), 'value');
      expect(prefs.getString('blank'), '   ');
      expect(prefs.getString('empty'), '');
      expect(prefs.getInt('i'), 42);
      expect(prefs.getDouble('d'), 1.5);
      expect(prefs.getBool('b'), isFalse);
      expect(prefs.getBoolean('b'), isFalse);
      expect(prefs.getStringList('l'), ['x', '']);
      expect(prefs.get('i'), '42');
      expect(prefs.getKeys(), {'s', 'blank', 'empty', 'i', 'd', 'b', 'l'});
    });

    test('defaults and type mismatches', () async {
      final prefs = await _openSync();
      expect(prefs.getString('missing', defaultValue: 'x'), 'x');
      expect(prefs.getInt('missing', defaultValue: 3), 3);
      await prefs.setInt('i', 1);
      expect(() => prefs.getString('i'), throwsStateError);
      await prefs.setStringList('l', ['a']);
      expect(() => prefs.get('l'), throwsStateError);
    });

    test('data persists and is read back by a new instance', () async {
      final prefs = await _openSync();
      await prefs.setString('token', 'abc');
      await prefs.setStringList('tags', ['a', 'b']);
      final reopened = await _openSync();
      expect(reopened.getString('token'), 'abc');
      expect(reopened.getStringList('tags'), ['a', 'b']);
    });

    test('storage holds one opaque envelope and no plaintext', () async {
      final prefs = await _openSync();
      await prefs.setString('secret-name', 'secret-value');
      final raw = await SharedPreferences.getInstance();
      expect(raw.getKeys(), {_storageKey});
      final stored = raw.getString(_storageKey)!;
      expect(stored, isNot(contains('secret')));
      final bytes = base64Decode(stored);
      expect(utf8.decode(bytes, allowMalformed: true),
          isNot(contains('secret')));
      expect(EnvelopeV2.readHeader(bytes).revision, greaterThan(0));
    });

    test('a wrong key throws and leaves the stored data untouched', () async {
      final prefs = await _openSync();
      await prefs.setString('k', 'v');
      final raw = await SharedPreferences.getInstance();
      final before = raw.getString(_storageKey);

      await expectLater(
          _openSync(secret: 'a-different-secret-of-enough-length'),
          throwsA(isA<StorageCorruptedException>()));
      expect(raw.getString(_storageKey), before);
      // The previously initialised instance keeps working.
      expect(prefs.getString('k'), 'v');
    });

    test('a read right after an un-awaited write sees the new value',
        () async {
      final prefs = await _openSync();
      prefs.setString('fast', 'yes');
      expect(prefs.getString('fast'), 'yes');
    });

    test('many un-awaited writes are all persisted', () async {
      final prefs = await _openSync();
      final writes = [for (var i = 0; i < 50; i++) prefs.setInt('n$i', i)];
      await Future.wait(writes);
      final reopened = await _openSync();
      for (var i = 0; i < 50; i++) {
        expect(reopened.getInt('n$i'), i);
      }
    });

    test('setting null removes; remove and clear notify', () async {
      final prefs = await _openSync();
      await prefs.setString('a', '1');
      await prefs.setString('b', '2');
      final events = <String>[];
      final sub = prefs.observe().listen(events.add);
      await prefs.setString('a', null);
      await prefs.clear();
      await _flush();
      await sub.cancel();
      expect(events, ['a', 'b']);
      expect(prefs.getKeys(), isEmpty);
    });

    test('clear does not touch other keys in shared_preferences', () async {
      SharedPreferences.setMockInitialValues({'other': 'kept'});
      final prefs = await _openSync();
      await prefs.setString('a', '1');
      await prefs.clear();
      final raw = await SharedPreferences.getInstance();
      expect(raw.getString('other'), 'kept');
    });

    test('removeWhere passes string forms and skips lists', () async {
      final prefs = await _openSync();
      await prefs.setString('a', 'drop');
      await prefs.setInt('b', 5);
      await prefs.setStringList('c', ['drop']);
      final seen = <String, String>{};
      await prefs.removeWhere(condition: (key, value) {
        seen[key] = value;
        return value == 'drop' || value == '5';
      });
      expect(seen, {'a': 'drop', 'b': '5'});
      expect(prefs.getKeys(), {'c'});
    });

    test('setMap writes typed values atomically and validates first',
        () async {
      final prefs = await _openSync();
      await prefs.setMap({'s': 'x', 'i': 1, 'l': <String>['y']});
      expect(prefs.getInt('i'), 1);
      expect(prefs.getStringList('l'), ['y']);
      expect(() => prefs.setMap({'ok': 'x', 'bad': DateTime(2026)}),
          throwsArgumentError);
      expect(prefs.getKeys().contains('ok'), isFalse);
    });

    test('reload picks up data persisted by another instance', () async {
      final prefs = await _openSync();
      await prefs.setString('k', 'old');
      // Simulate another isolate writing the same store.
      final other = await DartSyncBackend.open(secret: _secret);
      await other.setString('k', 'new', notify: false);
      expect(prefs.getString('k'), 'old'); // own decrypted copy until reload
      await prefs.reload();
      expect(prefs.getString('k'), 'new');
    });
  });

  group('async facade', () {
    test('values keep their types and persist', () async {
      final prefs = await _openAsync();
      await prefs.setString('s', ' ');
      await prefs.setInt('i', -3);
      await prefs.setDouble('d', 0.25);
      await prefs.setBool('b', true);
      await prefs.setStringList('l', ['z']);
      final reopened = await _openAsync();
      expect(await reopened.getString('s'), ' ');
      expect(await reopened.getInt('i'), -3);
      expect(await reopened.getDouble('d'), 0.25);
      expect(await reopened.getBool('b'), isTrue);
      expect(await reopened.getStringList('l'), ['z']);
    });

    test('allowList filters getKeys, clear and getAsMap', () async {
      final prefs = await _openAsync();
      await prefs.setString('a', '1');
      await prefs.setInt('b', 2);
      await prefs.setStringList('c', ['3']);
      expect(await prefs.getKeys(allowList: {'a', 'b'}), {'a', 'b'});
      expect(await prefs.getAsMap(allowList: {'b', 'c'}), {
        'b': 2,
        'c': ['3'],
      });
      await prefs.clear(allowList: {'a'});
      expect(await prefs.getKeys(), {'b', 'c'});
    });

    test('remove notifies only the removed key', () async {
      final prefs = await _openAsync();
      await prefs.setString('a', '1');
      await prefs.setString('b', '2');
      final events = <String>[];
      final sub = prefs.observe().listen(events.add);
      await prefs.remove('a');
      await _flush();
      await sub.cancel();
      expect(events, ['a']);
    });

    test('a wrong key throws', () async {
      final prefs = await _openAsync();
      await prefs.setString('k', 'v');
      await expectLater(
          _openAsync(secret: 'a-different-secret-of-enough-length'),
          throwsA(isA<StorageCorruptedException>()));
    });
  });

  test('dart and legacy data stay separate', () async {
    await EncryptedSharedPreferencesAsync.initialize('1111111111111111');
    final legacy = EncryptedSharedPreferencesAsync.getInstance();
    await legacy.setString('shared-name', 'legacy');
    final dart = await _openAsync();
    expect(await dart.getKeys(), isEmpty);
    await dart.setString('shared-name', 'dart');
    await EncryptedSharedPreferencesAsync.initialize('1111111111111111');
    expect(await legacy.getString('shared-name'), 'legacy');
  });
}
