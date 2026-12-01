# encrypt_shared_preferences

Encrypted key-value storage for Flutter with three storage backends, reactive
change events across Flutter engines and native code, key rotation, and
explicit migration from 1.x. Existing 1.x code keeps working unchanged.

[pub.dev](https://pub.dev/packages/encrypt_shared_preferences)

> **Security advisory for 1.x data.** The 1.x cipher (still used by
> `StorageBackend.legacy`, the default, so existing data stays readable) is
> AES-CTR with the IV set to the key. Every value reuses one keystream, so
> anyone with a copy of the stored data can learn relationships between
> plaintexts without the key, and data can be modified undetected. New apps
> should use `StorageBackend.native`; existing apps should
> [migrate](#migrating-from-1x).

## Contents

- [Choosing a backend](#choosing-a-backend)
- [Installation](#installation)
- [Native backend](#native-backend)
- [Dart backend](#dart-backend)
- [Legacy backend (1.x)](#legacy-backend-1x)
- [Observing changes](#observing-changes)
- [Key rotation](#key-rotation)
- [Migrating from 1.x](#migrating-from-1x)
- [Security guarantees](#security-guarantees)
- [Compatibility](#compatibility)
- [Known limitations](#known-limitations)

## Choosing a backend

| | `native` | `dart` | `legacy` (default) |
| --- | --- | --- | --- |
| Cipher | AES-256-GCM, random nonce | AES-256-GCM, random nonce | AES-128-CTR, fixed IV |
| Key | generated on device, Android Keystore / iOS Keychain; never in Dart | derived (HKDF-SHA256) from a secret you pass | the 16-char key you pass |
| Platforms | Android 6+ (API 23), iOS 13+ | all | all |
| Types preserved | yes | yes | no (stored as strings) |
| Events from other engines and native code | yes | on `synchronize()` | no |
| Key rotation | yes | no | no |
| Custom `IEncryptor` | no | no | yes |

The backend is always chosen explicitly. The package never falls back to
another backend: an unavailable one throws `StorageBackendUnavailableException`.

```dart
final caps = await EncryptedSharedPreferences.capabilities();
if (!caps.isAvailable(StorageBackend.native)) {
  print(caps.unavailableReason); // e.g. "Android API 21; the native backend needs API 23"
}
```

## Installation

```yaml
dependencies:
  encrypt_shared_preferences: ^2.0.0
```

Import either entry point; both export the same API:

```dart
import 'package:encrypt_shared_preferences/encrypt_shared_preferences.dart';
// or, as in 1.x:
import 'package:encrypt_shared_preferences/provider.dart';
```

## Native backend

```dart
WidgetsFlutterBinding.ensureInitialized();
await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
final prefs = EncryptedSharedPreferences.getInstance();

await prefs.setString('token', 'abc');
await prefs.setInt('count', 3);
prefs.getInt('count'); // 3 — synchronous
```

`EncryptedSharedPreferencesAsync` offers the same backend with `Future`
getters. The two classes share one native store.

- **Sync class:** keeps a decrypted copy in Dart memory so getters can be
  synchronous.
- **Async class:** asks native storage on every read and keeps no copy.

**Key management.** On first use, the device generates a random 256-bit data
key. Dart never receives it.

- **Android:** the key is wrapped by an AES key inside the Android Keystore
  (StrongBox when available, otherwise the TEE). Data lives in
  `noBackupFilesDir`, which Auto Backup never copies.
- **iOS:** the key is a Keychain item that is never synchronised through
  iCloud Keychain. The data file is in Application Support, with Data
  Protection until first unlock.

**iOS backups.** By default the key, and therefore the data, stays on the
device: `afterFirstUnlockThisDeviceOnly`. To let both travel with encrypted
backups to a new phone:

```dart
await EncryptedSharedPreferences.initializeWith(
  backend: StorageBackend.native,
  nativeOptions: const NativeStorageOptions(
      iosAccessibility: IosKeychainAccessibility.afterFirstUnlock),
);
```

**Errors.** None of these delete data:

| Exception | Meaning | What to do |
| --- | --- | --- |
| `StorageKeyUnavailableException` | data exists but its key is gone (e.g. restored to another device) | `resetNativeStorage()` deletes data and key and starts empty |
| `StorageLockedException` (iOS) | device not unlocked since it started | retry after unlock |
| `StorageCorruptedException` | data failed authentication | investigate; data is kept |
| `StorageFormatException` | written by a newer release | upgrade |

**Native code** reads and writes the same store, and Flutter observers see
those changes:

```kotlin
EspStore.get(context).putString("token", "from Kotlin")
```

```swift
try EspStore.shared().set(.string("from Swift"), forKey: "token")
```

## Dart backend

For platforms without the native backend (web, desktop), or when the data
must follow the user's backups everywhere:

```dart
await EncryptedSharedPreferences.initializeWith(
  key: 'a long random secret, at least 16 characters',
  backend: StorageBackend.dart,
);
```

The secret lives in your app, so this protects data at rest, but not against
someone who extracts the secret from the app binary. A wrong secret throws
`StorageCorruptedException` and never overwrites data. Each store is one
encrypted value in `shared_preferences`, separate from legacy data.

## Legacy backend (1.x)

Unchanged from 1.x, byte for byte:

```dart
await EncryptedSharedPreferences.initialize('1111111111111111');
final prefs = EncryptedSharedPreferences.getInstance();
await prefs.setString('user_token', 'xxxxxxxxxxxx');
prefs.getString('user_token');
await prefs.removeWhere(condition: (key, value) => key.startsWith('tmp_'));
```

A custom cipher still works:

```dart
class CustomEncryptor extends IEncryptor {
  @override
  String encrypt(String key, String plainText) => /* ... */;
  @override
  String decrypt(String key, String encryptedData) => /* ... */;
}

await EncryptedSharedPreferences.initialize(key, encryptor: CustomEncryptor());
```

## Observing changes

The 1.x key-name streams and builders work with every backend:

```dart
prefs.observe(key: 'token').listen((key) => print('$key changed'));
SharedBuilder(
  listenKeys: const {'token'},
  builder: (prefs, updatedKey) => Text(prefs.getString('token') ?? ''),
);
```

`observeEvents()` delivers typed events. Events never contain values; read the
latest value after receiving one.

```dart
prefs.observeEvents(key: 'token').listen((event) {
  print('${event.type} at revision ${event.revision} by ${event.origin}');
  final current = prefs.getString('token');
});
```

**Event types:**

- **Per key:** `created`, `updated`, `removed`.
- **Store-wide (key is null):** `cleared`, `reset`, `resynced`, `keyRotated`,
  `migrationCompleted`.

**Native backend:**

- **Ordering:** events come from native storage in revision order. They cover
  this engine's writes, other Flutter engines (add-to-app, `FlutterEngineGroup`)
  and native code alike.
- **Revisions:** every committed change increases the store's `revision()` by
  one. Writing an unchanged value commits nothing and sends no event.
- **Delivery:** events are not a durable queue. Reconciliation runs when you
  subscribe, when the app returns to the foreground, when a gap in revisions
  is detected, or when you call `synchronize()`. It replays missed changes, or
  emits `resynced` when they can no longer be replayed one by one.
- **Precision of replayed events:** they report `updated` for both created and
  updated keys, and they carry no origin.

**Other backends:**

- **Dart backend:** reports changes made elsewhere when you call
  `synchronize()` or `reload()`.
- **Legacy backend:** events cover writes made through the same instance, as
  in 1.x.

## Key rotation

```dart
final result = await prefs.rotateEncryptionKey(); // native backend only
print(result.keyVersion);
```

**How it works:**

1. A new data key is generated.
2. The store is re-encrypted with it and read back to verify.
3. The new store is committed with one atomic rename.
4. The old key is deleted only after data under the new key has been read
   successfully.

**Interruptions:** if the process dies at any step, the store stays readable
and the next open finishes or undoes the rotation.

**Effect on observers:** values and per-key revisions are unchanged; observers
receive `keyRotated`.

## Migrating from 1.x

Migration is explicit. Choosing a backend never migrates.

```dart
final report = await EncryptedSharedPreferences.migrate(
  from: const MigrationSource.legacy(
    key: '1111111111111111',
    // encryptor: CustomEncryptor(),       // if 1.x used one
    // store: LegacyStore.sharedPreferencesAsync, // data from EncryptedSharedPreferencesAsync
  ),
  to: StorageBackend.native,
  typeHints: {'count': int, 'isPremium': bool}, // optional
);

print(report.migratedKeys);      // now in native storage
print(report.failedKeys);        // name readable, value not: still in the source
print(report.unreadableEntries); // other libraries' keys or pre-1.0 formats

await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
// ...check the app works, then:
await EncryptedSharedPreferences.deleteMigratedSource(report);
```

**Before you migrate:**

- **One store per call:** the sync and async 1.x classes used separate stores
  on Android, so migrate each one separately.
- **Untyped values:** 1.x stored every scalar as a string. Values migrate as
  untyped strings that typed getters still read as 1.x did (`getInt` parses).
  `typeHints` stores real types instead.

**What `migrate` guarantees:**

- **The source is read** with the code that wrote it.
- **The source is never modified.** `deleteMigratedSource` later removes
  exactly the migrated entries.
- **Values are verified before commit.** Native stages the merged store and
  checks every value against a SHA-256 digest computed from the source, then
  commits atomically. A crash at any point leaves the target as it was.
- **It runs once per source.** Each migration is recorded, so a repeat run
  returns `alreadyMigrated` unless `force: true`.
- **An occupied target is protected.** If the target already holds data, the
  migration throws `MigrationConflictException` unless
  `conflictPolicy: ConflictPolicy.keepTarget` or `overwrite` is given.
- **Unreadable entries are reported.** Pre-1.0 formats (AES-CBC, zero-IV CTR,
  Salsa20) count as unreadable rather than being guessed at.
- **Strict mode is available.** `failOnUnreadable: true` aborts before
  anything is written.

`MigrationSource.dart(key: ...)` migrates data from the `dart` backend the
same way.

## Security guarantees

The native backend protects data at rest against anyone who obtains a copy of
the app's files, including from a backup or a device dump without access to
the hardware-backed key. It does not protect against:

- code running inside your app's process;
- a compromised or rooted/jailbroken OS;
- a debugger attached to a debuggable build.

Details:

- **Ciphertext format.** Versioned, with the header, revision and store name
  bound into the GCM authentication tag. Entries cannot be swapped between
  keys or stores.
- **Nonces.** A fresh 96-bit random nonce on every write. Rotation resets the
  key.
- **Plaintext in Dart.** Values cross the platform channel only when the app
  reads or writes them. Events carry key names, never values. The sync class
  keeps decrypted values in Dart memory, and Dart strings cannot be wiped.
- **Logging.** The package never logs values, keys or ciphertext.
- **Sandboxing.** Storage is private to the app. Nothing is shared with other
  apps.
- **Backups.**
  - Android: native data is never backed up, because the Keystore key cannot
    leave the device.
  - iOS: native data follows the chosen Keychain accessibility.
  - Legacy and `dart` data is backed up like any `shared_preferences` data.
- **On emulators and simulators** keys are software-protected
  (`capabilities().hardwareBackedKey == false`).

## Compatibility

| | Supported |
| --- | --- |
| Flutter / Dart | Flutter 3.27+ / Dart 3.6+ (tested locally on 3.29.3; CI also runs 3.27.4 and stable) |
| Android | `minSdk` 21; native backend API 23+ (tested on API 28 and 34 emulators) |
| iOS | 12.0; native backend iOS 13+ (tested on iOS 18.3 and 26.4 simulators) |
| Web, macOS, Windows, Linux | `legacy` and `dart` backends |
| 1.x imports | every 1.x file path still exists, including `package:encrypt_shared_preferences/src/...` |

**Direct native interop.** `NativeTransport.directInterop` (JNI/FFI calls
instead of platform channels) is planned as a separate
`encrypt_shared_preferences_interop` package, because its runtimes need
Flutter 3.35.6+ and Dart 3.10+. Until then it throws
`StorageBackendUnavailableException`; use the default
`NativeTransport.methodChannel`.

## Known limitations

- **Cross-process sync:** not supported yet. That covers Android
  multi-process apps and iOS app extensions through App Groups; it is planned
  for 2.1.
- **Store size:** each store is one encrypted file, and every write re-encrypts
  the whole store. That is fine at preferences scale (tens to a few hundred
  keys). It is not meant for large datasets.
- **`dart` backend across isolates:** two isolates writing the same store do
  not merge their changes; the last write wins.
- **Untested platform versions:** iOS 13–17 and Android API 23–27 have not
  been tested on devices or emulators.

## DevTools

The DevTools extension inspects values of the legacy backend.

![DevTools extension](https://github.com/xaldarof/encrypted-shared-preferences/blob/main/screenshots/devtools.png?raw=true)
