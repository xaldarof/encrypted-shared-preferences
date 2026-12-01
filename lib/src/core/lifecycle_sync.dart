import 'dart:async';

import 'package:flutter/widgets.dart';

/// Reconciles every registered facade when the app returns to the
/// foreground, since events sent while it was in the background may have
/// been missed.
class LifecycleSync with WidgetsBindingObserver {
  LifecycleSync._();

  static final LifecycleSync instance = LifecycleSync._();

  final Map<String, Future<void> Function()> _targets = {};
  bool _attached = false;

  /// Registers [synchronize] under [name] (one per facade class).
  void register(String name, Future<void> Function() synchronize) {
    _targets[name] = synchronize;
    if (_attached) return;
    try {
      WidgetsBinding.instance.addObserver(this);
      _attached = true;
    } on FlutterError {
      // No binding (a plain Dart test or a background isolate): there is no
      // lifecycle to follow; reconciliation still runs on subscribe and gaps.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    for (final synchronize in _targets.values) {
      unawaited(synchronize().catchError((Object _) {}));
    }
  }
}
