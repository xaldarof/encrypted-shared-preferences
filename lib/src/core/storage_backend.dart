/// Storage engine used by [EncryptedSharedPreferences] and
/// [EncryptedSharedPreferencesAsync].
///
/// The backend decides where values are stored and how they are encrypted.
/// It is chosen explicitly in `initialize`; the package never switches
/// backends or storage formats on its own.
library;

/// Where values are stored and how they are encrypted.
enum StorageBackend {
  /// The 1.x implementation: values are encrypted in Dart with the key passed
  /// to `initialize` (or a custom `IEncryptor`) and stored in
  /// `shared_preferences`. The on-disk format is unchanged from 1.x.
  ///
  /// This is the default, so existing applications keep their behaviour.
  legacy,

  /// Values are encrypted in Dart with AES-256-GCM using a key derived from
  /// the key passed to `initialize`. Not available in this release.
  dart,

  /// Values are encrypted natively with a key generated and protected by the
  /// Android Keystore or iOS Keychain. No key is passed from Dart.
  /// Not available in this release.
  native,
}

/// How Dart talks to the native storage engine. Only meaningful for
/// [StorageBackend.native].
enum NativeTransport {
  /// Platform channels. Works on every Flutter version the package supports.
  methodChannel,

  /// Direct JNI / FFI calls, provided by the separate
  /// `encrypt_shared_preferences_interop` package.
  directInterop,
}
