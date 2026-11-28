package com.abedputra.flutter_get_background_loc

import android.content.Context
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * Headless FlutterEngine owned by the foreground service. It runs
 * `flutterGetBackgroundLocBackgroundMain` (BackgroundRuntime) which is the
 * single owner of filtering and uploading, and it lives as long as the
 * service does – independent of the UI Activity.
 */
internal object BackgroundEngine {
    private const val TAG = "FlutterGetBackgroundLoc"
    private const val LIBRARY = "package:flutter_get_background_loc/flutter_get_background_loc.dart"
    private const val ENTRYPOINT = "flutterGetBackgroundLocBackgroundMain"

    private var engine: FlutterEngine? = null
    val isRunning: Boolean get() = engine != null

    /** Must be called on the main thread. */
    fun start(ctx: Context, library: String? = null, function: String? = null) {
        if (engine != null) return
        try {
            val app = ctx.applicationContext
            val loader = FlutterInjector.instance().flutterLoader()
            if (!loader.initialized()) loader.startInitialization(app)
            loader.ensureInitializationComplete(app, null)
            val e = FlutterEngine(app) // registers all plugins of the app (incl. this one)
            e.dartExecutor.executeDartEntrypoint(
                if (!library.isNullOrEmpty() && !function.isNullOrEmpty()) {
                    DartExecutor.DartEntrypoint(loader.findAppBundlePath(), library, function)
                } else {
                    DartExecutor.DartEntrypoint(loader.findAppBundlePath(), LIBRARY, ENTRYPOINT)
                },
            )
            engine = e
            Log.i(TAG, "Background Dart isolate started")
        } catch (t: Throwable) {
            Log.e(TAG, "Cannot start background isolate", t)
            EventBus.error("backgroundIsolateFailed", t.message)
        }
    }

    fun stop() {
        runCatching { engine?.destroy() }
        engine = null
        EventBus.clearPending()
    }
}
