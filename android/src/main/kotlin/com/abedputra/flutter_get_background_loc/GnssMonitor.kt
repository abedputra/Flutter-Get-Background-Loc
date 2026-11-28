package com.abedputra.flutter_get_background_loc

import android.annotation.SuppressLint
import android.location.GnssMeasurement
import android.location.GnssMeasurementRequest
import android.location.GnssMeasurementsEvent
import android.location.GnssStatus
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.SystemClock
import java.util.concurrent.Executor
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Collects GNSS quality metrics:
 *  - GnssStatus: visible / used satellites, average CN0, HDOP from geometry.
 *  - GnssMeasurements: requested with setFullTracking(true) on Android 12+
 *    (disables chipset duty cycling) and gated on STATE_CODE_LOCK +
 *    STATE_TOW_DECODED (GLONASS: STATE_GLO_TOD_DECODED).
 */
@SuppressLint("MissingPermission")
internal class GnssMonitor(private val lm: LocationManager) {
    @Volatile var satellites: Int? = null; private set
    @Volatile var usedInFix: Int? = null; private set
    @Volatile var cn0: Double? = null; private set
    @Volatile var hdop: Double? = null; private set
    /** Mean C/N0 (dB-Hz) of the strongest (up to) four used satellites; null if none used. */
    @Volatile var cn0Top4: Double? = null; private set
    @Volatile var validMeasurements: Int? = null; private set
    @Volatile var measurementCn0: Double? = null; private set
    @Volatile var pseudorangeRateUncertainty: Double? = null; private set
    @Volatile var measurementsStatus: String = "notRegistered"; private set
    @Volatile var fullTrackingActive: Boolean = false; private set
    @Volatile var lastStatusAt: Long = 0; private set

    private val statusCallback = object : GnssStatus.Callback() {
        override fun onSatelliteStatusChanged(status: GnssStatus) {
            var used = 0
            var sumUsed = 0.0
            var sumAll = 0.0
            val az = ArrayList<Double>()
            val el = ArrayList<Double>()
            val usedCn0 = ArrayList<Double>()
            for (i in 0 until status.satelliteCount) {
                sumAll += status.getCn0DbHz(i)
                if (status.usedInFix(i)) {
                    used++
                    sumUsed += status.getCn0DbHz(i)
                    az.add(status.getAzimuthDegrees(i).toDouble())
                    el.add(status.getElevationDegrees(i).toDouble())
                    val c = status.getCn0DbHz(i).toDouble()
                    if (c > 0.0) usedCn0.add(c)
                }
            }
            usedCn0.sortDescending()
            cn0Top4 = if (usedCn0.isEmpty()) null else usedCn0.take(4).average()
            satellites = status.satelliteCount
            usedInFix = used
            cn0 = when {
                used > 0 -> sumUsed / used
                status.satelliteCount > 0 -> sumAll / status.satelliteCount
                else -> null
            }
            hdop = computeHdop(az, el)
            lastStatusAt = SystemClock.elapsedRealtime()
        }

        override fun onStopped() {
            usedInFix = 0
        }
    }

    private val measurementsCallback = object : GnssMeasurementsEvent.Callback() {
        override fun onGnssMeasurementsReceived(event: GnssMeasurementsEvent) {
            var valid = 0
            var sum = 0.0
            var prrUnc = 0.0
            for (m in event.measurements) {
                val s = m.state
                val codeLock = (s and GnssMeasurement.STATE_CODE_LOCK) != 0
                val towDecoded = (s and GnssMeasurement.STATE_TOW_DECODED) != 0 ||
                    (m.constellationType == GnssStatus.CONSTELLATION_GLONASS &&
                        (s and GnssMeasurement.STATE_GLO_TOD_DECODED) != 0)
                if (codeLock && towDecoded) {
                    valid++
                    sum += m.cn0DbHz
                    prrUnc += m.pseudorangeRateUncertaintyMetersPerSecond
                }
            }
            validMeasurements = valid
            measurementCn0 = if (valid > 0) sum / valid else null
            // Doppler (pseudorange-rate) noise floor for the Dart EKF velocity model.
            pseudorangeRateUncertainty = if (valid > 0) prrUnc / valid else null
            measurementsStatus = "ready"
        }

        @Deprecated("Deprecated in Java")
        override fun onStatusChanged(status: Int) {
            measurementsStatus = when (status) {
                STATUS_READY -> "ready"
                STATUS_NOT_SUPPORTED -> "notSupported"
                STATUS_LOCATION_DISABLED -> "locationDisabled"
                STATUS_NOT_ALLOWED -> "notAllowed"
                else -> "unknown($status)"
            }
        }
    }

    fun start(handler: Handler, fullTracking: Boolean, measurements: Boolean = true) {
        try {
            lm.registerGnssStatusCallback(statusCallback, handler)
        } catch (e: Exception) {
            measurementsStatus = "statusError: ${e.message}"
        }
        if (!measurements) {
            measurementsStatus = "disabled"
            return
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val request = GnssMeasurementRequest.Builder().setFullTracking(fullTracking).build()
                val executor = Executor { r -> handler.post(r) }
                measurementsRegistered = lm.registerGnssMeasurementsCallback(request, executor, measurementsCallback)
                fullTrackingActive = measurementsRegistered && fullTracking
            } else {
                @Suppress("DEPRECATION")
                measurementsRegistered = lm.registerGnssMeasurementsCallback(measurementsCallback, handler)
                fullTrackingActive = false
            }
            if (measurementsStatus == "notRegistered") measurementsStatus = "registered"
        } catch (e: Exception) {
            measurementsStatus = "error: ${e.message}"
        }
    }

    @Volatile private var measurementsRegistered = false

    /**
     * Low-power switch of the measurement callback (Android 12+ for the full-tracking part).
     * [wanted] false = unregister it while the device is still: a registered measurement listener
     * keeps the GNSS engine tracking at 1 Hz even when no location is requested (field log: the
     * receiver kept delivering measurements while the location provider was OFF). Re-registers
     * (with full tracking when [fullTracking]) when wanted again.
     */
    fun setMeasurements(handler: Handler, wanted: Boolean, fullTracking: Boolean, pausedStatus: String = "pausedWhileStill") {
        try {
            if (!wanted) {
                if (!measurementsRegistered) return
                lm.unregisterGnssMeasurementsCallback(measurementsCallback)
                measurementsRegistered = false
                fullTrackingActive = false
                measurementsStatus = pausedStatus
                return
            }
            if (measurementsRegistered && (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || fullTrackingActive == fullTracking)) return
            if (measurementsRegistered) lm.unregisterGnssMeasurementsCallback(measurementsCallback)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val request = GnssMeasurementRequest.Builder().setFullTracking(fullTracking).build()
                val executor = Executor { r -> handler.post(r) }
                measurementsRegistered = lm.registerGnssMeasurementsCallback(request, executor, measurementsCallback)
                fullTrackingActive = measurementsRegistered && fullTracking
            } else {
                @Suppress("DEPRECATION")
                measurementsRegistered = lm.registerGnssMeasurementsCallback(measurementsCallback, handler)
                fullTrackingActive = false
            }
            measurementsStatus = "registered"
        } catch (e: Exception) {
            measurementsStatus = "error: ${e.message}"
        }
    }

    fun stop() {
        runCatching { lm.unregisterGnssStatusCallback(statusCallback) }
        runCatching { lm.unregisterGnssMeasurementsCallback(measurementsCallback) }
        measurementsRegistered = false
        fullTrackingActive = false
        measurementsStatus = "notRegistered"
    }

    /** Status is considered fresh if received within the last 10 s. */
    fun isFresh(): Boolean = SystemClock.elapsedRealtime() - lastStatusAt < 10_000

    companion object {
        /**
         * HDOP from line-of-sight geometry of satellites used in fix:
         * G rows = [-cos(el)sin(az), -cos(el)cos(az), -sin(el), 1],
         * Q = (G^T G)^-1, HDOP = sqrt(Q_ee + Q_nn).
         * Single receiver clock term (approximation for multi-GNSS).
         */
        fun computeHdop(azimuthDeg: List<Double>, elevationDeg: List<Double>): Double? {
            if (azimuthDeg.size < 4) return null
            val m = Array(4) { DoubleArray(4) }
            for (i in azimuthDeg.indices) {
                val a = Math.toRadians(azimuthDeg[i])
                val e = Math.toRadians(elevationDeg[i])
                val row = doubleArrayOf(-cos(e) * sin(a), -cos(e) * cos(a), -sin(e), 1.0)
                for (r in 0..3) for (c in 0..3) m[r][c] += row[r] * row[c]
            }
            val inv = invert(m) ?: return null
            val h = inv[0][0] + inv[1][1]
            return if (h > 0) sqrt(h) else null
        }

        private fun invert(src: Array<DoubleArray>): Array<DoubleArray>? {
            val n = src.size
            val a = Array(n) { r -> DoubleArray(2 * n) { c -> if (c < n) src[r][c] else if (c - n == r) 1.0 else 0.0 } }
            for (col in 0 until n) {
                var pivot = col
                for (r in col + 1 until n) if (abs(a[r][col]) > abs(a[pivot][col])) pivot = r
                if (abs(a[pivot][col]) < 1e-12) return null
                val tmp = a[col]; a[col] = a[pivot]; a[pivot] = tmp
                val pv = a[col][col]
                for (c in 0 until 2 * n) a[col][c] /= pv
                for (r in 0 until n) {
                    if (r == col) continue
                    val f = a[r][col]
                    if (f == 0.0) continue
                    for (c in 0 until 2 * n) a[r][c] -= f * a[col][c]
                }
            }
            return Array(n) { r -> DoubleArray(n) { c -> a[r][c + n] } }
        }
    }
}
