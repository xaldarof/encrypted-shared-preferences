import 'package:flutter/foundation.dart';

import '../native/native_client.dart';
import 'errors.dart';
import 'storage_backend.dart';

/// What this device supports. Obtain with `capabilities()` on either facade.
class StorageCapabilities {
  const StorageCapabilities._({
    required this.nativeAvailable,
    this.unavailableReason,
    this.hardwareBackedKey,
    this.platformVersion,
  });

  /// True when [StorageBackend.native] can be initialised.
  final bool nativeAvailable;

  /// Why [StorageBackend.native] is unavailable, or null when it is available.
  final String? unavailableReason;

  /// True when the native key lives in secure hardware (TEE or StrongBox);
  /// null when unknown or the key does not exist yet.
  final bool? hardwareBackedKey;

  /// Android API level or iOS version, when known.
  final String? platformVersion;

  /// Whether [backend] can be initialised here. `legacy` and `dart` always
  /// can.
  bool isAvailable(StorageBackend backend) =>
      backend != StorageBackend.native || nativeAvailable;

  /// Transports usable with [StorageBackend.native].
  Set<NativeTransport> get transports =>
      nativeAvailable ? const {NativeTransport.methodChannel} : const {};

  @override
  String toString() => 'StorageCapabilities(native: $nativeAvailable'
      '${unavailableReason == null ? '' : ', reason: $unavailableReason'})';
}

/// Why the native backend cannot run on this platform at all, or null.
String? nativePlatformUnsupportedReason() {
  if (kIsWeb) return 'the native backend is not available on the web';
  if (defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS) {
    return 'the native backend is not available on '
        '${defaultTargetPlatform.name} in this release';
  }
  return null;
}

/// Queries the native engine for the default store's capabilities.
Future<StorageCapabilities> queryCapabilities() async {
  final unsupported = nativePlatformUnsupportedReason();
  if (unsupported != null) {
    return StorageCapabilities._(
        nativeAvailable: false, unavailableReason: unsupported);
  }
  try {
    final native = await NativeStoreClient('default').capabilities();
    return StorageCapabilities._(
      nativeAvailable: native.available,
      unavailableReason: native.unavailableReason,
      hardwareBackedKey: native.hardwareBackedKey,
      platformVersion: native.platformVersion,
    );
  } on StorageBackendUnavailableException catch (e) {
    return StorageCapabilities._(
        nativeAvailable: false, unavailableReason: e.reason);
  }
}
