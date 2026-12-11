package com.abedputra.flutter_get_background_loc

import android.Manifest
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.Granularity
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import android.util.Log

/**
 * Persistent foreground service (type = location). Native side is ONLY the
 * location source: it collects RAW fixes (+ GNSS metrics, IMU window, OS mock
 * flags) and streams them to the headless background Dart isolate it hosts
 * ([BackgroundEngine]). Filtering and uploading live exclusively in Dart.
 *
 * Survival strategy: startForeground + persistent notification, partial
 * WakeLock, START_STICKY, stopWithTask=false, AlarmManager restart on
 * onTaskRemoved/onDestroy, optional restart on boot, and a watchdog that
 * re-registers the provider if no fix arrives for a while.
 */
class LocationService : Service() {

    companion object {
        const val ACTION_START = "com.abedputra.flutter_get_background_loc.START"
        const val ACTION_STOP = "com.abedputra.flutter_get_background_loc.STOP"
        const val ACTION_UPDATE = "com.abedputra.flutter_get_background_loc.UPDATE"

        /** Fired by AlarmManager when the still/balanced silence probe is due. */
        const val ACTION_STILL_PROBE = "com.abedputra.flutter_get_background_loc.STILL_PROBE"
        private const val RC_STILL_PROBE = 4245
        private const val NOTIFICATION_ID = 47_811

        @Volatile var isRunning = false; private set
        @Volatile var startedAt = 0L; private set
        @Volatile var lastFixAt = 0L; private set
        @Volatile var fixCount = 0L; private set
        @Volatile internal var lastFix: FixData? = null; private set
        @Volatile var activeProvider: String? = null; private set
        @Volatile var wakeLockHeld = false; private set
        @Volatile var imuActive = false; private set
        @Volatile internal var gnss: GnssMonitor? = null; private set
        @Volatile private var instance: LocationService? = null
        @Volatile var baroActive = false; private set

        /**
         * Switches fused priority (balanced while STILL, high otherwise). Called
         * from the background isolate. Returns false when not applicable.
         */
        fun setPriority(
            balanced: Boolean,
            intervalMs: Long,
            minDistanceMeters: Float,
            probeBackoffActive: Boolean? = null,
            probeIntervalMs: Long? = null,
            afterVehicle: Boolean? = null,
        ): Boolean {
            val svc = instance ?: return false
            val h = svc.handler ?: return false
            h.post {
                if (probeBackoffActive != null || probeIntervalMs != null) {
                    svc.setProbeBackoff(probeBackoffActive, probeIntervalMs)
                }
                val modeChanged = afterVehicle != null && svc.setAfterVehicleWindow(afterVehicle)
                val reRegistered = svc.applyPriority(balanced, intervalMs, minDistanceMeters)
                if (modeChanged && !reRegistered) svc.onAfterVehicleWindowChanged()
            }
            return true
        }

        /**
         * Applies the freshly saved config to the running tracking **in place** (tracking presets): the
         * fused request is replaced under the same callback (no gap), the GNSS measurement listener is
         * switched, GNSS status / IMU are started or stopped, and the background isolate is told. The
         * service, its process, the notification and the background isolate are not restarted.
         * Returns false when the service is not running (the caller then falls back to an update).
         */
        fun applyConfigLive(): Boolean {
            val svc = instance ?: return false
            val h = svc.handler ?: return false
            h.post { svc.reconfigureLive() }
            return true
        }

        /** Delivers fixes the OS is still batching (FusedLocationProviderClient.flushLocations). */
        fun flush(): Boolean {
            val svc = instance ?: return false
            val h = svc.handler ?: return false
            h.post { svc.flushFused() }
            return true
        }

        @Volatile internal var overrideTitle: String? = null
        @Volatile internal var overrideText: String? = null
        private val reportedMissingIcons = java.util.Collections.synchronizedSet(mutableSetOf<String>())

        /** Re-post the notification from the stored settings (no tracking restart). */
        fun refreshNotification() {
            val svc = instance ?: return
            val h = svc.handler ?: return
            h.post { svc.reloadNotification() }
        }

        /** Runtime title/text override (`clear` returns to the configured text). */
        fun setNotificationText(title: String?, text: String?, clear: Boolean) {
            overrideTitle = if (clear) null else title
            overrideText = if (clear) null else text
            refreshNotification()
        }

        /** The user dismissed the (Android 14+) foreground notification. */
        fun onNotificationDismissed() {
            val svc = instance ?: return
            val h = svc.handler ?: return
            h.post { svc.repostNotification() }
        }

        @Volatile var locationEnabled = true; private set
        @Volatile var balancedActive = false; private set

        /** Is the app (process) visible to the user right now? */
        private fun appInForeground(ctx: Context): Boolean {
            return try {
                val info = android.app.ActivityManager.RunningAppProcessInfo()
                android.app.ActivityManager.getMyMemoryState(info)
                info.importance <= android.app.ActivityManager.RunningAppProcessInfo.IMPORTANCE_VISIBLE
            } catch (_: Exception) {
                true // unknown: let Android decide (the exceptions are caught in start())
            }
        }

        /**
         * Why the service cannot be started right now (null = ok).
         *  - no location permission: Android 14 throws SecurityException for a
         *    `location` foreground service;
         *  - from the background (Android 12+) the same eligibility rules as the
         *    restart scheduler apply: ACCESS_BACKGROUND_LOCATION and (exact alarms
         *    or battery-optimisation exemption).
         */
        fun startBlockReason(ctx: Context): String? {
            val fine = ContextCompat.checkSelfPermission(ctx, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
            val coarse = ContextCompat.checkSelfPermission(ctx, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
            if (!fine && !coarse) return "ACCESS_FINE_LOCATION / ACCESS_COARSE_LOCATION not granted"
            if (isRunning || appInForeground(ctx)) return null
            return RestartScheduler.blockReason(ctx)?.let { "started from background: $it" }
        }

        /**
         * Starts (or updates) the foreground service. Returns null when started,
         * otherwise the reason it was NOT started (also reported as an `error`
         * event: `startBlocked` / `startForegroundFailed`).
         */
        fun start(ctx: Context, action: String = ACTION_START): String? {
            startBlockReason(ctx)?.let {
                EventBus.error("startBlocked", it)
                EventBus.status("startBlocked", it)
                return it
            }
            return try {
                val i = Intent(ctx, LocationService::class.java).setAction(action)
                ContextCompat.startForegroundService(ctx, i)
                null
            } catch (e: Exception) {
                // ForegroundServiceStartNotAllowedException (an IllegalStateException, Android 12+),
                // SecurityException (Android 14 missing FGS-type permission), ...
                val reason = "${e.javaClass.simpleName}: ${e.message}"
                EventBus.error("startForegroundFailed", reason)
                reason
            }
        }

        fun stop(ctx: Context) {
            ConfigStore.setWasRunning(ctx, false)
            RestartScheduler.cancelKeepAlive(ctx)
            ctx.stopService(Intent(ctx, LocationService::class.java))
        }
    }

    private lateinit var config: ServiceConfig
    private lateinit var locationManager: LocationManager
    private var thread: HandlerThread? = null
    private var handler: Handler? = null
    private var fused: FusedLocationProviderClient? = null
    private var fusedCallback: LocationCallback? = null
    private var gpsListener: LocationListener? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var imu: ImuMonitor? = null
    private var baro: BaroMonitor? = null
    private var balancedPriority = false
    /** Balanced-power request: still / anchored low power, or the `balanced` base priority (power saver). */
    /** A high-accuracy probe is temporarily overriding the balanced (low-power) request. */
    private var probing = false
    @Volatile private var probeBackoffActive = false
    @Volatile private var currentProbeIntervalMs = 0L
    /** Probe interval requested by Dart while back-off is off (after-vehicle cap); 0 = config. */
    @Volatile private var probeOverrideMs = 0L
    private var sigMotion: SignificantMotionWake? = null
    /** What started the current / next probe: `timer`, `alarm` or `significantMotion` (lowPowerFix status). */
    private var probeTrigger = "timer"
    private var probeFixReported = false
    private var lastLowPowerFixElapsed = 0L
    private var lastSigMotionProbeAt = 0L
    /** Balanced request actually registered right now (false during a probe). */
    private val lowPowerNow get() = balancedPriority && !probing
    /** Dart: low power inside the after-vehicle window ([Config.stillProbeAfterVehicleMode] applies). */
    @Volatile private var afterVehicleWindow = false
    /**
     * `periodicRequest` mode is active: the low-power request is a high-accuracy fused request at
     * the probe interval, so Play services (not this app's alarms, which Doze defers and MIUI
     * aligns to a 5-minute grid) schedules the GNSS fixes. Fused provider only.
     */
    private val periodicAfterVehicle get() = lowPowerNow && afterVehicleWindow && activeProvider == "fused" &&
        config.stillProbeAfterVehicleMode == "periodicRequest" && effectiveProbeIntervalMs() > 0
    private val useBalanced get() = (lowPowerNow && !periodicAfterVehicle) || config.priority == "balanced"
    private fun measurementsWanted(balanced: Boolean) = config.enableGnssMeasurements && (!balanced || config.fullTrackingWhileStill)
    private var balancedIntervalMs = 30_000L
    private var balancedMinDistance = 20f
    private var dispatchLock: PowerManager.WakeLock? = null
    private var firstFixPending = false
    private var providerReceiver: BroadcastReceiver? = null
    private var lastNotificationUpdate = 0L
    private var userStopped = false

    /**
     * Low-power silence probe. Some fused providers deliver nothing at balanced priority while
     * the device moves (seen in a field drive: 17 min without a fix). Without fixes there is no
     * motion evidence to leave low power, so after [Config.stillProbeIntervalMs] of silence we
     * register a high-accuracy request for [Config.stillProbeDurationMs]. The fixes reach Dart,
     * which either asks for high priority (moved) or lets the probe end (still parked).
     */
    private val silenceProbe = object : Runnable {
        override fun run() {
            val h = handler ?: return
            val every = effectiveProbeIntervalMs()
            if (!isRunning || !balancedPriority || probing || every <= 0 || !locationEnabled) return
            val wait = silenceWaitMs(every)
            val since = SystemClock.elapsedRealtime() - lastFixElapsed
            if (since < wait) {
                // A fix came in recently: re-post the timer AND re-arm the alarm (the fix cancelled
                // it), otherwise a dozing CPU never runs the next probe (8 Dec 2026 field test).
                h.postDelayed(this, wait - since)
                armProbeAlarm(wait - since)
                return
            }
            startProbe("No fix for ${since / 1000}s in low power", every)
        }
    }

    /** `periodicRequest` window with a working backup alarm (exact-alarm permission granted). */
    private fun periodicBackupAlarm(): String? {
        if (!periodicAfterVehicle) return null
        val mode = config.stillProbeAfterVehicleBackupAlarm
        if (mode == "off") return null
        return if (RestartScheduler.canScheduleExactAlarms(this)) mode else null
    }

    /** Human-readable backup mechanism for the `stillProbeMode` status. */
    private fun backupDescription(): String {
        if (!periodicAfterVehicle) return "n/a"
        val mode = config.stillProbeAfterVehicleBackupAlarm
        if (mode == "off") return "off"
        return if (RestartScheduler.canScheduleExactAlarms(this)) mode else "inexact (no exact-alarm permission)"
    }

    private fun startProbe(reason: String, every: Long) {
        val h = handler ?: return
        probing = true
        probeFixReported = false
        reRegisterRequest()
        val next = nextProbeIntervalLocked()
        EventBus.status("stillProbe", "$reason, high-accuracy probe for ${config.stillProbeDurationMs / 1000}s (intervalMs=$every, nextIntervalMs=$next)")
        h.postDelayed(probeEnd, config.stillProbeDurationMs)
    }

    /** Arms the significant-motion wake while the balanced request is active, disarms it otherwise. */
    private fun updateSignificantMotion() {
        val want = isRunning && balancedPriority && config.stillProbeSignificantMotionWake &&
            config.stillProbeIntervalMs > 0
        if (!want) {
            sigMotion?.disarm()
            return
        }
        val wake = sigMotion ?: SignificantMotionWake(this) {
            handler?.post { onSignificantMotion() }
        }.also { sigMotion = it }
        if (wake.available) wake.arm()
    }

    private fun onSignificantMotion() {
        if (!isRunning || !balancedPriority) return
        val now = SystemClock.elapsedRealtime()
        if (!probing && locationEnabled && now - lastSigMotionProbeAt >= config.stillProbeSignificantMotionMinGapMs) {
            lastSigMotionProbeAt = now
            handler?.removeCallbacks(silenceProbe)
            probeTrigger = "significantMotion"
            startProbe("Significant motion in low power", effectiveProbeIntervalMs())
        }
        updateSignificantMotion() // one-shot sensor: re-arm
    }

    private val probeEnd = Runnable {
        if (!probing) return@Runnable
        probing = false
        probeTrigger = "timer"
        // Dart did not ask for high priority during the probe: go back to the balanced request.
        if (balancedPriority && isRunning) {
            reRegisterRequest()
            scheduleSilenceProbe()
        }
    }

    /**
     * Silence before a probe starts. In `periodicRequest` mode the fused request already asks for
     * a fix every [every] ms, so the alarm probe is a backup: at interval + grace when an exact
     * backup alarm can be armed ([Config.stillProbeAfterVehicleBackupAlarm]; Play services stopped
     * delivering after 15-25 min of screen-off on 9 Dec 2026), else at twice the interval.
     */
    private fun silenceWaitMs(every: Long): Long = when {
        !periodicAfterVehicle -> every
        periodicBackupAlarm() != null -> every + config.stillProbeAfterVehicleBackupGraceMs
        else -> every * 2
    }

    /** Stores the Dart after-vehicle flag; true when it changed. */
    private fun setAfterVehicleWindow(active: Boolean): Boolean {
        if (afterVehicleWindow == active) return false
        afterVehicleWindow = active
        return true
    }

    /** The after-vehicle flag changed while the priority stayed the same. */
    private fun onAfterVehicleWindowChanged() {
        if (!isRunning || !balancedPriority) return
        val mode = config.stillProbeAfterVehicleMode
        if (!probing && mode == "periodicRequest") reRegisterRequest()
        if (!probing) scheduleSilenceProbe()
        EventBus.status(
            "stillProbeMode",
            if (afterVehicleWindow) "afterVehicle:$mode (periodic=${periodicAfterVehicle}, backup=${backupDescription()})" else "default",
        )
    }

    /** A fix arrived: in low power, push the probe alarm out instead of dropping it. */
    private fun rearmProbeAlarmAfterFix() {
        val every = effectiveProbeIntervalMs()
        if (isRunning && balancedPriority && !probing && every > 0 && locationEnabled) {
            armProbeAlarm(silenceWaitMs(every))
        } else {
            cancelProbeAlarm()
        }
    }

    private fun effectiveProbeIntervalMs(): Long {
        if (config.stillProbeIntervalMs <= 0) return 0L
        if (currentProbeIntervalMs <= 0) currentProbeIntervalMs = config.stillProbeIntervalMs
        return currentProbeIntervalMs
    }

    private fun nextProbeIntervalLocked(): Long {
        val base = config.stillProbeIntervalMs
        if (base <= 0) return 0L
        if (!config.stillProbeBackoffEnabled || !probeBackoffActive) {
            currentProbeIntervalMs = if (probeOverrideMs > 0) probeOverrideMs else base
            return currentProbeIntervalMs
        }
        val start = if (currentProbeIntervalMs > 0) currentProbeIntervalMs else base
        val doubled = start * 2
        val cap = maxOf(base, config.stillProbeMaxIntervalMs)
        currentProbeIntervalMs = doubled.coerceAtMost(cap).coerceAtLeast(base)
        return currentProbeIntervalMs
    }

    private fun setProbeBackoff(active: Boolean?, intervalMs: Long?) {
        if (active != null) {
            if (probeBackoffActive && !active) {
                currentProbeIntervalMs = config.stillProbeIntervalMs
            }
            probeBackoffActive = active
        }
        if (intervalMs != null && intervalMs >= 0) {
            currentProbeIntervalMs = if (intervalMs == 0L) config.stillProbeIntervalMs else intervalMs
        }
        if (!probeBackoffActive) {
            // Dart may cap the interval below the configured one (after-vehicle window).
            val base = config.stillProbeIntervalMs
            probeOverrideMs = if (intervalMs != null && intervalMs > 0 && intervalMs < base) {
                intervalMs.coerceAtLeast(10_000)
            } else {
                0L
            }
            currentProbeIntervalMs = if (probeOverrideMs > 0) probeOverrideMs else base
        } else {
            probeOverrideMs = 0L
        }
    }

    private fun scheduleSilenceProbe() {
        val h = handler ?: return
        h.removeCallbacks(silenceProbe)
        val every = effectiveProbeIntervalMs()
        if (balancedPriority && every <= 0) return
        val wait = silenceWaitMs(every)
        // Handler: fires on time while the CPU is awake (no alarm wake-up cost).
        h.postDelayed(silenceProbe, wait)
        // AlarmManager: postDelayed is deferred while the device dozes. A field run
        // (2026-11-30, 4.6 h parked indoors) showed probes firing after 875/733/546 s
        // and one 50-minute gap with a 120 s interval. setAndAllowWhileIdle wakes the
        // CPU so the probe actually runs; it is cancelled as soon as a fix arrives.
        armProbeAlarm(wait)
        updateSignificantMotion()
    }

    private fun armProbeAlarm(delayMs: Long) {
        val am = getSystemService(AlarmManager::class.java) ?: return
        val at = SystemClock.elapsedRealtime() + delayMs
        // Drop any 0.13.3 service-targeted alarm so a stale getService PI cannot
        // start this service cold after an upgrade.
        runCatching { am.cancel(probeServiceAlarmIntent()) }
        val pi = probeBroadcastAlarmIntent()
        val canExact = RestartScheduler.canScheduleExactAlarms(this)
        val backup = periodicBackupAlarm()
        if (canExact && ((afterVehicleWindow && config.stillProbeAfterVehicleMode == "alarmClock") || backup == "alarmClock")) {
            // setAlarmClock is never deferred by Doze nor batched by ROM alarm alignment (MIUI put
            // the exact allow-while-idle probe on a 5-minute grid on 8 Dec 2026). Android shows
            // the next-alarm indicator while it is set.
            val ok = runCatching {
                am.setAlarmClock(AlarmManager.AlarmClockInfo(System.currentTimeMillis() + delayMs, null), pi)
            }.isSuccess
            if (ok) return
        }
        val useExact = (config.stillProbeUseExactAlarm || backup == "exact") && canExact
        runCatching {
            if (useExact) {
                am.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, pi)
            } else {
                am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, pi)
            }
        }.onFailure { first ->
            if (useExact) {
                // Exact alarm denied at runtime: fall back to the inexact Doze-safe API.
                runCatching {
                    am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, pi)
                }.onFailure { Log.w("FgblProbe", "cannot arm still probe: ${it.message}") }
            } else {
                Log.w("FgblProbe", "cannot arm still probe: ${first.message}")
            }
        }
    }

    private fun cancelProbeAlarm() {
        val am = getSystemService(AlarmManager::class.java) ?: return
        runCatching { am.cancel(probeBroadcastAlarmIntent()) }
        runCatching { am.cancel(probeServiceAlarmIntent()) }
    }

    /** 0.13.4+: AlarmManager delivers to [StillProbeReceiver], not this service. */
    private fun probeBroadcastAlarmIntent(): PendingIntent = PendingIntent.getBroadcast(
        this,
        RC_STILL_PROBE,
        Intent(this, StillProbeReceiver::class.java).setAction(ACTION_STILL_PROBE),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    /** 0.13.3 used getService; kept so [cancelProbeAlarm] can drop a leftover alarm. */
    private fun probeServiceAlarmIntent(): PendingIntent = PendingIntent.getService(
        this,
        RC_STILL_PROBE,
        Intent(this, LocationService::class.java).setAction(ACTION_STILL_PROBE),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun cancelSilenceProbe() {
        handler?.removeCallbacks(silenceProbe)
        handler?.removeCallbacks(probeEnd)
        cancelProbeAlarm()
        probing = false
        probeTrigger = "timer"
    }

    /// Runs the silence probe now (the alarm fired while the CPU was asleep).
    private fun runSilenceProbeNow() {
        val h = handler ?: return
        h.removeCallbacks(silenceProbe)
        if (!isRunning || !balancedPriority || probing || !locationEnabled) return
        if (effectiveProbeIntervalMs() <= 0) return
        probeTrigger = "alarm"
        try {
            silenceProbe.run()
        } finally {
            if (!probing) probeTrigger = "timer"
        }
    }

    private fun reRegisterRequest() {
        val client = fused
        val looper = thread?.looper
        if (client != null && looper != null) {
            runCatching { client.flushLocations() }
            runCatching { registerFused(client, looper) }
        } else {
            stopLocationUpdates()
            startLocationUpdates()
        }
    }

    private val watchdog = object : Runnable {
        override fun run() {
            val h = handler ?: return
            // Balanced/still mode with a distance filter legitimately delivers nothing for a long time.
            val stale = if (balancedPriority) maxOf(balancedIntervalMs * 10, 900_000L) else maxOf(config.intervalMs * 10, 120_000L)
            val since = SystemClock.elapsedRealtime() - lastFixElapsed
            if (config.useWakeLock && wakeLock?.isHeld != true) acquireWakeLock() // timeout re-acquire
            // Location switched off in system settings: nothing to restart.
            if (locationEnabled && isRunning && lastFixElapsed > 0 && since > stale) {
                EventBus.status("watchdogRestart", "No fix for ${since / 1000}s, re-registering provider")
                stopLocationUpdates()
                startLocationUpdates()
                lastFixElapsed = SystemClock.elapsedRealtime()
            }
            if (config.activityRecognition) ActivityMonitor.watchdog(
                this@LocationService,
                config.activityWatchdogMs,
                config.activityWatchdogBackoffEnabled,
                config.activityWatchdogMaxMs,
            )
            // Slide the keep-alive restart alarm forward (it must only fire if this process dies).
            val ka = config.restart.keepAliveMs
            if (ka > 0 && SystemClock.elapsedRealtime() - keepAliveArmedAt > ka / 3) {
                keepAliveArmedAt = SystemClock.elapsedRealtime()
                RestartScheduler.armKeepAlive(this@LocationService)
            }
            h.postDelayed(this, 60_000)
        }
    }
    private var lastFixElapsed = 0L
    private var keepAliveArmedAt = 0L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        locationManager = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        config = ConfigStore.loadSafe(this) // memoised + prewarmed: cheap, never throws
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            userStopped = true
            ConfigStore.setWasRunning(this, false)
            RestartScheduler.cancelKeepAlive(this)
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_STILL_PROBE) {
            return handleStillProbeCommand()
        }
        // 1. Promote to the foreground FIRST (Android kills the app ~10 s after
        //    startForegroundService() otherwise). Uses the config loaded in onCreate.
        if (!promoteToForeground()) {
            stopSelf()
            return START_NOT_STICKY
        }
        // 2. Only now do the rest. Any failure is reported, never swallowed.
        try {
            val fresh = ConfigStore.loadSafe(this)
            if (fresh !== config) {
                config = fresh
                createChannel()
                promoteToForeground() // same id: refreshes the notification with the real config
            }
            if (!hasLocationPermission()) {
                EventBus.error("permissionDenied", "ACCESS_FINE_LOCATION / ACCESS_COARSE_LOCATION not granted")
                ConfigStore.setWasRunning(this, false)
                stopSelf()
                return START_NOT_STICKY
            }
            ConfigStore.setWasRunning(this, true)
            RestartScheduler.clearBlocked(this)
            if (!isRunning) {
                startTracking()
            } else if (intent?.action == ACTION_UPDATE) {
                stopTracking(keepState = true)
                startTracking()
                ConfigStore.loadJson(this)?.let {
                    EventBus.toBackground(mapOf("type" to "config", "config" to JsonUtil.toMap(it)))
                }
            }
        } catch (t: Throwable) {
            Log.e("FlutterGetBackgroundLoc", "Service start failed", t)
            EventBus.error("startFailed", "${t.javaClass.simpleName}: ${t.message}")
            return START_NOT_STICKY.also { stopSelf() }
        }
        return START_STICKY
    }

    /**
     * ACTION_STILL_PROBE from [StillProbeReceiver] (or a leftover 0.13.3
     * service-targeted alarm). Always reach startForeground before doing work
     * when tracking should still be running, so a process-death restart is not
     * killed on Android 8+ for missing startForeground.
     */
    private fun handleStillProbeCommand(): Int {
        val shouldTrack = isRunning || ConfigStore.wasRunning(this)
        if (!shouldTrack) {
            // Stale alarm after the user stopped: do not stay alive. If this is a
            // newly created instance (startForegroundService / getService), promote
            // first so Android does not kill the process, then stop.
            if (!isRunning) promoteToForeground()
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        if (!promoteToForeground()) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            if (!hasLocationPermission()) {
                EventBus.error("permissionDenied", "ACCESS_FINE_LOCATION / ACCESS_COARSE_LOCATION not granted")
                ConfigStore.setWasRunning(this, false)
                stopSelf()
                return START_NOT_STICKY
            }
            ConfigStore.setWasRunning(this, true)
            if (!isRunning) startTracking()
            runSilenceProbeNow()
        } catch (t: Throwable) {
            Log.e("FlutterGetBackgroundLoc", "Still probe start failed", t)
            EventBus.error("startFailed", "${t.javaClass.simpleName}: ${t.message}")
            return START_NOT_STICKY.also { stopSelf() }
        }
        return START_STICKY
    }

    /**
     * startForeground() with the full notification; if that cannot be built
     * (bad icon / config) a minimal one is used - a service that was started
     * with startForegroundService() MUST reach startForeground(). Returns false
     * (and reports) when Android refuses.
     */
    private fun promoteToForeground(): Boolean {
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION else 0
        val notification = try {
            createChannel()
            buildNotification(null)
        } catch (t: Throwable) {
            // Must not touch NotificationSupport here: if its initializer failed, this
            // path has to still produce a valid, channelled notification or Android
            // throws CannotPostForegroundServiceNotificationException and kills the app.
            Log.w("FlutterGetBackgroundLoc", "Falling back to a minimal notification: ${t.javaClass.simpleName}: ${t.message}", t)
            val channelId = "flutter_get_background_loc"
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                runCatching {
                    getSystemService(NotificationManager::class.java).createNotificationChannel(
                        NotificationChannel(channelId, "Background location", NotificationManager.IMPORTANCE_LOW),
                    )
                }
            }
            val icon = applicationInfo.icon.takeIf { it != 0 } ?: android.R.drawable.stat_sys_warning
            NotificationCompat.Builder(this, channelId)
                .setSmallIcon(icon)
                .setContentTitle("Location tracking active")
                .setContentText("Your location is being recorded in the background")
                .setOngoing(true)
                .setSilent(true)
                .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
                .build()
        }
                return try {
            ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, type)
            true
        } catch (e: Exception) {
            // Android 14+: SecurityException without location permission;
            // Android 12+: ForegroundServiceStartNotAllowedException from background.
            val reason = "${e.javaClass.simpleName}: ${e.message}"
            EventBus.error("startForegroundFailed", reason)
            RestartScheduler.blocked(this, reason)
            false
        }
    }

    private fun hasLocationPermission() =
        ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    private fun startTracking() {
        isRunning = true
        if (startedAt == 0L) startedAt = System.currentTimeMillis()
        val t = HandlerThread("fgbl-location").also { it.start() }
        thread = t
        val h = Handler(t.looper)
        handler = h
        if (config.useWakeLock) acquireWakeLock()
        if (config.power.dispatchWakeLockMs > 0) {
            dispatchLock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "FlutterGetBackgroundLoc:dispatch")
                .apply { setReferenceCounted(false) }
        }
        locationEnabled = LocationManagerCompat.isLocationEnabled(locationManager)
        registerProviderReceiver()
        firstFixPending = true
        BackgroundEngine.start(this, config.entrypointLibrary, config.entrypointFunction) // single owner of filtering + upload
        if (config.enableGnssStatus) gnss = GnssMonitor(locationManager).also { it.start(h, config.enableFullTracking, config.enableGnssMeasurements) }
        if (config.enableImu) {
            imu = ImuMonitor(this).also { it.start(h) }
            imuActive = imu?.active == true
        }
        if (config.barometer) {
            baro = BaroMonitor(this).also { it.start(h) }
            baroActive = baro?.active == true
        }
        if (config.activityRecognition) ActivityMonitor.register(this, config.activityRecognitionIntervalMs)
        instance = this
        balancedPriority = false
        balancedActive = false
        probing = false
        startLocationUpdates()
        lastFixElapsed = SystemClock.elapsedRealtime()
        keepAliveArmedAt = SystemClock.elapsedRealtime()
        RestartScheduler.armKeepAlive(this)
        h.postDelayed(watchdog, 60_000)
        h.postDelayed({ endFirstFixWait() }, 30_000) // never wait for an "accurate" fix forever
        EventBus.status("started", activeProvider)
    }

    private fun stopTracking(keepState: Boolean = false) {
        handler?.removeCallbacks(watchdog)
        cancelSilenceProbe()
        sigMotion?.disarm()
        sigMotion = null
        flushFused() // deliver batched fixes before unregistering
        unregisterProviderReceiver()
        stopLocationUpdates()
        gnss?.stop()
        gnss = null
        imu?.stop()
        imu = null
        imuActive = false
        baro?.stop()
        baro = null
        baroActive = false
        ActivityMonitor.unregister(this)
        instance = null
        thread?.quitSafely()
        thread = null
        handler = null
        releaseWakeLock()
        runCatching { if (dispatchLock?.isHeld == true) dispatchLock?.release() }
        dispatchLock = null
        if (!keepState) {
            isRunning = false
            startedAt = 0L
        }
    }

    private fun playServicesAvailable(): Boolean = try {
        GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(this) == ConnectionResult.SUCCESS
    } catch (_: Throwable) {
        false
    }

    /** `setMaxUpdateDelayMillis` for the current mode (0 = no batching). */
    private fun maxUpdateDelayMs(interval: Long): Long {
        val p = config.power
        if (!p.locationBatching) return 0
        val send = config.sendIntervalMs
        val sendSlow = send != null && send >= p.batchWhenSendIntervalMs
        if (!useBalanced && !sendSlow) return 0
        var delay = interval * p.maxUpdateDelayFactor
        if (!useBalanced && send != null) delay = minOf(delay, maxOf(interval, send / 2))
        delay = minOf(delay, maxOf(interval, p.maxUpdateDelayCapMs))
        return if (delay > interval) delay else 0
    }

    private fun buildFusedRequest(): LocationRequest {
        if (periodicAfterVehicle) {
            // After-vehicle window (stillProbeAfterVehicleMode = periodicRequest): one
            // high-accuracy fix per probe interval, no distance filter, no batching.
            val every = effectiveProbeIntervalMs()
            return LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, every)
                .setMinUpdateIntervalMillis(every)
                .setMinUpdateDistanceMeters(0f)
                .setGranularity(Granularity.GRANULARITY_FINE)
                .setMaxUpdateAgeMillis(0)
                .build()
        }
        val interval = if (lowPowerNow) maxOf(balancedIntervalMs, config.intervalMs) else config.intervalMs
        val priority = if (useBalanced) Priority.PRIORITY_BALANCED_POWER_ACCURACY else Priority.PRIORITY_HIGH_ACCURACY
        val minDistance = if (lowPowerNow) balancedMinDistance else config.distanceFilter
        val b = LocationRequest.Builder(priority, interval)
            .setMinUpdateIntervalMillis(if (lowPowerNow) interval / 2 else config.fastestIntervalMs)
            .setMinUpdateDistanceMeters(minDistance)
            .setGranularity(Granularity.GRANULARITY_FINE)
            // First fix for the EKF must be fresh: never hand out a cached location.
            .setMaxUpdateAgeMillis(0)
            .setWaitForAccurateLocation(firstFixPending && !useBalanced)
        val delay = maxUpdateDelayMs(interval)
        if (delay > 0) b.setMaxUpdateDelayMillis(delay)
        return b.build()
    }

    @SuppressLint("MissingPermission")
    private fun registerFused(client: FusedLocationProviderClient, looper: Looper) {
        // Re-using the same callback replaces the previous request (no gap, no lost batch).
        val cb = fusedCallback ?: object : LocationCallback() {
            override fun onLocationResult(result: LocationResult) {
                // A batched delivery arrives as one list: process it in time order.
                val list = result.locations.sortedBy { it.time }
                if (list.isNotEmpty()) cancelProbeAlarm() // a fix arrived: no probe needed
                val dl = dispatchLock
                if (dl != null && config.power.dispatchWakeLockMs > 0) {
                    runCatching { dl.acquire(config.power.dispatchWakeLockMs) }
                }
                list.forEachIndexed { i, l -> onLocation(l, lastInBatch = i == list.lastIndex) }
            }
        }
        client.requestLocationUpdates(buildFusedRequest(), cb, looper)
        fused = client
        fusedCallback = cb
    }

    @SuppressLint("MissingPermission")
    private fun startLocationUpdates() {
        val looper: Looper = thread?.looper ?: return
        val useFused = when (config.providerMode) {
            "fused" -> true
            "gps" -> false
            else -> playServicesAvailable()
        }
        if (useFused) {
            try {
                registerFused(LocationServices.getFusedLocationProviderClient(this), looper)
                activeProvider = "fused"
                return
            } catch (e: Exception) {
                EventBus.error("fusedFailed", e.message)
            }
        }
        try {
            val listener = object : LocationListener {
                override fun onLocationChanged(location: Location) {
                    val dl = dispatchLock
                    if (dl != null && config.power.dispatchWakeLockMs > 0) runCatching { dl.acquire(config.power.dispatchWakeLockMs) }
                    onLocation(location)
                }
                override fun onProviderEnabled(provider: String) = EventBus.status("providerEnabled", provider)
                override fun onProviderDisabled(provider: String) = EventBus.status("providerDisabled", provider)
                @Deprecated("Deprecated in Java")
                override fun onStatusChanged(provider: String?, status: Int, extras: android.os.Bundle?) {}
            }
            val interval = if (lowPowerNow) maxOf(balancedIntervalMs, config.intervalMs) else config.intervalMs
            val minDistance = if (lowPowerNow) balancedMinDistance else config.distanceFilter
            locationManager.requestLocationUpdates(LocationManager.GPS_PROVIDER, interval, minDistance, listener, looper)
            gpsListener = listener
            activeProvider = "gps"
        } catch (e: Exception) {
            EventBus.error("gpsFailed", e.message)
        }
    }

    /** First accurate fix arrived (or 30 s passed): stop waiting for "accurate" fixes. */
    private fun endFirstFixWait() {
        if (!firstFixPending) return
        firstFixPending = false
        val client = fused
        val looper = thread?.looper
        if (client != null && looper != null) runCatching { registerFused(client, looper) }
    }

    private fun flushFused() {
        runCatching { fused?.flushLocations() }
    }

    private fun reconfigureLive() {
        if (!isRunning) return
        val h = handler ?: return
        val fresh = ConfigStore.loadSafe(this)
        val previous = config
        config = fresh
        // Sensors that a preset may switch on / off.
        if (fresh.enableGnssStatus && gnss == null) {
            gnss = GnssMonitor(locationManager).also { it.start(h, fresh.enableFullTracking, measurementsWanted(balancedPriority)) }
        } else if (!fresh.enableGnssStatus && gnss != null) {
            gnss?.stop()
            gnss = null
        }
        gnss?.setMeasurements(h, wanted = measurementsWanted(balancedPriority), fullTracking = fresh.enableFullTracking,
            pausedStatus = if (fresh.enableGnssMeasurements) "pausedWhileStill" else "disabled")
        if (fresh.enableImu && imu == null) {
            imu = ImuMonitor(this).also { it.start(h) }
            imuActive = imu?.active == true
        } else if (!fresh.enableImu && imu != null) {
            imu?.stop()
            imu = null
            imuActive = false
        }
        // New interval / distance / priority / batching: replace the request in place.
        val client = fused
        val looper = thread?.looper
        if (client != null && looper != null) {
            runCatching { client.flushLocations() }
            runCatching { registerFused(client, looper) }
        } else {
            stopLocationUpdates()
            startLocationUpdates()
        }
        lastFixElapsed = SystemClock.elapsedRealtime()
        EventBus.toBackground(mapOf("type" to "config", "config" to JsonUtil.toMap(ConfigStore.loadJson(this) ?: org.json.JSONObject())))
        if (previous.preset != fresh.preset) EventBus.status("presetChanged", fresh.preset)
    }

    /** Returns true when the request was re-registered. */
    private fun applyPriority(balanced: Boolean, intervalMs: Long, minDistanceMeters: Float): Boolean {
        if (!isRunning) return false
        val interval = if (intervalMs > 0) intervalMs.coerceAtLeast(1_000) else config.stillIntervalMs
        val distance = if (minDistanceMeters > 0f) minDistanceMeters else config.stillMinDistanceMeters
        if (balancedPriority == balanced && (!balanced || (balancedIntervalMs == interval && balancedMinDistance == distance))) return false
        cancelSilenceProbe()
        balancedPriority = balanced
        if (!balanced) lastLowPowerFixElapsed = 0L
        balancedActive = balanced
        balancedIntervalMs = interval
        balancedMinDistance = distance
        // Deliver whatever is batched under the old request, then switch in place.
        reRegisterRequest()
        lastFixElapsed = SystemClock.elapsedRealtime()
        scheduleSilenceProbe()
        // GNSS measurements (full tracking in particular) keep the receiver tracking at 1 Hz: pause
        // them while still, restore them (with full tracking when configured) on motion.
        val h = handler
        if (h != null) gnss?.setMeasurements(h, wanted = measurementsWanted(balanced), fullTracking = config.enableFullTracking)
        EventBus.status(
            "priorityChanged",
            if (!balanced) "high" else if (periodicAfterVehicle) "balanced (afterVehicle periodicRequest)" else "balanced",
        )
        return true
    }

    private fun stopLocationUpdates() {
        fusedCallback?.let { cb -> runCatching { fused?.removeLocationUpdates(cb) } }
        fusedCallback = null
        fused = null
        gpsListener?.let { runCatching { locationManager.removeUpdates(it) } }
        gpsListener = null
    }

    // ------------------------------------------------- location on/off (system)

    private fun registerProviderReceiver() {
        if (providerReceiver != null) return
        val r = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val enabled = LocationManagerCompat.isLocationEnabled(locationManager)
                handler?.post { onLocationEnabledChanged(enabled) }
            }
        }
        val filter = IntentFilter().apply {
            addAction(LocationManager.PROVIDERS_CHANGED_ACTION)
            addAction(LocationManager.MODE_CHANGED_ACTION)
        }
        // System broadcasts are delivered even with RECEIVER_NOT_EXPORTED.
        ContextCompat.registerReceiver(this, r, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
        providerReceiver = r
    }

    private fun unregisterProviderReceiver() {
        providerReceiver?.let { runCatching { unregisterReceiver(it) } }
        providerReceiver = null
    }

    private fun onLocationEnabledChanged(enabled: Boolean) {
        if (enabled == locationEnabled) return
        locationEnabled = enabled
        EventBus.status(if (enabled) "locationEnabled" else "locationDisabled", null)
        if (enabled) {
            // Re-arm the provider (and restart the stale clock) once GPS is back.
            lastFixElapsed = SystemClock.elapsedRealtime()
            stopLocationUpdates()
            startLocationUpdates()
        }
        runCatching {
            getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, buildNotification(lastFix))
        }
    }

    // ------------------------------------------------------- notification dismiss

    private fun repostNotification() {
        if (!config.notification.repostOnDismiss || !isRunning) return
        EventBus.status("notificationDismissed", null)
        runCatching {
            val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION else 0
            ServiceCompat.startForeground(this, NOTIFICATION_ID, buildNotification(lastFix), type)
        }
    }

    private fun onLocation(loc: Location, lastInBatch: Boolean = true) {
        if (firstFixPending && lastInBatch) endFirstFixWait()
        val g = gnss
        val fresh = g?.isFresh() == true
        val mock = if (config.detectMock) MockDetector.check(this, loc, g?.usedInFix, fresh)
            else MockDetector.Result(isMock = false, suspected = false, reasons = emptyList(), devOptions = null)
        val (battery, charging) = if (config.readBattery) BatteryInfo.read(this) else Pair(null, null)
        // IMU / barometer windows describe "now": attach them only to the newest fix of a batch.
        val (imuRms, imuSamples) = if (lastInBatch) imu?.snapshot() ?: Pair(null, 0) else Pair(null, 0)
        val pressure = if (lastInBatch) baro?.snapshot() else null
        val fix = FixData(
            latitude = loc.latitude,
            longitude = loc.longitude,
            timestamp = loc.time,
            altitude = if (loc.hasAltitude()) loc.altitude else null,
            accuracy = if (loc.hasAccuracy()) loc.accuracy.toDouble() else null,
            verticalAccuracy = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && loc.hasVerticalAccuracy()) loc.verticalAccuracyMeters.toDouble() else null,
            speed = if (loc.hasSpeed()) loc.speed.toDouble() else null,
            speedAccuracy = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && loc.hasSpeedAccuracy()) loc.speedAccuracyMetersPerSecond.toDouble() else null,
            bearing = if (loc.hasBearing()) loc.bearing.toDouble() else null,
            bearingAccuracy = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && loc.hasBearingAccuracy()) loc.bearingAccuracyDegrees.toDouble() else null,
            altitudeMsl = if (Build.VERSION.SDK_INT >= 34 && loc.hasMslAltitude()) loc.mslAltitudeMeters else null,
            altitudeMslAccuracy = if (Build.VERSION.SDK_INT >= 34 && loc.hasMslAltitudeAccuracy()) loc.mslAltitudeAccuracyMeters.toDouble() else null,
            provider = activeProvider ?: loc.provider,
            isMock = mock.isMock,
            mockSuspected = mock.suspected,
            mockReasons = mock.reasons,
            developerOptionsEnabled = mock.devOptions,
            satellites = if (fresh) g?.satellites else null,
            usedInFix = if (fresh) g?.usedInFix else null,
            cn0 = if (fresh) g?.cn0 else null,
            hdop = if (fresh) g?.hdop else null,
            cn0Top4 = if (fresh) g?.cn0Top4 else null,
            validMeasurements = g?.validMeasurements,
            measurementCn0 = g?.measurementCn0,
            pseudorangeRateUncertainty = g?.pseudorangeRateUncertainty,
            fullTracking = g?.fullTrackingActive,
            imuRms = imuRms,
            imuSamples = if (imu != null && lastInBatch) imuSamples else null,
            batteryLevel = battery,
            isCharging = charging,
            pressureHpa = pressure?.first,
            baroAltitude = pressure?.second,
            wifiOn = if (config.readWifiState) WifiState.isEnabled(this) else null,
            preset = config.preset,
        )
        lastFix = fix
        lastFixAt = System.currentTimeMillis()
        // A "real" GNSS fix: raw GPS provider, or a fused fix while the receiver used satellites.
        if (loc.provider == LocationManager.GPS_PROVIDER || (fresh && (g?.usedInFix ?: 0) > 0)) {
            GnssFixClock.record(this, lastFixAt)
        }
        lastFixElapsed = SystemClock.elapsedRealtime()
        reportLowPowerFix()
        rearmProbeAlarmAfterFix()
        fixCount++
        // RAW only. Buffered natively until the background isolate is ready.
        EventBus.toBackground(mapOf("type" to "location", "fix" to fix.toMap()))
        updateNotification(fix)
    }

    /**
     * Diagnostic: which mechanism delivered a low-power fix (`lowPowerFix` status). Probe fixes
     * are reported once per probe (the first fix); request fixes every time.
     */
    private fun reportLowPowerFix() {
        if (!balancedPriority) return
        val via = when {
            probing -> if (probeFixReported) return else "probe:$probeTrigger"
            periodicAfterVehicle -> "periodicRequest"
            else -> "balanced"
        }
        if (probing) probeFixReported = true
        val now = lastFixElapsed
        val gap = if (lastLowPowerFixElapsed > 0) (now - lastLowPowerFixElapsed) / 1000 else -1
        lastLowPowerFixElapsed = now
        EventBus.status("lowPowerFix", "via=$via;gapS=$gap;afterVehicle=$afterVehicleWindow;backup=${backupDescription()}")
    }

    // ---------------------------------------------------------------- wakelock

    @SuppressLint("WakelockTimeout")
    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "FlutterGetBackgroundLoc:tracking").apply {
            setReferenceCounted(false)
            acquire(config.power.wakeLockTimeoutMs) // never unbounded; the watchdog re-acquires
        }
        wakeLockHeld = true
    }

    private fun releaseWakeLock() {
        runCatching { if (wakeLock?.isHeld == true) wakeLock?.release() }
        wakeLock = null
        wakeLockHeld = false
    }

    // ------------------------------------------------------------ notification

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val n = config.notification
            val ch = NotificationChannel(n.channelId, n.channelName, NotificationSupport.importance(n.importance)).apply {
                setShowBadge(n.showBadge)
                n.channelDescription?.let { description = it }
                enableVibration(false)
                setSound(null, null)
            }
            getSystemService(NotificationManager::class.java).createNotificationChannel(ch)
        }
    }

    /** Reports each missing icon resource once per name (event `notificationIconMissing`). */
    private fun reportIcon(kind: String, name: String?) {
        if (name.isNullOrBlank() || NotificationSupport.resolveRes(this, name) != 0) return
        if (reportedMissingIcons.add("$kind:$name")) {
            EventBus.error("notificationIconMissing", "$kind icon \"$name\" not found in drawable/ or mipmap/: using the default")
        }
    }

    private fun launchIntent(actionId: String? = null): Intent? =
        packageManager.getLaunchIntentForPackage(packageName)?.also {
            it.flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK
            if (actionId != null) it.putExtra("fgbl_action", actionId)
        }

    private fun viewIntent(uri: String): Intent =
        Intent(Intent.ACTION_VIEW, Uri.parse(uri)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    private fun actionIntent(a: NotificationActionSpec, index: Int, flags: Int): PendingIntent? = when (a.type) {
        "stop" -> PendingIntent.getService(
            this, 1, Intent(this, LocationService::class.java).setAction(ACTION_STOP), flags,
        )
        "openApp" -> launchIntent(a.id)?.let { PendingIntent.getActivity(this, 100 + index, it, flags) }
        "deepLink" -> a.uri?.let { PendingIntent.getActivity(this, 100 + index, viewIntent(it), flags) }
        else -> PendingIntent.getBroadcast(
            this, 100 + index,
            Intent(this, NotificationActionReceiver::class.java).putExtra(NotificationActionReceiver.EXTRA_ID, a.id),
            flags,
        )
    }

    private fun buildNotification(fix: FixData?): Notification {
        val n = config.notification
        val live = fix != null && locationEnabled && n.showLiveDetails
        val text = overrideText ?: if (!locationEnabled) {
            n.locationDisabledText
        } else if (fix != null && n.showLiveDetails) {
            NotificationSupport.render(n.liveTextTemplate ?: NotificationSettings.DEFAULT_LIVE_TEXT, fix, n.mockLabel)
        } else n.text
        val title = overrideTitle ?: if (live && n.liveTitleTemplate != null) {
            NotificationSupport.render(n.liveTitleTemplate, fix!!, n.mockLabel)
        } else n.title
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        reportIcon("small", n.iconName)
        reportIcon("large", n.largeIconName)
        val b = NotificationCompat.Builder(this, n.channelId)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(NotificationSupport.smallIcon(this, n.iconName))
            .setOngoing(n.ongoing)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setPriority(NotificationSupport.priority(n.importance))
            .setVisibility(NotificationSupport.visibility(n.visibility))
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
        if (n.bigText) b.setStyle(NotificationCompat.BigTextStyle().bigText(text))
        n.subText?.let { b.setSubText(it) }
        n.showTimestamp?.let { b.setShowWhen(it) }
        n.color?.let { b.setColor(it); b.setColorized(n.colorized) }
        NotificationSupport.largeIcon(this, n.largeIconName)?.let { b.setLargeIcon(it) }
        when (n.tapAction) {
            "none" -> {}
            "deepLink" -> n.tapDeepLink?.let { b.setContentIntent(PendingIntent.getActivity(this, 0, viewIntent(it), flags)) }
            else -> launchIntent()?.let { b.setContentIntent(PendingIntent.getActivity(this, 0, it, flags)) }
        }
        if (n.repostOnDismiss) {
            // Android 14+: users can swipe foreground-service notifications away.
            b.setDeleteIntent(
                PendingIntent.getBroadcast(
                    this, 3, Intent(this, NotificationDismissReceiver::class.java),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                ),
            )
        }
        val custom = n.actions
        if (custom != null) {
            custom.take(3).forEachIndexed { i, a ->
                actionIntent(a, i, flags)?.let { b.addAction(NotificationSupport.resolveRes(this, a.iconName), a.label, it) }
            }
        } else if (n.showStopAction) {
            actionIntent(NotificationActionSpec("stop", n.stopActionLabel, "stop", null, null), 0, flags)
                ?.let { b.addAction(0, n.stopActionLabel, it) }
        }
        return b.build()
    }

    private fun updateNotification(fix: FixData) {
        val n = config.notification
        if (!n.showLiveDetails || overrideText != null) return
        val now = SystemClock.elapsedRealtime()
        if (now - lastNotificationUpdate < n.liveUpdateIntervalMs) return
        lastNotificationUpdate = now
        runCatching {
            getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, buildNotification(fix))
        }
    }

    /** Re-read the stored notification settings and re-post right away (runtime `updateNotification`). */
    private fun reloadNotification() {
        config = ConfigStore.loadSafe(this)
        runCatching {
            createChannel()
            getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, buildNotification(lastFix))
        }
    }

    // --------------------------------------------------------------- lifecycle

    override fun onTaskRemoved(rootIntent: Intent?) {
        // The service normally keeps running (stopWithTask=false). Some OEMs
        // kill it with the task anyway, so schedule a safety restart.
        if (config.restartOnTaskRemoved && ConfigStore.wasRunning(this)) {
            RestartScheduler.schedule(this, 5_000)
        }
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        overrideTitle = null
        overrideText = null
        stopTracking()
        BackgroundEngine.stop()
        EventBus.status("stopped", if (userStopped) "user" else null)
        if (!userStopped && config.restartOnTaskRemoved && ConfigStore.wasRunning(this)) {
            RestartScheduler.schedule(this, 10_000)
        }
        super.onDestroy()
    }
}
