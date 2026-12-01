import 'dart:convert';
import 'dart:io';

import 'package:encrypt_shared_preferences/provider.dart';
import 'package:encrypt_shared_preferences/src/backends/dart_backend.dart';
import 'package:encrypt_shared_preferences/src/format/payload.dart';
import 'package:encrypt_shared_preferences/src/native/generated/esp_api.g.dart';
import 'package:encrypt_shared_preferences/src/native/native_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../backends/fake_esp_host_api.dart';

Map<String, dynamic> _fixture(String name) =>
    jsonDecode(File('test/fixtures/$name').readAsStringSync()) as Map<String, dynamic>;

/// The fixture's raw `shared_preferences` map, typed as the plugin expects.
Map<String, Object> _rawMap(Map<String, dynamic> raw) => {
      for (final MapEntry(:key, :value) in raw.entries)
        key: value is List ? List<String>.from(value) : value as Object,
    };

class _Reversing extends IEncryptor {
  @override
  String encrypt(String key, String plainText) => plainText.split('').reversed.join();

  @override
  String decrypt(String key, String encryptedData) => encryptedData.split('').reversed.join();
}

Future<void> _flush() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeEspHostApi native;
  final v101 = _fixture('legacy_1_0_1.json');
  final pre10 = _fixture('legacy_pre_1_0.json');
  const key = '1111111111111111';

  setUp(() {
    native = FakeEspHostApi();
    NativeStoreClient.debugApiOverride = native;
    NativeStoreClient.debugEventsOverride = native.events.stream;
    SharedPreferences.setMockInitialValues(_rawMap(v101['sharedPreferences']));
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.withData(
        _rawMap(v101['sharedPreferencesAsync']));
  });

  tearDown(() {
    NativeStoreClient.debugApiOverride = null;
    NativeStoreClient.debugEventsOverride = null;
  });

  test('value digests match the reference vectors shared with Kotlin and Swift', () {
    expect(valueDigest(const StoredEntry(ValueType.string, 'a/b ü', 0)),
        '5e37abeb03ab8d9f92d873856a2d6dcfb0f95b56b4ef089990d7cfc2431cf8ec');
    expect(valueDigest(const StoredEntry(ValueType.stringList, ['x', ''], 0)),
        '01f3e7a7df1ba05a6bde2a169a89819a19df7581176f62b1e87fc87b219f0c15');
    expect(valueDigest(const StoredEntry(ValueType.legacyString, '42', 0)),
        'd9b285bf92fa8e937726892076767d3f25903eb23f973c8c98d457d2e2fa3f89');
    expect(valueDigest(const StoredEntry(ValueType.string, '', 0)),
        '28a3d6d537e5d5090d33c042ad97db2081e47f9cc713e983ebb94121172153c8');
  });

  group('from 1.0.1 data', () {
    test('migrates everything and keeps 1.x reads working', () async {
      final report = await EncryptedSharedPreferences.migrate(
          from: const MigrationSource.legacy(key: key));
      expect(report.migratedKeys, {'token', 'blank', 'count', 'ratio', 'flag', 'tags'});
      expect(report.failedKeys, isEmpty);
      expect(report.unreadableEntries, 0);
      expect(report.alreadyMigrated, isFalse);

      await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
      final prefs = EncryptedSharedPreferences.getInstance();
      expect(prefs.getString('token'), 'abc/def');
      expect(prefs.getString('blank'), '');
      expect(prefs.getInt('count'), 42, reason: 'untyped 1.x values coerce like 1.x');
      expect(prefs.getDouble('ratio'), 1.5);
      expect(prefs.getBool('flag'), isTrue);
      expect(prefs.getStringList('tags'), ['x', 'y']);
      expect(native.entries['count']!.type, NativeValueType.legacyString);
    });

    test('type hints store real types', () async {
      await EncryptedSharedPreferences.migrate(
          from: const MigrationSource.legacy(key: key),
          typeHints: {'count': int, 'ratio': double, 'flag': bool, 'token': String});
      expect(native.entries['count']!.type, NativeValueType.integer);
      expect(native.entries['ratio']!.type, NativeValueType.decimal);
      expect(native.entries['flag']!.type, NativeValueType.boolean);
      expect(native.entries['token']!.type, NativeValueType.string);
    });

    test('a wrong type hint is a per-key failure', () async {
      final report = await EncryptedSharedPreferences.migrate(
          from: const MigrationSource.legacy(key: key), typeHints: {'token': int});
      expect(report.failedKeys.keys, ['token']);
      expect(report.migratedKeys, isNot(contains('token')));
    });

    test('the async store migrates on its own', () async {
      final report = await EncryptedSharedPreferencesAsync.migrate(
          from: const MigrationSource.legacy(key: key, store: LegacyStore.sharedPreferencesAsync));
      expect(report.migratedKeys, {'token', 'count', 'tags'});
      expect(native.entries['token']!.value, 'async-value');
    });

    test('keys limits what migrates', () async {
      final report = await EncryptedSharedPreferences.migrate(
          from: const MigrationSource.legacy(key: key), keys: {'token'});
      expect(report.migratedKeys, {'token'});
    });

    test('a wrong key migrates nothing and counts every entry as unreadable', () async {
      final report = await EncryptedSharedPreferences.migrate(
          from: const MigrationSource.legacy(key: '2222222222222222'));
      expect(report.migratedKeys, isEmpty);
      expect(report.unreadableEntries, 6);
    });

    test('the source is untouched until deleteMigratedSource', () async {
      final report = await EncryptedSharedPreferences.migrate(
          from: const MigrationSource.legacy(key: key), keys: {'token', 'count'});
      final raw = await SharedPreferences.getInstance();
      expect(raw.getKeys(), hasLength(6));
      await EncryptedSharedPreferences.deleteMigratedSource(report);
      expect(raw.getKeys(), hasLength(4));
      await EncryptedSharedPreferences.initialize(key);
      final legacy = EncryptedSharedPreferences.getInstance();
      expect(legacy.getString('token'), isNull);
      expect(legacy.getString('ratio'), '1.5');
    });

    test('deleteMigratedSource for the async store', () async {
      final report = await EncryptedSharedPreferencesAsync.migrate(
          from: const MigrationSource.legacy(key: key, store: LegacyStore.sharedPreferencesAsync));
      await EncryptedSharedPreferencesAsync.deleteMigratedSource(report);
      expect(await SharedPreferencesAsync().getAll(), isEmpty);
    });

    test('a second run is recorded as already migrated; force repeats it', () async {
      await EncryptedSharedPreferences.migrate(from: const MigrationSource.legacy(key: key));
      final again = await EncryptedSharedPreferences.migrate(
          from: const MigrationSource.legacy(key: key), conflictPolicy: ConflictPolicy.overwrite);
      expect(again.alreadyMigrated, isTrue);
      expect(again.migratedKeys, isEmpty);
      await EncryptedSharedPreferences.deleteMigratedSource(again);
      expect((await SharedPreferences.getInstance()).getKeys(), hasLength(6));
      final forced = await EncryptedSharedPreferences.migrate(
          from: const MigrationSource.legacy(key: key),
          conflictPolicy: ConflictPolicy.overwrite,
          force: true);
      expect(forced.migratedKeys, hasLength(6));
    });

    test('an occupied target needs an explicit conflict policy', () async {
      await native.foreignPut('token', 'already native');
      await expectLater(
          EncryptedSharedPreferences.migrate(from: const MigrationSource.legacy(key: key)),
          throwsA(isA<MigrationConflictException>()));
      final kept = await EncryptedSharedPreferences.migrate(
          from: const MigrationSource.legacy(key: key), conflictPolicy: ConflictPolicy.keepTarget);
      expect(kept.skippedKeys, {'token'});
      expect(native.entries['token']!.value, 'already native');
    });

    test('a value that fails verification aborts the migration', () async {
      native.corruptOnMigrate = 'count';
      await expectLater(
          EncryptedSharedPreferences.migrate(from: const MigrationSource.legacy(key: key)),
          throwsA(isA<MigrationException>()));
      expect(native.entries, isEmpty);
    });

    test('observers of the native store hear the migration', () async {
      await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
      final prefs = EncryptedSharedPreferences.getInstance();
      final events = <StorageEvent>[];
      final sub = prefs.observeEvents().listen(events.add);
      await _flush();
      await EncryptedSharedPreferences.migrate(from: const MigrationSource.legacy(key: key));
      await _flush();
      await sub.cancel();
      expect(events.last.type, StorageEventType.migrationCompleted);
      expect(events.where((e) => e.type == StorageEventType.created), hasLength(6));
      expect(prefs.getInt('count'), 42, reason: 'the cache was refreshed');
    });
  });

  group('other sources', () {
    test('pre-1.0 formats are reported as unreadable, never guessed', () async {
      SharedPreferences.setMockInitialValues(_rawMap(pre10['sharedPreferences']));
      final report = await EncryptedSharedPreferences.migrate(
          from: const MigrationSource.legacy(key: key));
      expect(report.migratedKeys, isEmpty);
      expect(report.unreadableEntries, 3);
    });

    test('failOnUnreadable stops before anything is written', () async {
      final raw = _rawMap(v101['sharedPreferences']);
      final tokenKey = raw.keys.firstWhere((k) => raw[k] == 'zGNzZ1lgP9gnhbB7Cu/AAQ==');
      raw[tokenKey] = 'AAAAAAAAAAAAAAAAAAAAAA=='; // name decrypts, value does not
      SharedPreferences.setMockInitialValues(raw);
      final lenient = await EncryptedSharedPreferences.migrate(
          from: const MigrationSource.legacy(key: key), force: true);
      expect(lenient.failedKeys.keys, ['token']);
      native = FakeEspHostApi();
      NativeStoreClient.debugApiOverride = native;
      NativeStoreClient.debugEventsOverride = native.events.stream;
      await expectLater(
          EncryptedSharedPreferences.migrate(
              from: const MigrationSource.legacy(key: key), failOnUnreadable: true),
          throwsA(isA<MigrationException>()));
      expect(native.entries, isEmpty);
    });

    test('a custom IEncryptor is used to read the source', () async {
      SharedPreferences.setMockInitialValues({});
      await EncryptedSharedPreferences.initialize(key, encryptor: _Reversing());
      await EncryptedSharedPreferences.getInstance().setString('custom', 'value');
      final report = await EncryptedSharedPreferences.migrate(
          from: MigrationSource.legacy(key: key, encryptor: _Reversing()));
      expect(report.migratedKeys, {'custom'});
      expect(native.entries['custom']!.value, 'value');
    });

    test('dart backend data migrates with its types', () async {
      SharedPreferences.setMockInitialValues({});
      const secret = 'a-long-random-secret-for-tests-0123456789';
      final dart = await DartSyncBackend.open(secret: secret);
      await dart.setInt('n', 5, notify: false);
      await dart.setStringList('l', ['a'], notify: false);
      final report = await EncryptedSharedPreferences.migrate(
          from: const MigrationSource.dart(key: secret));
      expect(report.migratedKeys, {'n', 'l'});
      expect(native.entries['n']!.type, NativeValueType.integer);
      await EncryptedSharedPreferences.deleteMigratedSource(report);
      final reopened = await DartSyncBackend.open(secret: secret);
      expect(reopened.getKeys(), isEmpty);
    });

    test('only the native backend is a migration target', () async {
      await expectLater(
          EncryptedSharedPreferences.migrate(
              from: const MigrationSource.legacy(key: key), to: StorageBackend.dart),
          throwsArgumentError);
    });
  });

  group('key rotation', () {
    test('rotates the native key and notifies', () async {
      await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
      final prefs = EncryptedSharedPreferences.getInstance();
      await prefs.setString('k', 'v');
      await _flush(); // let the write's own event pass before subscribing
      final events = <StorageEvent>[];
      final sub = prefs.observeEvents().listen(events.add);
      await _flush();
      final result = await prefs.rotateEncryptionKey();
      await _flush();
      await sub.cancel();
      expect(result.keyVersion, 2);
      expect(result.revision, 2);
      expect(events.single.type, StorageEventType.keyRotated);
      expect(prefs.getString('k'), 'v');
    });

    test('is native only', () async {
      await EncryptedSharedPreferences.initialize(key);
      expect(() => EncryptedSharedPreferences.getInstance().rotateEncryptionKey(),
          throwsUnsupportedError);
    });
  });
}
