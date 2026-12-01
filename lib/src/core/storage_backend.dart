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

  /// Values are encrypted in Dart with AES-256-GCM (format v2, a fresh
  /// random nonce per write) using a key derived with HKDF-SHA256 from the key
  /// passed to `initializeWith`. Types are preserved. The key still lives in
  /// the app, so this protects data at rest, not against someone who can
  /// extract the key from the app binary.
  dart,

  /// Values are encrypted natively (AES-256-GCM, ciphertext format v2) with a
  /// data key that is generated on the device and protected by an Android
  /// Keystore key or the iOS Keychain. No key is passed from Dart and none
  /// reaches it. Android API 23+ and iOS 13+.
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
