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
