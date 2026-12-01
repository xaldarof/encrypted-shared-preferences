// Pins the 1.x public signatures. Each tear-off is assigned to an explicitly
// typed variable, so a changed parameter or return type fails to compile.

// ignore_for_file: deprecated_member_use_from_same_package, unused_local_variable, omit_local_variable_types, prefer_function_declarations_over_variables, prefer_const_declarations
import 'dart:async';

import 'package:encrypt_shared_preferences/provider.dart';
import 'package:encrypt_shared_preferences/src/crypto/aes.dart';
import 'package:encrypt_shared_preferences/src/decorators/shared_preferences_async_decorator.dart';
import 'package:encrypt_shared_preferences/src/decorators/shared_preferences_decorator.dart';
import 'package:encrypt_shared_preferences/src/listener.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _CustomEncryptor extends IEncryptor {
  @override
  String encrypt(String key, String plainText) => plainText;

  @override
  String decrypt(String key, String encryptedData) => encryptedData;
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    await EncryptedSharedPreferences.initialize('1111111111111111');
    await EncryptedSharedPreferencesAsync.initialize('1111111111111111');
  });

  test('EncryptedSharedPreferences', () {
    final Future<void> Function(String, {IEncryptor? encryptor}) init =
        EncryptedSharedPreferences.initialize;
    final EncryptedSharedPreferences Function() instance =
        EncryptedSharedPreferences.getInstance;
    final p = EncryptedSharedPreferences.getInstance();

    final Stream<String> stream = p.stream;
    final Future<bool> Function({bool notify}) clear = p.clear;
    final Future<bool> Function(
        {bool notify,
        required Function(String key, String value) condition}) removeWhere =
        p.removeWhere;
    final Future<bool> Function(String, {bool notify}) remove = p.remove;
    final Set<String> Function() getKeys = p.getKeys;
    final String? Function(String, {String? defaultValue}) get = p.get;
    final Future<bool> Function(String, String?, {bool notify}) setString =
        p.setString;
    final Future<bool> Function(String, int?, {bool notify}) setInt = p.setInt;
    final Future<bool> Function(String, double?, {bool notify}) setDouble =
        p.setDouble;
    final Future<bool> Function(String, bool?, {bool notify}) setBoolean =
        p.setBoolean;
    final Future<bool> Function(String, bool?, {bool notify}) setBool =
        p.setBool;
    final Future<bool> Function(String, List<String>?, {bool notify})
        setStringList = p.setStringList;
    final List<String>? Function(String, {String? defaultValue})
        getStringList = p.getStringList;
    final String? Function(String, {String? defaultValue}) getString =
        p.getString;
    final int? Function(String, {int? defaultValue}) getInt = p.getInt;
    final double? Function(String, {double? defaultValue}) getDouble =
        p.getDouble;
    final bool? Function(String, {bool? defaultValue}) getBoolean =
        p.getBoolean;
    final bool? Function(String, {bool? defaultValue}) getBool = p.getBool;
    final Future<void> Function() reload = p.reload;
    final Stream<String> Function({String? key}) observe = p.observe;
    final Stream<String> Function({required Set<String> keys}) observeSet =
        p.observeSet;
    final Stream<String> Function({String? key}) listen = p.listen;
    final Stream<String> Function({required Set<String> keys}) listenSet =
        p.listenSet;
    final Future<void> Function(Map<String, dynamic>, {bool notify}) setMap =
        p.setMap;
  });

  test('EncryptedSharedPreferencesAsync', () {
    final Future<void> Function(String, {IEncryptor? encryptor}) init =
        EncryptedSharedPreferencesAsync.initialize;
    final EncryptedSharedPreferencesAsync Function() instance =
        EncryptedSharedPreferencesAsync.getInstance;
    final p = EncryptedSharedPreferencesAsync.getInstance();

    final Stream<String> stream = p.stream;
    final Future<bool> Function({bool notify, Set<String>? allowList}) clear =
        p.clear;
    final Future<bool> Function(
        {bool notify, required Function(String key) condition}) removeWhere =
        p.removeWhere;
    final Future<bool> Function(String, {bool notify}) remove = p.remove;
    final Future<Set<String>> Function({Set<String>? allowList}) getKeys =
        p.getKeys;
    final Future<bool> Function(String, String?, {bool notify}) setString =
        p.setString;
    final Future<bool> Function(String, int?, {bool notify}) setInt = p.setInt;
    final Future<bool> Function(String, double?, {bool notify}) setDouble =
        p.setDouble;
    final Future<bool> Function(String, bool?, {bool notify}) setBoolean =
        p.setBoolean;
    final Future<bool> Function(String, bool?, {bool notify}) setBool =
        p.setBool;
    final Future<String?> Function(String, {String? defaultValue}) getString =
        p.getString;
    final Future<int?> Function(String, {int? defaultValue}) getInt = p.getInt;
    final Future<double?> Function(String, {double? defaultValue}) getDouble =
        p.getDouble;
    final Future<bool?> Function(String, {bool? defaultValue}) getBoolean =
        p.getBoolean;
    final Future<bool?> Function(String, {bool? defaultValue}) getBool =
        p.getBool;
    final Future<bool> Function(String, List<String>?, {bool notify})
        setStringList = p.setStringList;
    final Future<List<String>?> Function(String, {String? defaultValue})
        getStringList = p.getStringList;
    final Stream<String> Function({String? key}) observe = p.observe;
    final Stream<String> Function({required Set<String> keys}) observeSet =
        p.observeSet;
    final Stream<String> Function({String? key}) listen = p.listen;
    final Stream<String> Function({required Set<String> keys}) listenSet =
        p.listenSet;
    final Future<void> Function(Map<String, dynamic>, {bool notify}) setMap =
        p.setMap;
    final Future<Map<String, dynamic>> Function(
        {required Set<String> allowList}) getAsMap = p.getAsMap;
  });

  test('IEncryptor can still be extended with two methods', () {
    final IEncryptor encryptor = _CustomEncryptor();
    final String Function(String, String) encrypt = encryptor.encrypt;
    final String Function(String, String) decrypt = encryptor.decrypt;
    expect(encrypt('k', 'v'), 'v');
    expect(AESEncryptor(), isA<IEncryptor>());
  });

  test('builders keep their constructors', () {
    final Widget Function(EncryptedSharedPreferences, String?) build =
        (prefs, key) => const SizedBox();
    final Widget Function(EncryptedSharedPreferencesAsync, String?)
        buildAsync = (prefs, key) => const SizedBox();
    expect(
        SharedBuilder(
            key: const ValueKey(1), listenKeys: const {'a'}, builder: build),
        isA<StatelessWidget>());
    expect(SharedBuilderAsync(listenKeys: null, builder: buildAsync),
        isA<StatelessWidget>());
  });

  test('decorators keep their constructors and supertypes', () async {
    final SharedPreferences sync = SharedPreferencesDecorator(
      preferences: await SharedPreferences.getInstance(),
      encryptor: AESEncryptor(),
      key: '1111111111111111',
    );
    final SharedPreferencesAsync async = SharedPreferencesDecoratorAsync(
      encryptor: AESEncryptor(),
      key: '1111111111111111',
    );
    final StreamController<String> a =
        (sync as SharedPreferencesDecorator).listenable;
    final StreamController<String> b =
        (async as SharedPreferencesDecoratorAsync).listenable;
    final OnValueChangeListener listener =
        (String key, dynamic value, dynamic oldValue) {};
    expect([a, b, listener], hasLength(3));
  });
}
