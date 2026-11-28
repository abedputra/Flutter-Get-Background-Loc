package com.abedputra.flutter_get_background_loc

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Handler

/**
 * Barometer (TYPE_PRESSURE). Keeps an exponentially smoothed pressure and the
 * altitude derived with [SensorManager.getAltitude]. Absent sensor = [available]
 * false and every getter returns null (graceful, nothing is reported).
 * Floors / relative altitude are computed in Dart (shared with iOS).
 */
internal class BaroMonitor(ctx: Context) : SensorEventListener {
    private val sm = ctx.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val sensor: Sensor? = sm.getDefaultSensor(Sensor.TYPE_PRESSURE)
    @Volatile private var pressure: Float? = null
    @Volatile var active = false; private set

    val available: Boolean get() = sensor != null

    fun start(handler: Handler) {
        val s = sensor ?: return
        active = sm.registerListener(this, s, 1_000_000, handler) // ~1 Hz is plenty for floors
    }

    fun stop() {
        sm.unregisterListener(this)
        active = false
        pressure = null
    }

    override fun onSensorChanged(e: SensorEvent) {
        val p = e.values[0]
        val prev = pressure
        pressure = if (prev == null) p else prev + 0.3f * (p - prev)
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    /** (hPa, altitude m above the standard atmosphere) or null. */
    fun snapshot(): Pair<Double, Double>? {
        val p = pressure ?: return null
        return Pair(p.toDouble(), SensorManager.getAltitude(SensorManager.PRESSURE_STANDARD_ATMOSPHERE, p).toDouble())
    }
}
