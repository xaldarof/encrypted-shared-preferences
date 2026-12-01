import '../crypto/encryptor.dart';
import 'errors.dart';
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
}) {
  if (transport != null && backend != StorageBackend.native) {
    throw ArgumentError.value(
        transport, 'transport', 'only applies to StorageBackend.native');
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
        throw ArgumentError.value(encryptor, 'encryptor',
            'custom IEncryptor implementations are only supported by '
                'StorageBackend.legacy and by migration');
      }
      throw const StorageBackendUnavailableException(
          StorageBackend.dart, 'not implemented in this release');
    case StorageBackend.native:
      if (key != null) {
        throw ArgumentError.value('<redacted>', 'key',
            'must be null for StorageBackend.native; the key is generated '
                'and kept by the platform');
      }
      if (encryptor != null) {
        throw ArgumentError.value(encryptor, 'encryptor',
            'must be null for StorageBackend.native');
      }
      throw const StorageBackendUnavailableException(
          StorageBackend.native, 'not implemented in this release');
  }
}
