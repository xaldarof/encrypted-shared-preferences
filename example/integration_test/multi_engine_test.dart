// Scenarios A-C of the 2.0 design, on a real device or simulator:
//   cd example && flutter test integration_test/multi_engine_test.dart -d <device>
import 'dart:async';

import 'package:encrypt_shared_preferences/provider.dart';
import 'package:encrypt_shared_preferences/src/native/native_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
// Compiled in so the second engine can start at its entry point.
// ignore: unused_import
import 'package:native_add_example/secondary_engine.dart';

const _harness = MethodChannel('esp_test_harness');

Future<void> _nativeWrite(String key, String value) =>
    _harness.invokeMethod('nativeWrite', {'key': key, 'value': value});

/// Completes with the first value of [key] that satisfies [test].
Future<String?> _waitFor(EncryptedSharedPreferences prefs, String key,
    bool Function(String? value) test) async {
  if (test(prefs.getString(key))) return prefs.getString(key);
  final done = Completer<String?>();
  final sub = prefs.observeEvents(key: key).listen((_) {
    final value = prefs.getString(key);
    if (test(value) && !done.isCompleted) done.complete(value);
  });
  try {
    return await done.future.timeout(const Duration(seconds: 20));
  } finally {
    await sub.cancel();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late EncryptedSharedPreferences prefs;

  setUpAll(() async {
    await EncryptedSharedPreferences.resetNativeStorage();
    await EncryptedSharedPreferences.initializeWith(backend: StorageBackend.native);
    prefs = EncryptedSharedPreferences.getInstance();
    await _harness.invokeMethod('startSecondaryEngine');
    await _waitFor(prefs, 'engineB.ready', (v) => v != null);
  });

  testWidgets('A: engine B receives engine A\'s write and reads it', (_) async {
    await prefs.setString('ping', '1');
    expect(await _waitFor(prefs, 'pong', (v) => v == 'pong:1'), 'pong:1');
    await prefs.setString('ping', '2');
    expect(await _waitFor(prefs, 'pong', (v) => v == 'pong:2'), 'pong:2');
  });

  testWidgets('B: a native write reaches both engines', (_) async {
    final firstEvent = prefs.observeEvents(key: 'fromNative').first;
    final seenByA = _waitFor(prefs, 'fromNative', (v) => v == 'native-1');
    // Each subscription above reconciles first; let those finish so the
    // change below arrives as a live event (reconciled changes carry no
    // origin).
    await prefs.synchronize();
    await _nativeWrite('fromNative', 'native-1');
    expect(await seenByA, 'native-1');
    expect((await firstEvent.timeout(const Duration(seconds: 5))).origin, 'native');
    expect(await _waitFor(prefs, 'nativeSeenByB', (v) => v == 'native-1'), 'native-1');
  });

  testWidgets('C: changes missed while away are reconciled on resume', (_) async {
    final before = await prefs.revision();
    final events = <StorageEvent>[];
    final sub = prefs.observeEvents(key: 'whileAway').listen(events.add);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    NativeStoreClient.debugDropEvents = true; // this engine misses events
    await _nativeWrite('whileAway', 'changed natively');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(prefs.getString('whileAway'), isNull, reason: 'missed so far');
    NativeStoreClient.debugDropEvents = false;

    WidgetsBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    WidgetsBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await sub.cancel();

    expect(prefs.getString('whileAway'), 'changed natively');
    expect(events.map((e) => e.type), [StorageEventType.updated]);
    expect(await prefs.revision(), greaterThan(before));
  });
}
