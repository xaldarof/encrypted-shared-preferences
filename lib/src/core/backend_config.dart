import '../crypto/encryptor.dart';
import 'capabilities.dart';
import 'errors.dart';
import 'native_options.dart';
import 'storage_backend.dart';

/// Checks an `initialize` configuration before any state is changed.
///
/// Throws [ArgumentError] for an invalid combination and
/// [StorageBackendUnavailableException] for a backend this release cannot
/// provide. Never falls back to a different backend.
void validateBackendConfig({
  required StorageBackend backend,
  required String? key,
  required IEncryptor? encryptor,
  required NativeTransport? transport,
  NativeStorageOptions? nativeOptions,
}) {
  if (transport != null && backend != StorageBackend.native) {
    throw ArgumentError.value(
        transport, 'transport', 'only applies to StorageBackend.native');
  }
  if (nativeOptions != null && backend != StorageBackend.native) {
    throw ArgumentError.value(nativeOptions, 'nativeOptions',
        'only applies to StorageBackend.native');
  }
  switch (backend) {
    case StorageBackend.legacy:
      if (key == null) {
        throw ArgumentError.notNull('key');
      }
    case StorageBackend.dart:
      if (key == null) {
        throw ArgumentError.notNull('key');
      }
      if (key.length < 16) {
        throw ArgumentError.value('<redacted>', 'key',
            'must be at least 16 characters for StorageBackend.dart');
      }
      if (encryptor != null) {
        throw ArgumentError.value(
            encryptor,
            'encryptor',
            'custom IEncryptor implementations are only supported by '
                'StorageBackend.legacy and by migration');
      }
    case StorageBackend.native:
      if (key != null) {
        throw ArgumentError.value(
            '<redacted>',
            'key',
            'must be null for StorageBackend.native; the key is generated '
                'and kept by the platform');
      }
      if (encryptor != null) {
        throw ArgumentError.value(
            encryptor, 'encryptor', 'must be null for StorageBackend.native');
      }
      if (transport == NativeTransport.directInterop) {
        throw const StorageBackendUnavailableException(
            StorageBackend.native,
            'NativeTransport.directInterop requires the '
            'encrypt_shared_preferences_interop package');
      }
      final unsupported = nativePlatformUnsupportedReason();
      if (unsupported != null) {
        throw StorageBackendUnavailableException(
            StorageBackend.native, unsupported);
      }
  }
}
