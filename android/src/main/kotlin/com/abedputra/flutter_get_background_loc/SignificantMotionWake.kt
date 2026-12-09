package com.abedputra.flutter_get_background_loc

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorManager
import android.hardware.TriggerEvent
import android.hardware.TriggerEventListener

/**
 * One-shot `TYPE_SIGNIFICANT_MOTION` wake-up sensor (0.13.5,
 * `motion.stillProbeSignificantMotionWake`). Armed while the balanced
 * (low-power) request is active; when the user starts walking, cycling or
 * riding in a car the sensor hub fires once and [onMotion] starts a
 * high-accuracy still probe right away. The sensor disarms itself after each
 * trigger; the service re-arms it. No permission is needed. Devices without
 * the sensor report [available] = false and keep the probe timer only.
 */
internal class SignificantMotionWake(context: Context, private val onMotion: () -> Unit) {
    private val manager = context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
    private val sensor: Sensor? = manager?.getDefaultSensor(Sensor.TYPE_SIGNIFICANT_MOTION)
    private var armed = false

    private val listener = object : TriggerEventListener() {
        override fun onTrigger(event: TriggerEvent?) {
            armed = false
            onMotion()
        }
    }

    val available: Boolean get() = sensor != null

    /** Arms the one-shot trigger; returns false when the sensor is missing or the request failed. */
    fun arm(): Boolean {
        if (armed) return true
        val m = manager ?: return false
        val s = sensor ?: return false
        armed = runCatching { m.requestTriggerSensor(listener, s) }.getOrDefault(false)
        return armed
    }

    fun disarm() {
        if (!armed) return
        val s = sensor
        if (s != null) runCatching { manager?.cancelTriggerSensor(listener, s) }
        armed = false
    }
}
