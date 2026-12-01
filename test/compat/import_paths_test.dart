// Every Dart file shipped in 1.x must stay importable at the same path and
// keep declaring the same public symbols. This file fails to compile if a
// path moves or a symbol disappears.
//
// Paths removed during 0.x (before 1.0) are intentionally not restored; see
// the 2.0 design document.

// ignore_for_file: unused_import, deprecated_member_use_from_same_package
import 'package:encrypt_shared_preferences/provider.dart' as provider;
import 'package:encrypt_shared_preferences/encrypt_shared_preferences.dart'
    as entry;
import 'package:encrypt_shared_preferences/src/enc_shared_pref.dart' as p1;
import 'package:encrypt_shared_preferences/src/enc_shared_pref_async.dart'
    as p2;
import 'package:encrypt_shared_preferences/src/ui/shared_builder.dart' as p3;
import 'package:encrypt_shared_preferences/src/ui/shared_builder_async.dart'
    as p4;
import 'package:encrypt_shared_preferences/src/crypto/encryptor.dart' as p5;
import 'package:encrypt_shared_preferences/src/extension/shared_preferences_devtools_extension_data.dart'
    as p6;
import 'package:encrypt_shared_preferences/src/crypto/aes.dart' as p7;
import 'package:encrypt_shared_preferences/src/decorators/shared_preferences_decorator.dart'
    as p8;
import 'package:encrypt_shared_preferences/src/decorators/shared_preferences_async_decorator.dart'
    as p9;
import 'package:encrypt_shared_preferences/src/listener.dart' as p10;
import 'package:encrypt_shared_preferences/src/export.dart' as p11;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('1.x symbols resolve through their original paths', () {
    final types = <Type>[
      p1.EncryptedSharedPreferences,
      p2.EncryptedSharedPreferencesAsync,
      p3.SharedBuilder,
      p4.SharedBuilderAsync,
      p5.IEncryptor,
      p6.SharedPreferencesDevToolsExtensionData,
      p6.PostEvent,
      p7.AESEncryptor,
      p8.SharedPreferencesDecorator,
      p9.SharedPreferencesDecoratorAsync,
      p10.OnValueChangeListener,
      p11.EncryptedSharedPreferences,
    ];
    expect(types, hasLength(12));
    expect(p6.fieldToKeepDevtoolsExtensionLibraryAlive, isFalse);
  });

  test('entry points export the same classes as the original files', () {
    expect(provider.EncryptedSharedPreferences, p1.EncryptedSharedPreferences);
    expect(provider.EncryptedSharedPreferencesAsync,
        p2.EncryptedSharedPreferencesAsync);
    expect(provider.SharedBuilder, p3.SharedBuilder);
    expect(provider.SharedBuilderAsync, p4.SharedBuilderAsync);
    expect(provider.IEncryptor, p5.IEncryptor);
    expect(provider.SharedPreferencesDevToolsExtensionData,
        p6.SharedPreferencesDevToolsExtensionData);
    expect(entry.EncryptedSharedPreferences, p1.EncryptedSharedPreferences);
    expect(entry.StorageBackend.legacy, provider.StorageBackend.legacy);
    expect(entry.StorageBackendUnavailableException,
        provider.StorageBackendUnavailableException);
  });
}
