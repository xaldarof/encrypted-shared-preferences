* 0.0.1: Initial release.
* 0.0.2: Fix.
* 0.0.4: Remove, get keys, get keys and values as Map, remove.
* 0.0.5: Encryption modes.
* 0.0.6: Support: double,int,boolean
* 0.0.7: listeners, stream, single listen, listen all prefs
* 0.1.0: listen single key
* 0.1.2: fix invoke listeners on clear(),remove()
* 0.4.0: SharedBuilder
* 0.5.3: Fix save empty string error
* 0.5.5: Remove Salsa20 algorithm
* 0.5.6: Add temporary solution for get() method, remove unnecessary Future from getKeys()
* 0.5.7: Add docs for methods, deprecate commit()
* 0.7.0: Add batch saving
* 0.7.3: Add removeWhere method
* 0.7.4: Add removeWhere method param notifyEach
* 0.7.5: Add defaultValue param
* 0.8.1: Add missing method setStringList()
* 0.8.2: Fix recursion error on SharedPreferencesAsync clear
* 0.8.3: Fixed #15
* 0.8.4: Added new methods getBool,setBool for better integration with SharedPreferences
* 0.8.6: Fix notify on clear, removeWhere
* 0.8.7: Update key value change notify logic(notify will be invoked only after key change), Fix tests
* 0.8.8: Add simple devtools
* 0.8.9: Add devtools
* 0.9.2: Dev tools fix async api
* 0.9.3: Update Readme
* 0.9.5: Indicate on DevToolExtension added or updated key
* 0.9.10: Fix https://github.com/xaldarof/encrypted-shared-preferences/issues/19
* 1.0.0: Fix: async* + await for on a broadcast stream doesn't handle resubscription correctly
* 1.0.1: Fix: async* + await for on a broadcast stream doesn't handle resubscription correctly for legacy decorator 
* 2.0.0-dev.1: Backend abstraction (no format change; existing data and imports keep working)
  * Added `StorageBackend`, `NativeTransport`, `StorageBackendUnavailableException` and `initializeWith(...)`. `initialize(key, {encryptor})` is unchanged and still uses the legacy backend. The `native` backend is not available yet and throws instead of falling back.
  * Corrected the SDK constraint to the real floor: Dart >=3.6.0, Flutter >=3.27.0 (already required by `devtools_shared ^11.2.0`).
  * Observers now survive calling `initialize` again.
  * Fixed: async `remove(key)` notified every key; `set*(key, null)` notified twice and ignored `notify: false`; sync `remove` notified before the write; `setMap` ignored `notify`; `getAsMap` returned wrong values (and async ignored `allowList`); async `clear(allowList:)` / `getKeys(allowList:)` did not match plain key names.
  * The async decorator no longer logs raw stored key names in debug mode.
  * New exports from `provider.dart` (`StorageBackend`, `NativeTransport`, `StorageBackendUnavailableException`) may clash with identically named classes imported from another package; hide them with `hide` if needed.
  * New `StorageBackend.dart`: AES-256-GCM with a fresh random nonce per write, key derived with HKDF-SHA256, header and store name authenticated (ciphertext format v2). Values keep their types; blank strings are stored as-is. Each store is one encrypted entry in `shared_preferences`, so `clear`, `setMap` and `removeWhere` are atomic and key names are not visible. It never reads, changes or migrates legacy data. Typed getters throw `StateError` on a type mismatch. A wrong key or damaged data throws `StorageCorruptedException`; data from a newer release throws `StorageFormatException`; in both cases nothing is overwritten.
  * Added a direct dependency on `pointycastle` (already required by `encrypt`) for AES-GCM and HKDF.
  * New `StorageBackend.native` on Android (API 23+): values are encrypted in Kotlin with AES-256-GCM (ciphertext format v2, the same bytes as the `dart` backend) using a random data key wrapped by an Android Keystore key (StrongBox when available). No key is passed from Dart and none reaches it. Data lives in `noBackupFilesDir`, so it is not copied by Auto Backup. Writing an unchanged value commits nothing and sends no event. A missing or invalidated key throws `StorageKeyUnavailableException` and keeps the data; `resetNativeStorage()` is the only way to start over. The sync facade keeps a decrypted copy in Dart for its synchronous getters; the async facade reads through the channel. Both facades share one native store, and writes from either, from another engine or from Kotlin (`EspStore.get(context)`) reach the other's observers.
  * Added `capabilities()` and `resetNativeStorage()` to both facades, and `StorageCapabilities`, `StorageKeyUnavailableException`.
  * The package is now a Flutter plugin with an Android implementation. Other platforms are unaffected: `legacy` and `dart` work as before, and `native` reports itself unavailable.
  * `StorageBackend.native` on iOS 13+: values are encrypted in Swift with CryptoKit AES-256-GCM (ciphertext format v2, byte-compatible with Android and the `dart` backend) using a random data key stored in the Keychain, never synchronised through iCloud Keychain. Data lives in Application Support with Data Protection until first unlock. `NativeStorageOptions(iosAccessibility: ...)` chooses `afterFirstUnlockThisDeviceOnly` (default; data excluded from backups) or `afterFirstUnlock` (key and data travel with encrypted backups). Before the first unlock after a restart, reads throw the retryable `StorageLockedException`. The plugin keeps Flutter's iOS 12 floor and reports the native backend unavailable below iOS 13.
  * Added `NativeStorageOptions`, `IosKeychainAccessibility`, `StorageLockedException`, and `nativeOptions` on `initializeWith`.
  * Reactive storage: new `observeEvents({key, keys})` (typed `StorageEvent`s with type, revision and origin, never values), `revision()` and `synchronize()` on both facades. With the native backend, every event comes from native storage in revision order, including this engine's own writes, so changes from other Flutter engines and from native code are observed alike. Duplicates are dropped; a gap in revisions is repaired from native history (`changesSince`, kept for the last 1024 removals), or by a full reload and a `resynced` event when that history is gone. Reconciliation also runs when a listener subscribes and when the app returns to the foreground. Events are not a durable queue. The `dart` backend reconciles by comparing a reload with what it held; `legacy` events stay in-process, as in 1.x.
  * Resetting the native store keeps revisions increasing, so observers detect it.
  * Exported `StorageEvent` and `StorageEventType` (`created`, `updated`, `removed`, `cleared`, `reset`, `resynced`).
  * Key rotation: `rotateEncryptionKey()` (native backend) re-encrypts the store under a new data key, verifies it, commits with one atomic rename and retires the old key; a crash at any step is repaired on the next open. Observers receive `keyRotated`.
  * Explicit migration: `migrate(from: MigrationSource.legacy(key:, encryptor:, store:) | MigrationSource.dart(key:), to: StorageBackend.native, conflictPolicy:, typeHints:, keys:, failOnUnreadable:, force:)` returns a `MigrationReport`. The source is read with the original code and left untouched; native stages the merged store, checks every value against a SHA-256 digest from the source, commits atomically and records the migration so it is not repeated. Untyped 1.x values migrate as legacy strings that typed getters coerce as 1.x did. `deleteMigratedSource(report)` removes exactly the migrated entries. Pre-1.0 formats are reported as unreadable, never guessed. Added `MigrationConflictException`, `MigrationException`, `StorageEventType.keyRotated` and `migrationCompleted`.
  * Rewrote the README (backends, security guarantees, events, rotation, migration guide, compatibility, limitations) and the example app (a runnable tour of every feature, covered by an on-device UI test). Added a test that fails if storage or crypto code logs anything.
