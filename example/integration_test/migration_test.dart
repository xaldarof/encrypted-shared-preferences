// Migration and key rotation against the real Android Keystore / iOS Keychain:
//   cd example && flutter test integration_test/migration_test.dart -d <device>
import 'package:encrypt_shared_preferences/provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = '1111111111111111';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await EncryptedSharedPreferences.resetNativeStorage();
    await (await SharedPreferences.getInstance()).clear();
    await SharedPreferencesAsync().clear();
  });

  testWidgets('1.x data migrates, verifies, and the source is removed on request', (_) async {
    // Written by the legacy backend, byte-identical to 1.0.1 (see
    // test/compat/legacy_format_test.dart).
    await EncryptedSharedPreferences.initialize(_key);
    final legacy = EncryptedSharedPreferences.getInstance();
    await legacy.setString('token', 'abc');
    await legacy.setInt('count', 42);
    await legacy.setBool('flag', true);
    await legacy.setStringList('tags', ['x', '']);
    // A pre-1.0 (AES-CBC) entry from test/fixtures/legacy_pre_1_0.json.
    final raw = await SharedPreferences.getInstance();
    await raw.setString('LrePu3Y+DbQF6UHkmDLilw==', 'dsVUurbYdnvO85tHSEdSOA==');

    final report = await EncryptedSharedPreferences.migrate(
        from: const MigrationSource.legacy(key: _key), typeHints: {'count': int});
    expect(report.migratedKeys, {'token', 'count', 'flag', 'tags'});
    expect(report.unreadableEntries, 1);
    expect(report.failedKeys, isEmpty);

    await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
    final prefs = EncryptedSharedPreferences.getInstance();
    expect(prefs.getString('token'), 'abc');
    expect(prefs.getInt('count'), 42);
    expect(prefs.getBool('flag'), isTrue, reason: 'untyped value read as 1.x did');
    expect(prefs.getStringList('tags'), ['x', '']);

    expect(raw.getKeys(), hasLength(5), reason: 'source untouched so far');
    await EncryptedSharedPreferences.deleteMigratedSource(report);
    await raw.reload();
    expect(raw.getKeys(), {'LrePu3Y+DbQF6UHkmDLilw=='}, reason: 'only migrated entries removed');

    final again = await EncryptedSharedPreferences.migrate(
        from: const MigrationSource.legacy(key: _key), conflictPolicy: ConflictPolicy.overwrite);
    expect(again.alreadyMigrated, isTrue);
  });

  testWidgets('the async store merges with keepTarget', (_) async {
    await EncryptedSharedPreferencesAsync.initialize(_key);
    final legacy = EncryptedSharedPreferencesAsync.getInstance();
    await legacy.setString('shared', 'from legacy');
    await legacy.setString('onlyLegacy', 'yes');
    await EncryptedSharedPreferencesAsync.initializeWith(backend: StorageBackend.native);
    final prefs = EncryptedSharedPreferencesAsync.getInstance();
    await prefs.setString('shared', 'already native');

    await expectLater(
        EncryptedSharedPreferencesAsync.migrate(
            from: const MigrationSource.legacy(key: _key, store: LegacyStore.sharedPreferencesAsync)),
        throwsA(isA<MigrationConflictException>()));
    final report = await EncryptedSharedPreferencesAsync.migrate(
        from: const MigrationSource.legacy(key: _key, store: LegacyStore.sharedPreferencesAsync),
        conflictPolicy: ConflictPolicy.keepTarget);
    expect(report.skippedKeys, {'shared'});
    expect(await prefs.getString('shared'), 'already native');
    expect(await prefs.getString('onlyLegacy'), 'yes');
  });

  testWidgets('key rotation keeps every value and notifies', (_) async {
    await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
    final prefs = EncryptedSharedPreferences.getInstance();
    await prefs.setMap({'a': '1', 'b': 2, 'c': <String>['x']});
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final events = <StorageEvent>[];
    final sub = prefs.observeEvents().listen(events.add);
    await prefs.synchronize();

    final first = await prefs.rotateEncryptionKey();
    final second = await prefs.rotateEncryptionKey();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await sub.cancel();
    expect(second.keyVersion, first.keyVersion + 1);
    expect(second.revision, first.revision + 1);
    expect(events.map((e) => e.type), [StorageEventType.keyRotated, StorageEventType.keyRotated]);

    await EncryptedSharedPreferencesAsync.initializeWith(backend: StorageBackend.native);
    final async = EncryptedSharedPreferencesAsync.getInstance();
    expect(await async.getString('a'), '1');
    expect(await async.getInt('b'), 2);
    expect(await async.getStringList('c'), ['x']);
  });
}
