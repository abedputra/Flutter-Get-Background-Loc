package com.abedputra.flutter_get_background_loc

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.GnssStatus
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Opt-in GNSS warm-up: one short `GPS_PROVIDER` session (plus a `GnssStatus` callback) that runs
 * until a fix reaches the requested accuracy or the timeout elapses. It uses its own listeners, so
 * it neither needs nor disturbs the tracking service.
 *
 * Assistance data refresh (`force_time_injection`, `force_psds_injection`, legacy
 * `force_xtra_injection`) is best effort: the OS decides whether anything is downloaded, and the
 * host app must declare the normal permission `ACCESS_LOCATION_EXTRA_COMMANDS` for it. This class
 * never sends `delete_aiding_data`.
 */
@SuppressLint("MissingPermission")
internal object GnssWarmUp {
    private val running = AtomicBoolean(false)

    private val ASSISTANCE_COMMANDS = listOf("force_time_injection", "force_psds_injection", "force_xtra_injection")

    /** Runs a session. [onResult] is called exactly once, on the main thread. */
    fun run(context: Context, args: Map<*, *>, onResult: (Map<String, Any?>) -> Unit) {
        val started = SystemClock.elapsedRealtime()
        val timeoutMs = ((args["timeoutMs"] as? Number)?.toLong() ?: 60_000L).coerceIn(1_000L, 600_000L)
        val target = (args["targetAccuracyM"] as? Number)?.toDouble()?.takeIf { it > 0 } ?: 25.0
        val requireNetwork = args["requireNetwork"] == true
        val refresh = args["refreshAssistance"] != false
        val trackingRunning = LocationService.isRunning

        fun failure(reason: String, message: String, network: Boolean? = null) = mapOf<String, Any?>(
            "success" to false,
            "reason" to reason,
            "message" to message,
            "elapsedMs" to SystemClock.elapsedRealtime() - started,
            "networkAvailable" to network,
            "trackingWasRunning" to trackingRunning,
            "provider" to "gps",
            "completedAt" to System.currentTimeMillis(),
        )

        val fine = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        val coarse = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        if (!fine && !coarse) return onResult(failure("permissionDenied", "Location permission is not granted"))
        if (!fine) {
            return onResult(failure("preciseLocationRequired", "ACCESS_FINE_LOCATION is required for the GPS provider"))
        }
        val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            ?: return onResult(failure("unsupported", "No LocationManager"))
        if (!lm.allProviders.contains(LocationManager.GPS_PROVIDER)) {
            return onResult(failure("unsupported", "This device has no GPS provider"))
        }
        if (!LocationManagerCompat.isLocationEnabled(lm) || !runCatching { lm.isProviderEnabled(LocationManager.GPS_PROVIDER) }.getOrDefault(false)) {
            return onResult(failure("locationDisabled", "Location services or the GPS provider are switched off"))
        }
        val network = networkAvailable(context)
        if (requireNetwork && network != true) {
            return onResult(failure("networkUnavailable", "requireNetwork is set and the device is offline", network))
        }
        if (!running.compareAndSet(false, true)) {
            return onResult(failure("alreadyRunning", "A GNSS warm-up is already running", network))
        }

        val assistance = if (refresh) refreshAssistance(context, lm, network) else
            mapOf("attempted" to false, "accepted" to emptyList<String>(), "rejected" to emptyList<String>(), "skippedReason" to "disabled")

        val handler = Handler(Looper.getMainLooper())
        var finished = false
        var fixes = 0
        var bestAccuracy: Double? = null
        var firstFixLocalMs: Long? = null
        var firstFixOsMs: Long? = null
        var maxVisible = 0
        var maxUsed = 0
        var lastError: String? = null
        lateinit var listener: LocationListener
        lateinit var statusCallback: GnssStatus.Callback
        lateinit var timeoutTask: Runnable

        fun finish(reachedTarget: Boolean, reasonOverride: String? = null) {
            if (finished) return
            finished = true
            handler.removeCallbacks(timeoutTask)
            runCatching { lm.removeUpdates(listener) }
            runCatching { lm.unregisterGnssStatusCallback(statusCallback) }
            running.set(false)
            val reason = reasonOverride ?: when {
                reachedTarget -> null
                fixes == 0 -> "timeout"
                else -> "accuracyNotReached"
            }
            val ttff = firstFixOsMs ?: firstFixLocalMs
            onResult(
                mapOf(
                    "success" to reachedTarget,
                    "reason" to reason,
                    "message" to when {
                        reachedTarget -> null
                        reason == "timeout" -> "No GPS fix within ${timeoutMs / 1000} s"
                        reason == "accuracyNotReached" -> "Best accuracy ${bestAccuracy?.let { "%.1f".format(it) }} m, target $target m"
                        else -> lastError
                    },
                    "timeToFirstFixMs" to ttff,
                    "elapsedMs" to SystemClock.elapsedRealtime() - started,
                    "accuracyMeters" to bestAccuracy,
                    "satellitesVisible" to maxVisible.takeIf { it > 0 },
                    "satellitesUsed" to maxUsed.takeIf { it > 0 },
                    "networkAvailable" to network,
                    "assistance" to assistance,
                    "fixesReceived" to fixes,
                    "trackingWasRunning" to trackingRunning,
                    "provider" to "gps",
                    "completedAt" to System.currentTimeMillis(),
                ),
            )
        }

        timeoutTask = Runnable { finish(false) }

        statusCallback = object : GnssStatus.Callback() {
            override fun onSatelliteStatusChanged(status: GnssStatus) {
                var used = 0
                for (i in 0 until status.satelliteCount) if (status.usedInFix(i)) used++
                if (status.satelliteCount > maxVisible) maxVisible = status.satelliteCount
                if (used > maxUsed) maxUsed = used
            }

            override fun onFirstFix(ttffMillis: Int) {
                if (firstFixOsMs == null && ttffMillis > 0) firstFixOsMs = ttffMillis.toLong()
            }
        }

        listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                if (finished || isMock(location)) return
                fixes++
                if (firstFixLocalMs == null) firstFixLocalMs = SystemClock.elapsedRealtime() - started
                GnssFixClock.record(context, System.currentTimeMillis(), force = true)
                if (location.hasAccuracy()) {
                    val a = location.accuracy.toDouble()
                    if (bestAccuracy == null || a < bestAccuracy!!) bestAccuracy = a
                    if (a <= target) finish(true)
                }
            }

            override fun onProviderDisabled(provider: String) {
                if (provider == LocationManager.GPS_PROVIDER) {
                    lastError = "GPS provider was switched off during the warm-up"
                    finish(false, "locationDisabled")
                }
            }

            override fun onProviderEnabled(provider: String) {}

            @Deprecated("Deprecated in Java")
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
        }

        try {
            lm.registerGnssStatusCallback(statusCallback, handler)
        } catch (e: Exception) {
            // Satellite counts are optional; the fix session still works.
        }
        try {
            lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 0L, 0f, listener, Looper.getMainLooper())
        } catch (e: SecurityException) {
            lastError = e.message
            finish(false, "permissionDenied")
            return
        } catch (e: Exception) {
            lastError = e.message
            finish(false, "error")
            return
        }
        handler.postDelayed(timeoutTask, timeoutMs)
    }

    private fun isMock(l: Location): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) l.isMock else @Suppress("DEPRECATION") l.isFromMockProvider

    /** true / false when known, null when the state cannot be read. */
    private fun networkAvailable(context: Context): Boolean? = try {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        val caps = cm?.getNetworkCapabilities(cm.activeNetwork)
        if (cm == null) null else caps != null && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
    } catch (_: Exception) {
        null
    }

    private fun refreshAssistance(context: Context, lm: LocationManager, network: Boolean?): Map<String, Any?> {
        if (ContextCompat.checkSelfPermission(context, "android.permission.ACCESS_LOCATION_EXTRA_COMMANDS") !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return mapOf("attempted" to false, "accepted" to emptyList<String>(), "rejected" to emptyList<String>(), "skippedReason" to "permissionMissing")
        }
        if (network == false) {
            return mapOf("attempted" to false, "accepted" to emptyList<String>(), "rejected" to emptyList<String>(), "skippedReason" to "networkUnavailable")
        }
        val accepted = ArrayList<String>()
        val rejected = ArrayList<String>()
        for (cmd in ASSISTANCE_COMMANDS) {
            val ok = try {
                lm.sendExtraCommand(LocationManager.GPS_PROVIDER, cmd, null)
            } catch (_: Exception) {
                false
            }
            if (ok) accepted.add(cmd) else rejected.add(cmd)
        }
        return mapOf("attempted" to true, "accepted" to accepted, "rejected" to rejected, "skippedReason" to null)
    }
}

/** Persisted time of the last real GNSS fix (survives service restarts, written at most once a minute). */
internal object GnssFixClock {
    private const val PREFS = "flutter_get_background_loc_gnss"
    private const val KEY = "lastGnssFixAt"
    private const val MIN_WRITE_INTERVAL_MS = 60_000L

    @Volatile private var cached = 0L

    fun record(context: Context, at: Long, force: Boolean = false) {
        if (!force && at - cached < MIN_WRITE_INTERVAL_MS) return
        cached = at
        runCatching {
            context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putLong(KEY, at).apply()
        }
    }

    /** Epoch millis of the last real GNSS fix, or null when there was none. */
    fun last(context: Context): Long? {
        if (cached > 0) return cached
        val v = runCatching {
            context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getLong(KEY, 0L)
        }.getOrDefault(0L)
        if (v > 0) cached = v
        return v.takeIf { it > 0 }
    }
}
