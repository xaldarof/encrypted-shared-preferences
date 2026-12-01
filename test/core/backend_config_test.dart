import 'package:encrypt_shared_preferences/provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _Identity extends IEncryptor {
  @override
  String encrypt(String key, String plainText) => plainText;

  @override
  String decrypt(String key, String encryptedData) => encryptedData;
}

void main() {
  // Platform channels need the binding; no native plugin is registered in
  // unit tests, so the native backend must report itself unavailable.
  TestWidgetsFlutterBinding.ensureInitialized();
  const key = '1111111111111111';

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('initializeWith defaults to the legacy backend', () async {
    await EncryptedSharedPreferences.initializeWith(key: key);
    final prefs = EncryptedSharedPreferences.getInstance();
    await prefs.setString('a', 'b');
    expect(prefs.getString('a'), 'b');
  });

  final invalid = <String, Future<void> Function()>{
    'legacy without key': () => EncryptedSharedPreferences.initializeWith(),
    'transport on legacy': () => EncryptedSharedPreferences.initializeWith(
        key: key, transport: NativeTransport.methodChannel),
    'dart with short key': () => EncryptedSharedPreferences.initializeWith(
        key: 'short', backend: StorageBackend.dart),
    'dart with custom encryptor': () =>
        EncryptedSharedPreferences.initializeWith(
            key: key, encryptor: _Identity(), backend: StorageBackend.dart),
    'native with key': () => EncryptedSharedPreferences.initializeWith(
        key: key, backend: StorageBackend.native),
    'native with encryptor': () => EncryptedSharedPreferences.initializeWith(
        encryptor: _Identity(), backend: StorageBackend.native),
    'async legacy without key': () =>
        EncryptedSharedPreferencesAsync.initializeWith(),
  };
  invalid.forEach((name, call) {
    test('rejects $name with ArgumentError', () {
      expect(call, throwsArgumentError);
    });
  });

  test('unavailable backends throw and never fall back', () async {
    for (final call in [
      () => EncryptedSharedPreferences.initializeWith(
          backend: StorageBackend.native),
      () => EncryptedSharedPreferencesAsync.initializeWith(
          backend: StorageBackend.native,
          transport: NativeTransport.directInterop),
    ]) {
      await expectLater(
          call, throwsA(isA<StorageBackendUnavailableException>()));
    }
  });

  test('error messages never contain the key', () async {
    try {
      await EncryptedSharedPreferences.initializeWith(
          key: 'secret-key-value-123', backend: StorageBackend.native);
      fail('expected an error');
    } on ArgumentError catch (e) {
      expect(e.toString(), isNot(contains('secret-key-value-123')));
    }
  });

  test('a failed initialize leaves the previous instance working', () async {
    await EncryptedSharedPreferences.initialize(key);
    final prefs = EncryptedSharedPreferences.getInstance();
    await prefs.setString('kept', 'yes');
    await expectLater(
        () => EncryptedSharedPreferences.initializeWith(
            backend: StorageBackend.native),
        throwsA(isA<StorageBackendUnavailableException>()));
    expect(prefs.getString('kept'), 'yes');
  });
}
