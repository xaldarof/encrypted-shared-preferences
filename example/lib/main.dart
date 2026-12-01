// A runnable tour of encrypt_shared_preferences 2.0 on Android and iOS:
// capability check, explicit backend choice, typed values, live events,
// migration of 1.x data, and key rotation.
import 'dart:async';

import 'package:encrypt_shared_preferences/encrypt_shared_preferences.dart';
import 'package:flutter/material.dart';

const _legacyKey = '1111111111111111';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DemoApp());
}

class DemoApp extends StatelessWidget {
  const DemoApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'encrypt_shared_preferences',
        theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo),
        home: const DemoPage(),
      );
}

class DemoPage extends StatefulWidget {
  const DemoPage({super.key});

  @override
  State<DemoPage> createState() => _DemoPageState();
}

class _DemoPageState extends State<DemoPage> {
  StorageCapabilities? _caps;
  StorageBackend? _backend;
  final List<String> _log = [];
  StreamSubscription<StorageEvent>? _events;

  EncryptedSharedPreferences get _prefs => EncryptedSharedPreferences.getInstance();

  @override
  void initState() {
    super.initState();
    EncryptedSharedPreferences.capabilities().then((caps) => setState(() => _caps = caps));
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  void _note(String line) => setState(() => _log.insert(0, line));

  /// The backend is always chosen explicitly; an unavailable one throws
  /// instead of silently falling back.
  Future<void> _use(StorageBackend backend) async {
    try {
      switch (backend) {
        case StorageBackend.legacy:
          await EncryptedSharedPreferences.initialize(_legacyKey);
        case StorageBackend.dart:
          // Use a long random secret in a real app.
          await EncryptedSharedPreferences.initializeWith(
              key: 'demo secret for the dart backend', backend: backend);
        case StorageBackend.native:
          await EncryptedSharedPreferences.initializeWith(backend: backend);
      }
    } on Exception catch (e) {
      _note('Cannot use ${backend.name}: $e');
      return;
    }
    await _events?.cancel();
    _events = _prefs.observeEvents().listen((e) =>
        _note('${e.type.name} ${e.key ?? '(store)'} · rev ${e.revision} · ${e.origin ?? '-'}'));
    setState(() => _backend = backend);
    _note('Using ${backend.name}');
  }

  int get _count => _prefs.getInt('count') ?? 0;

  Future<void> _writeLegacyDemoData() async {
    await EncryptedSharedPreferences.initialize(_legacyKey);
    await _prefs.setString('token', 'legacy-token');
    await _prefs.setInt('count', 41);
    _note('Wrote 1.x-format data (token, count)');
    setState(() => _backend = StorageBackend.legacy);
  }

  Future<void> _migrate() async {
    try {
      final report = await EncryptedSharedPreferences.migrate(
        from: const MigrationSource.legacy(key: _legacyKey),
        typeHints: {'count': int},
        conflictPolicy: ConflictPolicy.keepTarget,
      );
      _note(report.alreadyMigrated
          ? 'Already migrated'
          : 'Migrated ${report.migratedKeys}, skipped ${report.skippedKeys}, '
              'failed ${report.failedKeys.keys}, unreadable ${report.unreadableEntries}');
      await EncryptedSharedPreferences.deleteMigratedSource(report);
      await _use(StorageBackend.native);
    } on Exception catch (e) {
      _note('Migration failed: $e');
    }
  }

  Future<void> _rotate() async {
    try {
      final result = await _prefs.rotateEncryptionKey();
      _note('Rotated to key version ${result.keyVersion}');
    } on Object catch (e) {
      _note('Rotation unavailable: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final caps = _caps;
    final backend = _backend;
    return Scaffold(
      appBar: AppBar(title: const Text('Encrypted preferences 2.0')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(caps == null
              ? 'Checking device…'
              : caps.nativeAvailable
                  ? 'Native backend available (platform ${caps.platformVersion}, '
                      'hardware-backed key: ${caps.hardwareBackedKey ?? 'not created yet'})'
                  : 'Native backend unavailable: ${caps.unavailableReason}'),
          const SizedBox(height: 12),
          Wrap(spacing: 8, children: [
            for (final b in StorageBackend.values)
              ChoiceChip(
                label: Text(b.name),
                selected: backend == b,
                onSelected: (_) => _use(b),
              ),
          ]),
          if (backend != null) ...[
            const SizedBox(height: 16),
            SharedBuilder(
              listenKeys: const {'count'},
              builder: (prefs, _) => Text('count = $_count',
                  style: Theme.of(context).textTheme.headlineSmall),
            ),
            Wrap(spacing: 8, children: [
              FilledButton(
                  onPressed: () => _prefs.setInt('count', _count + 1), child: const Text('+1')),
              OutlinedButton(onPressed: _rotate, child: const Text('Rotate key')),
            ]),
          ],
          const Divider(height: 32),
          Text('Migration', style: Theme.of(context).textTheme.titleMedium),
          Wrap(spacing: 8, children: [
            OutlinedButton(
                onPressed: _writeLegacyDemoData, child: const Text('Write 1.x data')),
            OutlinedButton(
                onPressed: caps?.nativeAvailable == true ? _migrate : null,
                child: const Text('Migrate to native')),
          ]),
          const Divider(height: 32),
          Text('Events', style: Theme.of(context).textTheme.titleMedium),
          for (final line in _log) Text(line, style: const TextStyle(fontFamily: 'monospace')),
        ],
      ),
    );
  }
}
