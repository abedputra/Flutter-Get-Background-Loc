package com.abedputra.flutter_get_background_loc

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Handler
import kotlin.math.sqrt

/**
 * Accelerometer window for the IMU-vs-GNSS anti-spoofing check.
 * Uses TYPE_LINEAR_ACCELERATION (gravity removed); falls back to
 * TYPE_ACCELEROMETER with a low-pass gravity estimate.
 * [snapshot] returns the RMS of |a| since the previous snapshot (one per fix).
 */
internal class ImuMonitor(ctx: Context) : SensorEventListener {
    private val sm = ctx.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val linear: Sensor? = sm.getDefaultSensor(Sensor.TYPE_LINEAR_ACCELERATION)
    private val accel: Sensor? = sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    private val gravity = FloatArray(3)
    private var gravityInit = false
    private var useFallback = false
    private val lock = Any()
    private var sumSq = 0.0
    private var count = 0
    @Volatile var active = false; private set

    val available: Boolean get() = linear != null || accel != null

    fun start(handler: Handler) {
        val s = linear ?: accel ?: return
        useFallback = linear == null
        active = sm.registerListener(this, s, 50_000, handler) // ~20 Hz
    }

    fun stop() {
        sm.unregisterListener(this)
        active = false
    }

    override fun onSensorChanged(e: SensorEvent) {
        var x = e.values[0]; var y = e.values[1]; var z = e.values[2]
        if (useFallback) {
            if (!gravityInit) { gravity[0] = x; gravity[1] = y; gravity[2] = z; gravityInit = true }
            val a = 0.9f
            gravity[0] = a * gravity[0] + (1 - a) * x
            gravity[1] = a * gravity[1] + (1 - a) * y
            gravity[2] = a * gravity[2] + (1 - a) * z
            x -= gravity[0]; y -= gravity[1]; z -= gravity[2]
        }
        synchronized(lock) {
            sumSq += (x * x + y * y + z * z).toDouble()
            count++
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    /** (RMS m/s², samples) since the last call; RMS null when no samples. */
    fun snapshot(): Pair<Double?, Int> = synchronized(lock) {
        val r = if (count > 0) sqrt(sumSq / count) else null
        val n = count
        sumSq = 0.0; count = 0
        Pair(r, n)
    }
}
