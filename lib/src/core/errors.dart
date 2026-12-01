import 'storage_backend.dart';

/// Thrown when the requested [StorageBackend] (or transport) cannot be used
/// on this platform or in this release.
///
/// The package never falls back to a different backend when this happens.
class StorageBackendUnavailableException implements Exception {
  /// The backend that was requested.
  final StorageBackend backend;

  /// Why the backend cannot be used.
  final String reason;

  const StorageBackendUnavailableException(this.backend, this.reason);

  @override
  String toString() =>
      'StorageBackendUnavailableException: $backend is unavailable: $reason';
}

/// Thrown when stored data cannot be decrypted or authenticated: the key is
/// wrong, or the data was modified or damaged. The stored data is left
/// untouched.
class StorageCorruptedException implements Exception {
  final String reason;

  const StorageCorruptedException(this.reason);

  @override
  String toString() => 'StorageCorruptedException: $reason';
}

/// Thrown when stored data uses a format this release does not understand,
/// for example one written by a newer version of the package. The stored
/// data is left untouched.
class StorageFormatException implements Exception {
  final String reason;

  const StorageFormatException(this.reason);

  @override
  String toString() => 'StorageFormatException: $reason';
}

/// Thrown when native storage holds data but its encryption key is missing
/// or invalidated (for example after a restore to another device). The data
/// is kept; `resetNativeStorage()` is the only way to start over.
class StorageKeyUnavailableException implements Exception {
  final String reason;

  const StorageKeyUnavailableException(this.reason);

  @override
  String toString() => 'StorageKeyUnavailableException: $reason';
}

/// Thrown on iOS when the device has not been unlocked since it started, so
/// the Keychain will not release the native store's key. Nothing is lost;
/// retry after the user unlocks the device.
class StorageLockedException implements Exception {
  final String reason;

  const StorageLockedException(this.reason);

  @override
  String toString() => 'StorageLockedException: $reason';
}

/// Thrown by `migrate` when the target store already holds data and the
/// conflict policy is `ConflictPolicy.fail`. Nothing was changed.
class MigrationConflictException implements Exception {
  final String reason;

  const MigrationConflictException(this.reason);

  @override
  String toString() => 'MigrationConflictException: $reason';
}

/// Thrown by `migrate` when migrated data did not read back exactly as the
/// source held it, or when `failOnUnreadable` is set and some source entries
/// could not be decrypted. The source is untouched.
class MigrationException implements Exception {
  final String reason;

  const MigrationException(this.reason);

  @override
  String toString() => 'MigrationException: $reason';
}
