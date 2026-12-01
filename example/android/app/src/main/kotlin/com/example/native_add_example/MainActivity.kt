package com.example.native_add_example

import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineGroup
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import io.github.xaldarof.encrypt_shared_preferences.core.EspStore

class MainActivity : FlutterActivity() {
    // Test harness for example/integration_test: starts a second engine and
    // writes through the native API, as an app's own Kotlin code would.
    private var secondary: FlutterEngine? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "esp_test_harness")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startSecondaryEngine" -> {
                        if (secondary == null) {
                            val entrypoint = DartExecutor.DartEntrypoint(
                                FlutterInjector.instance().flutterLoader().findAppBundlePath(),
                                "package:native_add_example/secondary_engine.dart",
                                "secondaryEngineMain",
                            )
                            secondary = FlutterEngineGroup(this).createAndRunEngine(this, entrypoint)
                        }
                        result.success(null)
                    }
                    "nativeWrite" -> {
                        EspStore.get(applicationContext)
                            .putString(call.argument<String>("key")!!, call.argument<String>("value")!!)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        secondary?.destroy()
        super.onDestroy()
    }
}
