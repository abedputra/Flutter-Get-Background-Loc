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
import android.util.Log
import androidx.core.content.ContextCompat
import com.google.android.gms.location.ActivityRecognition
import com.google.android.gms.location.ActivityRecognitionResult
import com.google.android.gms.location.ActivityTransition
import com.google.android.gms.location.ActivityTransitionRequest
import com.google.android.gms.location.ActivityTransitionResult
import com.google.android.gms.location.DetectedActivity

/**
 * Activity Recognition: the *Transition* API plus periodic *activity updates*.
 *
 * Transitions alone never fire if the device is already still when tracking starts
 * and stays still — that was why `activity` stayed null on a static indoor run and
 * the watchdog kept re-registering. Updates deliver the current detected activity
 * (with confidence) even when nothing changes, so Dart can see `still` and so the
 * watchdog is not fooled by a silent Transition API.
 *
 * Needs the ACTIVITY_RECOGNITION runtime permission on Android 10+ and Google
 * Play services; without either it simply does not register (IMU still works).
 *
 * PendingIntents use an explicit component and FLAG_MUTABLE (Play services writes
 * the result extras). The receivers are not exported; delivery is explicit.
 */
internal object ActivityMonitor {
    private const val TAG = "FgblActivity"
    private const val TRANSITION_REQUEST_CODE = 4243
    private const val UPDATES_REQUEST_CODE = 4244
    private const val TRANSITION_ACTION = "com.abedputra.flutter_get_background_loc.ACTIVITY_TRANSITION"
    private const val UPDATES_ACTION = "com.abedputra.flutter_get_background_loc.ACTIVITY_UPDATES"

    @Volatile var registered = false; private set
    @Volatile var lastEventElapsed = 0L; private set
    @Volatile var registeredAtElapsed = 0L; private set
    @Volatile var reRegistrations = 0; private set
    @Volatile var lastIntervalMs = 10_000L; private set

    fun hasPermission(ctx: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.Q ||
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.ACTIVITY_RECOGNITION) == PackageManager.PERMISSION_GRANTED

    private fun flags(): Int {
        var f = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) f = f or PendingIntent.FLAG_MUTABLE
        return f
    }

    private fun transitionIntent(ctx: Context): PendingIntent {
        val i = Intent(ctx, ActivityTransitionReceiver::class.java).setAction(TRANSITION_ACTION)
        return PendingIntent.getBroadcast(ctx, TRANSITION_REQUEST_CODE, i, flags())
    }

    private fun updatesIntent(ctx: Context): PendingIntent {
        val i = Intent(ctx, ActivityUpdatesReceiver::class.java).setAction(UPDATES_ACTION)
        return PendingIntent.getBroadcast(ctx, UPDATES_REQUEST_CODE, i, flags())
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

    private fun postStatus(permitted: Boolean, registered: Boolean, failed: Boolean, message: String?) {
        EventBus.toBackground(
            mapOf(
                "type" to "activityStatus",
                "permitted" to permitted,
                "registered" to registered,
                "failed" to failed,
                "timestamp" to System.currentTimeMillis(),
                "message" to message,
            ),
        )
    }

    /** Registers (or re-registers) transition and activity updates. Returns false when impossible. */
    @SuppressLint("MissingPermission")
    fun register(ctx: Context, intervalMs: Long = 10_000L): Boolean {
        lastIntervalMs = intervalMs
        if (!hasPermission(ctx)) {
            Log.w(TAG, "ACTIVITY_RECOGNITION not granted (sdk=${Build.VERSION.SDK_INT}); IMU-only motion")
            EventBus.status("activityRecognitionDenied", "ACTIVITY_RECOGNITION not granted; IMU-only motion detection")
            postStatus(permitted = false, registered = false, failed = false, message = "permission denied")
            return false
        }
        return try {
            val client = ActivityRecognition.getClient(ctx)
            val appCtx = ctx.applicationContext
            client.requestActivityTransitionUpdates(request(), transitionIntent(appCtx))
                .addOnSuccessListener {
                    Log.i(TAG, "Transition API registered (sdk=${Build.VERSION.SDK_INT}, flags=${flags()})")
                    EventBus.status("activityRecognitionRegistered", "Transition API registered")
                }
                .addOnFailureListener { e ->
                    registered = false
                    Log.e(TAG, "Transition API registration failed: ${e.message}", e)
                    EventBus.error("activityRecognitionFailed", e.message)
                    postStatus(permitted = true, registered = false, failed = true, message = e.message)
                }
            if (intervalMs > 0) {
                val interval = intervalMs.coerceAtLeast(3_000L)
                client.requestActivityUpdates(interval, updatesIntent(appCtx))
                    .addOnSuccessListener {
                        registered = true
                        Log.i(TAG, "Activity updates registered every ${interval}ms")
                        EventBus.status("activityUpdatesRegistered", "Activity updates registered every ${interval}ms")
                        postStatus(permitted = true, registered = true, failed = false, message = "updates registered")
                    }
                    .addOnFailureListener { e ->
                        Log.e(TAG, "Activity updates registration failed: ${e.message}", e)
                        EventBus.error("activityUpdatesFailed", e.message)
                        // Transitions may still work; do not mark the whole source as failed
                        // unless neither path is registered.
                        if (!registered) {
                            postStatus(permitted = true, registered = false, failed = true, message = e.message)
                        }
                    }
            } else {
                registered = true
                postStatus(permitted = true, registered = true, failed = false, message = "transitions only")
            }
            registeredAtElapsed = SystemClock.elapsedRealtime()
            true
        } catch (e: Throwable) {
            Log.e(TAG, "Activity recognition registration crashed: ${e.message}", e)
            EventBus.error("activityRecognitionFailed", e.message)
            postStatus(permitted = true, registered = false, failed = true, message = e.message)
            false
        }
    }

    @SuppressLint("MissingPermission")
    fun unregister(ctx: Context) {
        if (!registered && registeredAtElapsed == 0L) return
        val appCtx = ctx.applicationContext
        runCatching { ActivityRecognition.getClient(ctx).removeActivityTransitionUpdates(transitionIntent(appCtx)) }
        runCatching { ActivityRecognition.getClient(ctx).removeActivityUpdates(updatesIntent(appCtx)) }
        registered = false
        registeredAtElapsed = 0L
    }

    /** Watchdog: silent for [silentMs] (since the last event or registration) -> re-register. */
    fun watchdog(ctx: Context, silentMs: Long, backoff: Boolean = true, maxSilentMs: Long = 900_000L) {
        if (registeredAtElapsed == 0L) return
        val now = SystemClock.elapsedRealtime()
        val ref = maxOf(lastEventElapsed, registeredAtElapsed)
        val shift = if (backoff) reRegistrations.coerceAtMost(8) else 0
        var threshold = silentMs
        repeat(shift) { threshold = (threshold * 2).coerceAtMost(maxSilentMs.coerceAtLeast(silentMs)) }
        if (now - ref > threshold) {
            reRegistrations++
            val msg = "No activity event for ${(now - ref) / 1000}s, re-registering (n=$reRegistrations, threshold=${threshold / 1000}s)"
            Log.w(TAG, msg)
            EventBus.status("activityWatchdogRestart", msg)
            val appCtx = ctx.applicationContext
            runCatching { ActivityRecognition.getClient(ctx).removeActivityTransitionUpdates(transitionIntent(appCtx)) }
            runCatching { ActivityRecognition.getClient(ctx).removeActivityUpdates(updatesIntent(appCtx)) }
            register(ctx, lastIntervalMs)
        }
    }

    internal fun noteEvent() {
        lastEventElapsed = SystemClock.elapsedRealtime()
        reRegistrations = 0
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
        if (!ActivityTransitionResult.hasResult(intent)) {
            Log.d("FgblActivity", "Transition receiver: no result (action=${intent.action})")
            return
        }
        val result = ActivityTransitionResult.extractResult(intent) ?: return
        ActivityMonitor.noteEvent()
        val nowWall = System.currentTimeMillis()
        val nowElapsed = SystemClock.elapsedRealtime()
        for (e in result.transitionEvents) {
            val ageMs = nowElapsed - e.elapsedRealTimeNanos / 1_000_000
            val activity = ActivityMonitor.name(e.activityType)
            val transition = if (e.transitionType == ActivityTransition.ACTIVITY_TRANSITION_ENTER) "enter" else "exit"
            Log.i("FgblActivity", "transition $activity $transition age=${ageMs}ms")
            EventBus.toBackground(
                mapOf(
                    "type" to "motion",
                    "activity" to activity,
                    "transition" to transition,
                    "source" to "transition",
                    "timestamp" to (nowWall - ageMs.coerceAtLeast(0)),
                ),
            )
        }
    }
}

/** Receives periodic Activity Recognition updates (current activity + confidence). */
class ActivityUpdatesReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!ActivityRecognitionResult.hasResult(intent)) {
            Log.d("FgblActivity", "Updates receiver: no result (action=${intent.action})")
            return
        }
        val result = ActivityRecognitionResult.extractResult(intent) ?: return
        ActivityMonitor.noteEvent()
        val prob = result.mostProbableActivity ?: return
        val activity = ActivityMonitor.name(prob.type)
        Log.i("FgblActivity", "update $activity confidence=${prob.confidence}")
        EventBus.toBackground(
            mapOf(
                "type" to "motion",
                "activity" to activity,
                "transition" to "enter",
                "source" to "updates",
                "confidence" to prob.confidence,
                "timestamp" to result.time,
            ),
        )
    }
}
