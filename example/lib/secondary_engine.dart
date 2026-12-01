// Test support: the entry point of a second Flutter engine, started by the
// example app's test harness (MainActivity / AppDelegate) for the
// multi-engine integration test. Not part of the example app's UI.
import 'package:encrypt_shared_preferences/provider.dart';
import 'package:flutter/widgets.dart';

/// Echoes changes it observes, so the primary engine can verify that this
/// engine both receives events and reads the latest values:
/// - `ping` written anywhere -> writes `pong` = `pong:<ping>`
/// - `fromNative` written by native code -> writes `nativeSeenByB` = its value
@pragma('vm:entry-point')
Future<void> secondaryEngineMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
  final prefs = EncryptedSharedPreferences.getInstance();
  prefs.observeEvents(keys: {'ping', 'fromNative'}).listen((event) {
    switch (event.key) {
      case 'ping':
        prefs.setString('pong', 'pong:${prefs.getString('ping')}');
      case 'fromNative':
        prefs.setString('nativeSeenByB', prefs.getString('fromNative'));
    }
  });
  await prefs.setString('engineB.ready', DateTime.now().toIso8601String());
}
