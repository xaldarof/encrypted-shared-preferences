// Runs on a real Android device or emulator against the Android Keystore:
//   cd example && flutter test integration_test/native_backend_test.dart -d <device>
import 'package:encrypt_shared_preferences/provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

Future<void> _flush() => Future<void>.delayed(const Duration(milliseconds: 300));

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await EncryptedSharedPreferences.resetNativeStorage();
  });

  testWidgets('native backend is available with a protected key', (_) async {
    await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
    final caps = await EncryptedSharedPreferences.capabilities();
    expect(caps.isAvailable(StorageBackend.native), isTrue);
    expect(caps.hardwareBackedKey, isNotNull);
    // ignore: avoid_print
    print('ESP capabilities: api=${caps.platformVersion} hardwareBacked=${caps.hardwareBackedKey}');
  });

  testWidgets('typed values survive re-initialisation', (_) async {
    await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
    final prefs = EncryptedSharedPreferences.getInstance();
    await prefs.setString('s', '  ');
    await prefs.setInt('i', 9007199254740993);
    await prefs.setDouble('d', 0.1);
    await prefs.setBool('b', true);
    await prefs.setStringList('l', ['x', '']);

    await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
    final reopened = EncryptedSharedPreferences.getInstance();
    expect(reopened.getString('s'), '  ');
    expect(reopened.getInt('i'), 9007199254740993);
    expect(reopened.getDouble('d'), 0.1);
    expect(reopened.getBool('b'), isTrue);
    expect(reopened.getStringList('l'), ['x', '']);
  });

  testWidgets('both facades share the native store and see each other',
      (_) async {
    await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
    await EncryptedSharedPreferencesAsync.initializeWith(backend: StorageBackend.native);
    final sync = EncryptedSharedPreferences.getInstance();
    final async = EncryptedSharedPreferencesAsync.getInstance();

    String? seen;
    final sub = sync.observe(key: 'shared').listen((_) => seen = sync.getString('shared'));
    await async.setString('shared', 'from async');
    await _flush();
    await sub.cancel();
    expect(seen, 'from async');
    expect(await async.getString('shared'), 'from async');
  });

  testWidgets('unchanged writes are not committed', (_) async {
    await EncryptedSharedPreferencesAsync.initializeWith(backend: StorageBackend.native);
    final prefs = EncryptedSharedPreferencesAsync.getInstance();
    final events = <String>[];
    final sub = prefs.observe().listen(events.add);
    await prefs.setString('k', 'v');
    await prefs.setString('k', 'v');
    await prefs.remove('missing');
    await _flush();
    await sub.cancel();
    expect(events, ['k']);
  });

  testWidgets('clear removes everything in one commit', (_) async {
    await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
    final prefs = EncryptedSharedPreferences.getInstance();
    await prefs.setMap({'a': '1', 'b': 2});
    await prefs.clear();
    await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
    expect(EncryptedSharedPreferences.getInstance().getKeys(), isEmpty);
  });

  testWidgets('legacy data is untouched by the native backend', (_) async {
    await EncryptedSharedPreferences.initialize('1111111111111111');
    final legacy = EncryptedSharedPreferences.getInstance();
    await legacy.setString('legacy-key', 'legacy');
    await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
    expect(EncryptedSharedPreferences.getInstance().getKeys(), isEmpty);
    await EncryptedSharedPreferences.initialize('1111111111111111');
    expect(EncryptedSharedPreferences.getInstance().getString('legacy-key'), 'legacy');
    await EncryptedSharedPreferences.getInstance().clear();
  });
}
