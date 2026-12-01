/// When the iOS Keychain lets the native store's key be read.
enum IosKeychainAccessibility {
  /// After the first unlock following a restart; the key never leaves this
  /// device, and the data is excluded from backups. The default.
  afterFirstUnlockThisDeviceOnly,

  /// After the first unlock; the key travels with encrypted backups (iCloud
  /// or an encrypted computer backup) to a new device, and so does the data.
  afterFirstUnlock,
}

/// Options for [StorageBackend.native], passed to `initializeWith`.
class NativeStorageOptions {
  /// iOS only; ignored on Android, where the Keystore key never leaves the
  /// device and the data is never backed up.
  ///
  /// Fixed by the first open in a process: opening the same store again with
  /// a different value throws.
  final IosKeychainAccessibility iosAccessibility;

  const NativeStorageOptions({
    this.iosAccessibility =
        IosKeychainAccessibility.afterFirstUnlockThisDeviceOnly,
  });
}
