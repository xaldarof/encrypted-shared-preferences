// Copied into a worktree of v1.0.1 by generate_fixtures.sh and run there, so
// the fixture is written by the released 1.0.1 code itself.
import 'dart:convert';
import 'dart:io';

import 'package:encrypt_shared_preferences/provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  test('capture', () async {
    const key = '1111111111111111';
    SharedPreferences.setMockInitialValues({});
    await EncryptedSharedPreferences.initialize(key);
    final sync = EncryptedSharedPreferences.getInstance();
    await sync.setString('token', 'abc/def');
    await sync.setString('blank', '');
    await sync.setInt('count', 42);
    await sync.setDouble('ratio', 1.5);
    await sync.setBool('flag', true);
    await sync.setStringList('tags', ['x', 'y']);
    final raw = await SharedPreferences.getInstance();

    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    await EncryptedSharedPreferencesAsync.initialize(key);
    final async = EncryptedSharedPreferencesAsync.getInstance();
    await async.setString('token', 'async-value');
    await async.setInt('count', 7);
    await async.setStringList('tags', ['a']);

    File(Platform.environment['FIXTURE_OUT']!).writeAsStringSync(const JsonEncoder.withIndent('  ').convert({
      'writtenBy': 'encrypt_shared_preferences 1.0.1 (61d8088)',
      'key': key,
      'sharedPreferences': {for (final k in raw.getKeys()) k: raw.get(k)},
      'sharedPreferencesAsync': await SharedPreferencesAsync().getAll(),
    }));
  });
}
