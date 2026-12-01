// Drives the example app's UI on a device or simulator.
import 'package:encrypt_shared_preferences/provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:native_add_example/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('demo: native counter, migration and rotation', (tester) async {
    await EncryptedSharedPreferences.resetNativeStorage();
    await tester.pumpWidget(const DemoApp());
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.textContaining('Native backend available'), findsOneWidget);

    await tester.tap(find.text('Write 1.x data'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.tap(find.text('Migrate to native'));
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(find.textContaining(RegExp(r'Migrated \{(token, count|count, token)\}')),
        findsOneWidget);
    expect(find.text('count = 41'), findsOneWidget);

    await tester.tap(find.text('+1'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('count = 42'), findsOneWidget);

    await tester.tap(find.text('Rotate key'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('Rotated to key version 2'), findsOneWidget);
    expect(find.textContaining('keyRotated'), findsOneWidget);
  });
}
