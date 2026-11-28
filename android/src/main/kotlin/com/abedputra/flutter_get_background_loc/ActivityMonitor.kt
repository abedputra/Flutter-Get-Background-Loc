package com.abedputra.flutter_get_background_loc

import android.Manifest
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.SystemClock
import androidx.core.content.ContextCompat
import com.google.android.gms.location.ActivityRecognition
import com.google.android.gms.location.ActivityTransition
import com.google.android.gms.location.ActivityTransitionRequest
import com.google.android.gms.location.ActivityTransitionResult
import com.google.android.gms.location.DetectedActivity

/**
 * Activity Recognition *Transition* API (play-services-location). Transitions
 * are delivered to [ActivityTransitionReceiver] (works with the UI closed) which
 * forwards them to the background isolate as `{type: motion}` events; the Dart
 * state machine owns the stop timeout.
 *
 * Needs the ACTIVITY_RECOGNITION runtime permission on Android 10+ and Google
 * Play services; without either it simply does not register (IMU still works).
 */
internal object ActivityMonitor {
    private const val REQUEST_CODE = 4243
    private const val ACTION = "com.abedputra.flutter_get_background_loc.ACTIVITY_TRANSITION"

    @Volatile var registered = false; private set
    @Volatile var lastEventElapsed = 0L; private set
    @Volatile var registeredAtElapsed = 0L; private set
    @Volatile var reRegistrations = 0; private set

    fun hasPermission(ctx: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.Q ||
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.ACTIVITY_RECOGNITION) == PackageManager.PERMISSION_GRANTED

    private fun pendingIntent(ctx: Context): PendingIntent {
        // Explicit component + FLAG_MUTABLE: Play services adds the result extras.
        val i = Intent(ctx, ActivityTransitionReceiver::class.java).setAction(ACTION)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
        return PendingIntent.getBroadcast(ctx, REQUEST_CODE, i, flags)
    }

    private fun request(): ActivityTransitionRequest {
        val activities = listOf(
            DetectedActivity.STILL, DetectedActivity.WALKING, DetectedActivity.RUNNING,
            DetectedActivity.ON_BICYCLE, DetectedActivity.IN_VEHICLE, DetectedActivity.ON_FOOT,
        )
        val list = ArrayList<ActivityTransition>()
        for (a in activities) {
            for (t in listOf(ActivityTransition.ACTIVITY_TRANSITION_ENTER, ActivityTransition.ACTIVITY_TRANSITION_EXIT)) {
                list.add(ActivityTransition.Builder().setActivityType(a).setActivityTransition(t).build())
            }
        }
        return ActivityTransitionRequest(list)
    }

    /** Registers (or re-registers) the transition updates. Returns false when impossible. */
    @SuppressLint("MissingPermission")
    fun register(ctx: Context): Boolean {
        if (!hasPermission(ctx)) {
            EventBus.status("activityRecognitionDenied", "ACTIVITY_RECOGNITION not granted; IMU-only motion detection")
            return false
        }
        return try {
            val client = ActivityRecognition.getClient(ctx)
            client.requestActivityTransitionUpdates(request(), pendingIntent(ctx))
                .addOnSuccessListener { registered = true }
                .addOnFailureListener { e ->
                    registered = false
                    EventBus.error("activityRecognitionFailed", e.message)
                }
            registeredAtElapsed = SystemClock.elapsedRealtime()
            true
        } catch (e: Throwable) {
            EventBus.error("activityRecognitionFailed", e.message)
            false
        }
    }

    @SuppressLint("MissingPermission")
    fun unregister(ctx: Context) {
        if (!registered && registeredAtElapsed == 0L) return
        runCatching { ActivityRecognition.getClient(ctx).removeActivityTransitionUpdates(pendingIntent(ctx)) }
        registered = false
        registeredAtElapsed = 0L
    }

    /** Watchdog: silent for [silentMs] (since the last event or registration) -> re-register. */
    fun watchdog(ctx: Context, silentMs: Long) {
        if (registeredAtElapsed == 0L) return
        val now = SystemClock.elapsedRealtime()
        val ref = maxOf(lastEventElapsed, registeredAtElapsed)
        if (now - ref > silentMs) {
            reRegistrations++
            EventBus.status("activityWatchdogRestart", "No activity transition for ${(now - ref) / 1000}s, re-registering")
            runCatching { ActivityRecognition.getClient(ctx).removeActivityTransitionUpdates(pendingIntent(ctx)) }
            register(ctx)
        }
    }

    internal fun noteEvent() {
        lastEventElapsed = SystemClock.elapsedRealtime()
    }

    fun name(type: Int): String = when (type) {
        DetectedActivity.STILL -> "still"
        DetectedActivity.WALKING -> "walking"
        DetectedActivity.RUNNING -> "running"
        DetectedActivity.ON_BICYCLE -> "bicycle"
        DetectedActivity.IN_VEHICLE -> "vehicle"
        DetectedActivity.ON_FOOT -> "onFoot"
        else -> "unknown"
    }
}

/** Receives Activity Transition API results (also when the app UI is gone). */
class ActivityTransitionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!ActivityTransitionResult.hasResult(intent)) return
        val result = ActivityTransitionResult.extractResult(intent) ?: return
        ActivityMonitor.noteEvent()
        val nowWall = System.currentTimeMillis()
        val nowElapsed = SystemClock.elapsedRealtime()
        for (e in result.transitionEvents) {
            val ageMs = nowElapsed - e.elapsedRealTimeNanos / 1_000_000
            EventBus.toBackground(
                mapOf(
                    "type" to "motion",
                    "activity" to ActivityMonitor.name(e.activityType),
                    "transition" to if (e.transitionType == ActivityTransition.ACTIVITY_TRANSITION_ENTER) "enter" else "exit",
                    "timestamp" to (nowWall - ageMs.coerceAtLeast(0)),
                ),
            )
        }
    }
}
