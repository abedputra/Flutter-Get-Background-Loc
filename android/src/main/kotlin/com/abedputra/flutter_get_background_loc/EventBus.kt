package com.abedputra.flutter_get_background_loc

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import java.util.concurrent.CopyOnWriteArrayList

/** One Flutter engine attached to the plugin (UI engine or background engine). */
internal class Endpoint {
    @Volatile var sink: EventChannel.EventSink? = null
    @Volatile var isBackground = false
}

/**
 * Routes events between native and the Flutter engines:
 *  - RAW fixes / config / commands -> background isolate (buffered until it is ready)
 *  - processed fixes / send results / status -> UI isolate(s)
 * All sink access happens on the main thread.
 */
internal object EventBus {
    private const val MAX_PENDING = 1000
    private val main = Handler(Looper.getMainLooper())
    private val endpoints = CopyOnWriteArrayList<Endpoint>()
    private val pending = ArrayDeque<Map<String, Any?>>()

    fun register(e: Endpoint) = endpoints.add(e)
    fun unregister(e: Endpoint) = endpoints.remove(e)

    val backgroundAttached: Boolean get() = endpoints.any { it.isBackground && it.sink != null }

    private fun background(): EventChannel.EventSink? = endpoints.firstOrNull { it.isBackground && it.sink != null }?.sink

    fun toBackground(event: Map<String, Any?>) = main.post {
        val sink = background()
        if (sink == null) {
            pending.addLast(event)
            while (pending.size > MAX_PENDING) pending.removeFirst()
        } else {
            runCatching { sink.success(event) }
        }
    }

    fun flushPending() = main.post {
        val sink = background() ?: return@post
        while (pending.isNotEmpty()) runCatching { sink.success(pending.removeFirst()) }
    }

    fun clearPending() = main.post { pending.clear() }

    fun toUi(event: Map<String, Any?>) = main.post {
        for (e in endpoints) if (!e.isBackground) runCatching { e.sink?.success(event) }
    }

    fun status(status: String, message: String? = null) {
        toUi(mapOf("type" to "status", "status" to status, "message" to message))
    }

    fun error(code: String, message: String?) {
        toUi(mapOf("type" to "error", "code" to code, "message" to message))
    }
}

/** Upload statistics reported by the background isolate (for healthCheck). */
internal object UploadStats {
    @Volatile var queueSize: Int = 0
    @Volatile var lastSendAt: Long = 0
    @Volatile var lastStatus: Int? = null
    @Volatile var lastError: String? = null

    fun update(m: Map<*, *>) {
        (m["queueSize"] as? Number)?.let { queueSize = it.toInt() }
        (m["lastSendAt"] as? Number)?.let { lastSendAt = it.toLong() }
        lastStatus = (m["statusCode"] as? Number)?.toInt()
        lastError = m["error"] as? String
    }
}
