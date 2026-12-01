// Pins the exact bytes StorageBackend.legacy writes. The expected values were
// captured from v1.0.1 (commit 61d8088). If one changes, existing user data
// becomes unreadable: do not update these values to make a test pass.
//
// The format reuses one AES-CTR keystream for every value (note the shared
// suffixes below). That is a known 1.x weakness; the legacy backend keeps it
// only so existing data stays readable.
import 'package:encrypt_shared_preferences/provider.dart';
import 'package:encrypt_shared_preferences/src/crypto/aes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _key = '1111111111111111';

const _cipher = {
  'hello': 'xWR8JFIOUtolh7J5CO3CAw==',
  'dataKey': 'yWBkKXZgINgnhbB7Cu/AAQ==',
  'true': '2XNlLTEJVd0igLV+D+rFBA==',
  '100': 'nDEgRTAIVNwjgbR/DuvEBQ==',
  '101.0': 'nDEhZg0OUtolh7J5CO3CAw==',
  'apple': 'zHFgJFgOUtolh7J5CO3CAw==',
  '   ': '',
  '': '',
};

// str='value', int=42, dbl=1.5, bool=true, empty='', list=['a','b']
const _syncStore = <String, Object>{
  '3nViRTAIVNwjgbR/DuvEBQ==': '22B8PVgOUtolh7J5CO3CAw==',
  'xG9kRTAIVNwjgbR/DuvEBQ==': 'mTMeRjMLV98ggrd8DejHBg==',
  'yWN8RTAIVNwjgbR/DuvEBQ==': 'nC8lRTAIVNwjgbR/DuvEBQ==',
  'z25/JDEJVd0igLV+D+rFBA==': '2XNlLTEJVd0igLV+D+rFBA==',
  'yGxgPEQOUtolh7J5CO3CAw==': '',
  'wWhjPDEJVd0igLV+D+rFBA==': [
    'zA4fRzIKVt4hg7Z9DOnGBw==',
    'zw4fRzIKVt4hg7Z9DOnGBw==',
  ],
};

void main() {
  test('AESEncryptor output is unchanged', () {
    final aes = AESEncryptor();
    _cipher.forEach((plain, cipher) {
      expect(aes.encrypt(_key, plain), cipher, reason: 'plaintext "$plain"');
    });
  });

  test('sync facade writes the 1.x bytes', () async {
    SharedPreferences.setMockInitialValues({});
    await EncryptedSharedPreferences.initialize(_key);
    final prefs = EncryptedSharedPreferences.getInstance();
    await prefs.setString('str', 'value');
    await prefs.setInt('int', 42);
    await prefs.setDouble('dbl', 1.5);
    await prefs.setBool('bool', true);
    await prefs.setString('empty', '');
    await prefs.setStringList('list', ['a', 'b']);

    final raw = await SharedPreferences.getInstance();
    expect({for (final k in raw.getKeys()) k: raw.get(k)}, _syncStore);
  });

  test('sync facade reads data written by 1.x', () async {
    SharedPreferences.setMockInitialValues(_syncStore);
    await EncryptedSharedPreferences.initialize(_key);
    final prefs = EncryptedSharedPreferences.getInstance();
    expect(prefs.getString('str'), 'value');
    expect(prefs.getInt('int'), 42);
    expect(prefs.getDouble('dbl'), 1.5);
    expect(prefs.getBool('bool'), true);
    expect(prefs.getString('empty'), '');
    expect(prefs.getStringList('list'), ['a', 'b']);
    expect(prefs.getKeys(), {'str', 'int', 'dbl', 'bool', 'empty', 'list'});
  });

  test('async facade writes and reads the 1.x bytes', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    await EncryptedSharedPreferencesAsync.initialize(_key);
    final prefs = EncryptedSharedPreferencesAsync.getInstance();
    await prefs.setString('str', 'value');
    await prefs.setStringList('list', ['a', 'b']);

    expect(await SharedPreferencesAsync().getAll(), {
      '3nViRTAIVNwjgbR/DuvEBQ==': '22B8PVgOUtolh7J5CO3CAw==',
      'wWhjPDEJVd0igLV+D+rFBA==': [
        'zA4fRzIKVt4hg7Z9DOnGBw==',
        'zw4fRzIKVt4hg7Z9DOnGBw==',
      ],
    });
    expect(await prefs.getString('str'), 'value');
    expect(await prefs.getStringList('list'), ['a', 'b']);
  });
}
