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
  * Added `StorageBackend`, `NativeTransport`, `StorageBackendUnavailableException` and `initializeWith(...)`. `initialize(key, {encryptor})` is unchanged and still uses the legacy backend. `dart` and `native` backends are not available yet and throw instead of falling back.
  * Corrected the SDK constraint to the real floor: Dart >=3.6.0, Flutter >=3.27.0 (already required by `devtools_shared ^11.2.0`).
  * Observers now survive calling `initialize` again.
  * Fixed: async `remove(key)` notified every key; `set*(key, null)` notified twice and ignored `notify: false`; sync `remove` notified before the write; `setMap` ignored `notify`; `getAsMap` returned wrong values (and async ignored `allowList`); async `clear(allowList:)` / `getKeys(allowList:)` did not match plain key names.
  * The async decorator no longer logs raw stored key names in debug mode.
  * New exports from `provider.dart` (`StorageBackend`, `NativeTransport`, `StorageBackendUnavailableException`) may clash with identically named classes imported from another package; hide them with `hide` if needed.
