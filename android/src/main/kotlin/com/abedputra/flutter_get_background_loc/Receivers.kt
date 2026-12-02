package com.abedputra.flutter_get_background_loc

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.SystemClock
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

private const val TAG = "FlutterGetBackgroundLoc"

/**
 * Restarts the foreground service after the task was removed / the process was
 * killed. Android 12+ restrictions:
 *  - exact alarms need SCHEDULE_EXACT_ALARM (user-grantable, denied by default
 *    on 13+) - `setAlarmClock` is used when allowed (exempt from Doze and gives
 *    the receiver a short window to start a foreground service);
 *  - a foreground service of type `location` can only be started from the
 *    background with ACCESS_BACKGROUND_LOCATION;
 *  - without exact alarms we only schedule when the app is exempt from battery
 *    optimisation, otherwise the restart is *blocked*: status `restartBlocked`
 *    plus a tap-to-resume notification (a notification tap may start the FGS).
 */
internal object RestartScheduler {
    private const val RC_ALARM = 4242
    private const val RC_KEEPALIVE = 4243
    private const val RC_RESUME = 4244
    private const val RESUME_NOTIFICATION_ID = 47_812
    private const val RESUME_CHANNEL = "flutter_get_background_loc_resume"

    fun canScheduleExactAlarms(ctx: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        val am = ctx.getSystemService(AlarmManager::class.java) ?: return false
        return am.canScheduleExactAlarms()
    }

    fun hasBackgroundLocation(ctx: Context): Boolean {
        val fine = ContextCompat.checkSelfPermission(ctx, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val coarse = ContextCompat.checkSelfPermission(ctx, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (!fine && !coarse) return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return true
        return ContextCompat.checkSelfPermission(ctx, Manifest.permission.ACCESS_BACKGROUND_LOCATION) == PackageManager.PERMISSION_GRANTED
    }

    /** null = restart allowed, otherwise why it is blocked. */
    fun blockReason(ctx: Context): String? {
        if (!hasBackgroundLocation(ctx)) return "ACCESS_BACKGROUND_LOCATION not granted"
        if (!canScheduleExactAlarms(ctx) && !OemHelper.isBatteryOptimizationIgnored(ctx)) {
            return "exact alarms not allowed and battery optimisation is on"
        }
        return null
    }

    fun schedule(ctx: Context, delayMs: Long): Boolean {
        val cfg = ConfigStore.load(ctx)
        blockReason(ctx)?.let {
            blocked(ctx, it)
            return false
        }
        val am = ctx.getSystemService(AlarmManager::class.java) ?: return false
        val pi = PendingIntent.getBroadcast(
            ctx, RC_ALARM, Intent(ctx, RestartReceiver::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return try {
            if (canScheduleExactAlarms(ctx)) {
                if (cfg.restart.useAlarmClock) {
                    val show = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)?.let {
                        PendingIntent.getActivity(ctx, RC_ALARM + 1, it, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
                    } ?: pi
                    am.setAlarmClock(AlarmManager.AlarmClockInfo(System.currentTimeMillis() + delayMs, show), pi)
                } else {
                    am.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, SystemClock.elapsedRealtime() + delayMs, pi)
                }
            } else {
                am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, SystemClock.elapsedRealtime() + delayMs, pi)
            }
            true
        } catch (e: SecurityException) {
            // Exact-alarm permission revoked between the check and the call.
            blocked(ctx, "SecurityException: ${e.message}")
            false
        } catch (e: Exception) {
            Log.w(TAG, "Cannot schedule restart: ${e.message}")
            false
        }
    }

    /**
     * Keep-alive: (re)arms a restart alarm [ConfigStore.load.restart.keepAliveMs] ahead. The running
     * service calls this periodically, so the alarm only fires if the process was killed hard.
     * Silent when not eligible (no spam while tracking works).
     */
    fun armKeepAlive(ctx: Context) {
        try {
            val ms = ConfigStore.load(ctx).restart.keepAliveMs
            if (ms <= 0) {
                cancelKeepAlive(ctx)
                return
            }
            if (blockReason(ctx) != null) return
            val am = ctx.getSystemService(AlarmManager::class.java) ?: return
            val pi = keepAliveIntent(ctx)
            val at = SystemClock.elapsedRealtime() + ms
            if (canScheduleExactAlarms(ctx)) {
                am.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, pi) // no status-bar icon
            } else {
                am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, pi)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Cannot arm keep-alive: ${e.message}")
        }
    }

    fun cancelKeepAlive(ctx: Context) {
        runCatching { ctx.getSystemService(AlarmManager::class.java)?.cancel(keepAliveIntent(ctx)) }
    }

    private fun keepAliveIntent(ctx: Context) = PendingIntent.getBroadcast(
        ctx, RC_KEEPALIVE, Intent(ctx, RestartReceiver::class.java).setAction("keepalive"),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    fun tryStart(ctx: Context, reason: String): Boolean {
        if (LocationService.isRunning || !ConfigStore.wasRunning(ctx)) return true
        return try {
            val why = LocationService.start(ctx)
            if (why != null) {
                Log.w(TAG, "Restart ($reason) blocked: $why")
                blocked(ctx, why)
                return false
            }
            Log.i(TAG, "Service restarted ($reason)")
            true
        } catch (e: Exception) {
            // ForegroundServiceStartNotAllowedException (Android 12+, an IllegalStateException)
            // or SecurityException (Android 14 FGS type without permission).
            Log.w(TAG, "Restart ($reason) not allowed: ${e.message}")
            blocked(ctx, "${e.javaClass.simpleName}: ${e.message}")
            false
        }
    }

    /** Restart impossible: tell the UI and ask the user to tap a notification. */
    fun blocked(ctx: Context, reason: String) {
        ConfigStore.setRestartBlocked(ctx, reason)
        EventBus.status("restartBlocked", reason)
        val cfg = ConfigStore.load(ctx)
        if (cfg.restart.resumeNotification && ConfigStore.wasRunning(ctx)) postResumeNotification(ctx, cfg)
    }

    fun clearBlocked(ctx: Context) {
        if (ConfigStore.restartBlocked(ctx) == null) return
        ConfigStore.setRestartBlocked(ctx, null)
        runCatching { NotificationManagerCompat.from(ctx).cancel(RESUME_NOTIFICATION_ID) }
    }

    @android.annotation.SuppressLint("MissingPermission")
    private fun postResumeNotification(ctx: Context, cfg: ServiceConfig) {
        try {
            if (!NotificationManagerCompat.from(ctx).areNotificationsEnabled()) return
            val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                nm.createNotificationChannel(
                    NotificationChannel(RESUME_CHANNEL, cfg.restart.resumeChannelName, NotificationManager.IMPORTANCE_DEFAULT),
                )
            }
            val start = Intent(ctx, LocationService::class.java).setAction(LocationService.ACTION_START)
            val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            // A tap on a notification is a user interaction: it may start the foreground service.
            val tap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                PendingIntent.getForegroundService(ctx, RC_RESUME, start, flags)
            } else {
                PendingIntent.getService(ctx, RC_RESUME, start, flags)
            }
            val icon = NotificationSupport.smallIcon(ctx, cfg.notification.iconName)
            val n = NotificationCompat.Builder(ctx, RESUME_CHANNEL)
                .setSmallIcon(icon)
                .setContentTitle(cfg.restart.resumeTitle)
                .setContentText(cfg.restart.resumeText)
                .setAutoCancel(true)
                .setContentIntent(tap)
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .setCategory(NotificationCompat.CATEGORY_STATUS)
                .build()
            nm.notify(RESUME_NOTIFICATION_ID, n)
        } catch (e: Exception) {
            Log.w(TAG, "Cannot post resume notification: ${e.message}")
        }
    }
}

/** Fired by AlarmManager after onTaskRemoved / unexpected onDestroy. */
class RestartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val keepAlive = intent.action == "keepalive"
        val ok = RestartScheduler.tryStart(context, if (keepAlive) "keepalive" else "alarm")
        if (keepAlive && ok && ConfigStore.wasRunning(context)) RestartScheduler.armKeepAlive(context)
    }
}

/** Restarts tracking after reboot / app update when `startOnBoot` is true. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        val accepted = action == Intent.ACTION_BOOT_COMPLETED ||
            action == Intent.ACTION_MY_PACKAGE_REPLACED ||
            action == "android.intent.action.QUICKBOOT_POWERON"
        if (!accepted) return
        if (ConfigStore.load(context).startOnBoot) RestartScheduler.tryStart(context, action)
    }
}

/** Android 14+: the user swiped the foreground-service notification away. */
class NotificationDismissReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        LocationService.onNotificationDismissed()
    }
}

/**
 * Android 12+: the user granted / revoked "Alarms & reminders"
 * (ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED). Granted: clear
 * `restartBlocked` and re-arm the restart alarm (or restart right away when
 * the service should be running). Revoked: report it.
 */
class ExactAlarmPermissionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        if (intent.action != AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED) return
        val allowed = RestartScheduler.canScheduleExactAlarms(context)
        EventBus.status(if (allowed) "exactAlarmGranted" else "exactAlarmRevoked", null)
        if (!allowed) return
        RestartScheduler.clearBlocked(context)
        if (!ConfigStore.wasRunning(context)) return
        if (LocationService.isRunning) {
            // Keep the safety net current (the earlier schedule may have been refused).
            RestartScheduler.schedule(context, 60 * 60 * 1000L)
        } else if (!RestartScheduler.tryStart(context, "exact-alarm-permission")) {
            RestartScheduler.schedule(context, 1_000)
        }
    }
}

/**
 * AlarmManager target for the still/balanced silence probe (0.13.4).
 * Never starts [LocationService] unless tracking should still be running.
 */
class StillProbeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = StillProbeEntry.decide(LocationService.isRunning, ConfigStore.wasRunning(context))
        when (action) {
            StillProbeEntry.Action.RUN_ON_RUNNING_SERVICE -> {
                // Already a foreground service: a plain start is enough.
                runCatching {
                    context.startService(
                        Intent(context, LocationService::class.java)
                            .setAction(LocationService.ACTION_STILL_PROBE),
                    )
                }.onFailure { Log.w(TAG, "still probe deliver failed: ${it.message}") }
            }
            StillProbeEntry.Action.RESTART_FOREGROUND_AND_PROBE -> {
                // Process died: LocationService.start uses startForegroundService and
                // onStartCommand promotes to the foreground before the probe runs.
                val reason = LocationService.start(context, LocationService.ACTION_STILL_PROBE)
                if (reason != null) Log.w(TAG, "still probe restart blocked: $reason")
            }
            StillProbeEntry.Action.IGNORE -> Unit
        }
    }
}
