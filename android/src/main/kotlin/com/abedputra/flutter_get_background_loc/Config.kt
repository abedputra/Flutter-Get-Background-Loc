package com.abedputra.flutter_get_background_loc

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

internal fun JSONObject.str(key: String): String? = if (isNull(key)) null else optString(key)
internal fun JSONObject.obj(key: String): JSONObject? = if (isNull(key)) null else optJSONObject(key)

/** Converts org.json values to platform-channel friendly Kotlin types. */
/** Accepted `motion.stillProbeAfterVehicleMode` values. */
internal val STILL_PROBE_AFTER_VEHICLE_MODES = setOf("periodicRequest", "alarmClock", "probe")

/** Accepted `motion.stillProbeAfterVehicleBackupAlarm` values. */
internal val STILL_PROBE_AFTER_VEHICLE_BACKUP_ALARMS = setOf("exact", "alarmClock", "off")

internal object JsonUtil {
    fun toMap(o: JSONObject): Map<String, Any?> {
        val out = HashMap<String, Any?>()
        val keys = o.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            out[k] = convert(o.opt(k))
        }
        return out
    }

    private fun toList(a: JSONArray): List<Any?> = (0 until a.length()).map { convert(a.opt(it)) }

    private fun convert(v: Any?): Any? = when (v) {
        null, JSONObject.NULL -> null
        is JSONObject -> toMap(v)
        is JSONArray -> toList(v)
        else -> v
    }

    @Suppress("UNCHECKED_CAST")
    fun fromAny(v: Any?): JSONObject? = (v as? Map<String, Any?>)?.let { JSONObject(it) }
}

/** One notification action button (type: stop | openApp | deepLink | event). */
internal data class NotificationActionSpec(
    val id: String,
    val label: String,
    val type: String,
    val uri: String?,
    val iconName: String?,
)

internal data class NotificationSettings(
    val title: String = "Location tracking active",
    val text: String = "Your location is being recorded in the background",
    val channelId: String = "flutter_get_background_loc",
    val channelName: String = "Background location",
    val iconName: String? = null,
    val showLiveDetails: Boolean = true,
    val showStopAction: Boolean = true,
    val stopActionLabel: String = "Stop",
    val repostOnDismiss: Boolean = true,
    val locationDisabledText: String = "Location is off - turn on GPS so tracking can continue",
    val channelDescription: String? = null,
    val importance: String = "low",
    val visibility: String = "private",
    val color: Int? = null,
    val colorized: Boolean = false,
    val largeIconName: String? = null,
    val subText: String? = null,
    val bigText: Boolean = false,
    val showTimestamp: Boolean? = null,
    val showBadge: Boolean = false,
    val ongoing: Boolean = true,
    val liveTextTemplate: String? = null,
    val liveTitleTemplate: String? = null,
    val mockLabel: String = "FAKE GPS",
    val liveUpdateIntervalMs: Long = 5_000,
    val tapAction: String = "openApp",
    val tapDeepLink: String? = null,
    /** null = legacy Stop button controlled by [showStopAction]. */
    val actions: List<NotificationActionSpec>? = null,
) {
    companion object {
        const val DEFAULT_LIVE_TEXT = "{lat}, {lng}  ±{accuracy} m  •  {speedKmh} km/h{mockSuffix}"

        fun from(o: JSONObject?): NotificationSettings {
            val d = NotificationSettings()
            if (o == null) return d
            val arr = o.optJSONArray("actions")
            val actions = if (o.isNull("actions") || arr == null) null else (0 until arr.length()).mapNotNull { i ->
                val a = arr.optJSONObject(i) ?: return@mapNotNull null
                val label = a.str("label") ?: return@mapNotNull null
                NotificationActionSpec(
                    id = a.str("id") ?: "action$i",
                    label = label,
                    type = a.str("type") ?: "event",
                    uri = a.str("uri"),
                    iconName = a.str("iconName"),
                )
            }
            return NotificationSettings(
                title = o.str("title") ?: d.title,
                text = o.str("text") ?: d.text,
                channelId = o.str("channelId") ?: d.channelId,
                channelName = o.str("channelName") ?: d.channelName,
                iconName = o.str("iconName"),
                showLiveDetails = o.optBoolean("showLiveDetails", d.showLiveDetails),
                showStopAction = o.optBoolean("showStopAction", d.showStopAction),
                stopActionLabel = o.str("stopActionLabel") ?: d.stopActionLabel,
                repostOnDismiss = o.optBoolean("repostOnDismiss", d.repostOnDismiss),
                locationDisabledText = o.str("locationDisabledText") ?: d.locationDisabledText,
                channelDescription = o.str("channelDescription"),
                importance = o.str("importance") ?: d.importance,
                visibility = o.str("visibility") ?: d.visibility,
                color = if (o.isNull("color")) null else o.optLong("color").toInt(),
                colorized = o.optBoolean("colorized", d.colorized),
                largeIconName = o.str("largeIconName"),
                subText = o.str("subText"),
                bigText = o.optBoolean("bigText", d.bigText),
                showTimestamp = if (o.isNull("showTimestamp")) null else o.optBoolean("showTimestamp"),
                showBadge = o.optBoolean("showBadge", d.showBadge),
                ongoing = o.optBoolean("ongoing", d.ongoing),
                liveTextTemplate = o.str("liveTextTemplate"),
                liveTitleTemplate = o.str("liveTitleTemplate"),
                mockLabel = o.str("mockLabel") ?: d.mockLabel,
                liveUpdateIntervalMs = o.optLong("liveUpdateIntervalMs", d.liveUpdateIntervalMs).coerceAtLeast(1_000),
                tapAction = o.str("tapAction") ?: d.tapAction,
                tapDeepLink = o.str("tapDeepLink"),
                actions = actions,
            )
        }
    }
}

internal data class PowerSettings(
    val dispatchWakeLockMs: Long = 10_000,
    val wakeLockTimeoutMs: Long = 600_000,
    val locationBatching: Boolean = true,
    val maxUpdateDelayFactor: Int = 10,
    val maxUpdateDelayCapMs: Long = 120_000,
    val batchWhenSendIntervalMs: Long = 30_000,
) {
    companion object {
        fun from(o: JSONObject?): PowerSettings {
            val d = PowerSettings()
            if (o == null) return d
            return PowerSettings(
                dispatchWakeLockMs = o.optLong("dispatchWakeLockMs", d.dispatchWakeLockMs).coerceAtLeast(0),
                wakeLockTimeoutMs = o.optLong("wakeLockTimeoutMs", d.wakeLockTimeoutMs).coerceIn(10_000, 6 * 3_600_000L),
                locationBatching = o.optBoolean("locationBatching", d.locationBatching),
                maxUpdateDelayFactor = o.optInt("maxUpdateDelayFactor", d.maxUpdateDelayFactor).coerceIn(10, 60),
                maxUpdateDelayCapMs = o.optLong("maxUpdateDelayCapMs", d.maxUpdateDelayCapMs).coerceAtLeast(1_000),
                batchWhenSendIntervalMs = o.optLong("batchWhenSendIntervalMs", d.batchWhenSendIntervalMs),
            )
        }
    }
}

internal data class RestartSettings(
    val useAlarmClock: Boolean = true,
    val resumeNotification: Boolean = true,
    val keepAliveMs: Long = 900_000L,
    val resumeTitle: String = "Tracking stopped",
    val resumeText: String = "Tap to resume tracking",
    val resumeChannelName: String = "Resume tracking",
) {
    companion object {
        fun from(o: JSONObject?): RestartSettings {
            val d = RestartSettings()
            if (o == null) return d
            return RestartSettings(
                useAlarmClock = o.optBoolean("useAlarmClock", d.useAlarmClock),
                resumeNotification = o.optBoolean("resumeNotification", d.resumeNotification),
                keepAliveMs = o.optLong("keepAliveMs", d.keepAliveMs),
                resumeTitle = o.str("resumeTitle") ?: d.resumeTitle,
                resumeText = o.str("resumeText") ?: d.resumeText,
                resumeChannelName = o.str("resumeChannelName") ?: d.resumeChannelName,
            )
        }
    }
}

internal data class ServiceConfig(
    val intervalMs: Long = 1000,
    val fastestIntervalMs: Long = 500,
    val distanceFilter: Float = 0f,
    val enableFullTracking: Boolean = true,
    val providerMode: String = "auto",
    val useWakeLock: Boolean = false,
    val restartOnTaskRemoved: Boolean = true,
    val startOnBoot: Boolean = false,
    val enableImu: Boolean = true,
    val enableGnssStatus: Boolean = true,
    /** Register the GNSS measurement listener at all (false = power saver). */
    val enableGnssMeasurements: Boolean = true,
    /** Tracking preset name (`powerSaver`, `balanced`, `highAccuracy`, `custom`); reporting only. */
    val preset: String = "balanced",
    /** Fused priority while moving: `high` or `balanced`. */
    val priority: String = "high",
    val detectMock: Boolean = true,
    val readWifiState: Boolean = true,
    val readBattery: Boolean = true,
    val activityRecognition: Boolean = true,
    val activityWatchdogMs: Long = 180_000,
    val activityWatchdogBackoffEnabled: Boolean = true,
    val activityWatchdogMaxMs: Long = 900_000,
    val activityRecognitionIntervalMs: Long = 10_000,
    val barometer: Boolean = true,
    val power: PowerSettings = PowerSettings(),
    val restart: RestartSettings = RestartSettings(),
    /** `send.intervalMs` when automatic Dart upload is configured, else null. */
    val sendIntervalMs: Long? = null,
    val stillIntervalMs: Long = 30_000,
    val stillMinDistanceMeters: Float = 20f,
    /** Low power with no fix for this long starts a short high-accuracy probe (0 = off). */
    val stillProbeIntervalMs: Long = 120_000,
    /** Length of one high-accuracy probe. */
    val stillProbeDurationMs: Long = 20_000,
    val stillProbeBackoffEnabled: Boolean = true,
    val stillProbeMaxIntervalMs: Long = 900_000,
    val stillProbeUseExactAlarm: Boolean = true,
    /** Arm the significant-motion wake-up sensor while low power (starts a probe when it fires). */
    val stillProbeSignificantMotionWake: Boolean = true,
    /** Minimum time between two probes started by the significant-motion sensor. */
    val stillProbeSignificantMotionMinGapMs: Long = 60_000,
    /**
     * Still probe inside the Dart after-vehicle window: `periodicRequest` (high-accuracy fused
     * request at the probe interval), `alarmClock` (probe alarm via setAlarmClock) or `probe`
     * (0.13.4 behaviour). Unknown values fall back to `probe`.
     */
    val stillProbeAfterVehicleMode: String = "periodicRequest",
    /**
     * `periodicRequest` mode only: the backup probe alarm. `exact` (setExactAndAllowWhileIdle at
     * interval + [stillProbeAfterVehicleBackupGraceMs]), `alarmClock` (setAlarmClock at the same
     * time) or `off` (0.13.5: inexact unless [stillProbeUseExactAlarm], at twice the interval).
     * Needs the exact-alarm permission; without it the 0.13.5 fallback is used.
     */
    val stillProbeAfterVehicleBackupAlarm: String = "exact",
    val stillProbeAfterVehicleBackupGraceMs: Long = 15_000,
    /** Keep GNSS full-tracking measurements while the balanced/still priority is active. */
    val fullTrackingWhileStill: Boolean = false,
    val notification: NotificationSettings = NotificationSettings(),
    /** Custom Dart entry point of the background engine (null = package default). */
    val entrypointLibrary: String? = null,
    val entrypointFunction: String? = null,
) {
    companion object {
        fun from(o: JSONObject): ServiceConfig {
            val d = ServiceConfig()
            return ServiceConfig(
                intervalMs = o.optLong("intervalMs", d.intervalMs).coerceAtLeast(100),
                fastestIntervalMs = o.optLong("fastestIntervalMs", d.fastestIntervalMs).coerceAtLeast(100),
                distanceFilter = o.optDouble("distanceFilter", 0.0).toFloat(),
                enableFullTracking = o.optBoolean("enableFullTracking", d.enableFullTracking),
                providerMode = o.str("providerMode") ?: d.providerMode,
                useWakeLock = o.optBoolean("useWakeLock", d.useWakeLock),
                restartOnTaskRemoved = o.optBoolean("restartOnTaskRemoved", d.restartOnTaskRemoved),
                startOnBoot = o.optBoolean("startOnBoot", d.startOnBoot),
                enableImu = o.optBoolean("enableImu", d.enableImu),
                enableGnssStatus = o.optBoolean("enableGnssStatus", d.enableGnssStatus),
                enableGnssMeasurements = o.optBoolean("enableGnssMeasurements", d.enableGnssMeasurements),
                preset = o.optString("preset", d.preset).ifBlank { d.preset },
                priority = if (o.optString("priority", d.priority) == "balanced") "balanced" else "high",
                detectMock = o.obj("mock")?.optBoolean("enabled", d.detectMock) ?: d.detectMock,
                readWifiState = o.optBoolean("readWifiState", d.readWifiState),
                readBattery = o.optBoolean("readBattery", d.readBattery),
                activityRecognition = o.obj("motion")?.optBoolean("enableActivityRecognition", d.activityRecognition)
                    ?: d.activityRecognition,
                activityWatchdogMs = (o.obj("motion")?.optLong("activityWatchdogMs", d.activityWatchdogMs)
                    ?: d.activityWatchdogMs).coerceAtLeast(60_000),
                activityWatchdogBackoffEnabled = o.obj("motion")?.optBoolean("activityWatchdogBackoffEnabled", d.activityWatchdogBackoffEnabled)
                    ?: d.activityWatchdogBackoffEnabled,
                activityWatchdogMaxMs = (o.obj("motion")?.optLong("activityWatchdogMaxMs", d.activityWatchdogMaxMs)
                    ?: d.activityWatchdogMaxMs).coerceAtLeast(60_000),
                activityRecognitionIntervalMs = (o.obj("motion")?.optLong("activityRecognitionIntervalMs", d.activityRecognitionIntervalMs)
                    ?: d.activityRecognitionIntervalMs).let { if (it <= 0) 0L else it.coerceAtLeast(3_000) },
                barometer = o.obj("barometer")?.optBoolean("enabled", d.barometer) ?: d.barometer,
                power = PowerSettings.from(o.obj("power")),
                restart = RestartSettings.from(o.obj("restart")),
                sendIntervalMs = o.obj("send")?.takeIf { it.str("mode") != "none" && !(it.str("url").isNullOrEmpty()) }
                    ?.optLong("intervalMs", 10_000),
                stillIntervalMs = (o.obj("motion")?.optLong("stillIntervalMs", d.stillIntervalMs) ?: d.stillIntervalMs)
                    .coerceAtLeast(1_000),
                stillMinDistanceMeters = (o.obj("motion")?.optDouble("stillMinDistanceMeters", d.stillMinDistanceMeters.toDouble())
                    ?: d.stillMinDistanceMeters.toDouble()).toFloat().coerceAtLeast(0f),
                stillProbeIntervalMs = (o.obj("motion")?.optLong("stillProbeIntervalMs", d.stillProbeIntervalMs)
                    ?: d.stillProbeIntervalMs).let { if (it <= 0) 0L else it.coerceAtLeast(10_000) },
                stillProbeDurationMs = (o.obj("motion")?.optLong("stillProbeDurationMs", d.stillProbeDurationMs)
                    ?: d.stillProbeDurationMs).coerceIn(5_000, 120_000),
                stillProbeBackoffEnabled = o.obj("motion")?.optBoolean("stillProbeBackoffEnabled", d.stillProbeBackoffEnabled)
                    ?: d.stillProbeBackoffEnabled,
                stillProbeMaxIntervalMs = (o.obj("motion")?.optLong("stillProbeMaxIntervalMs", d.stillProbeMaxIntervalMs)
                    ?: d.stillProbeMaxIntervalMs).coerceAtLeast(10_000),
                stillProbeUseExactAlarm = o.obj("motion")?.optBoolean("stillProbeUseExactAlarm", d.stillProbeUseExactAlarm)
                    ?: d.stillProbeUseExactAlarm,
                stillProbeSignificantMotionWake = o.obj("motion")?.optBoolean("stillProbeSignificantMotionWake", d.stillProbeSignificantMotionWake)
                    ?: d.stillProbeSignificantMotionWake,
                stillProbeSignificantMotionMinGapMs = (o.obj("motion")?.optLong("stillProbeSignificantMotionMinGapMs", d.stillProbeSignificantMotionMinGapMs)
                    ?: d.stillProbeSignificantMotionMinGapMs).coerceAtLeast(10_000),
                stillProbeAfterVehicleMode = (o.obj("motion")?.optString("stillProbeAfterVehicleMode", d.stillProbeAfterVehicleMode)
                    ?: d.stillProbeAfterVehicleMode).let { if (it in STILL_PROBE_AFTER_VEHICLE_MODES) it else "probe" },
                stillProbeAfterVehicleBackupAlarm = (o.obj("motion")?.optString("stillProbeAfterVehicleBackupAlarm", d.stillProbeAfterVehicleBackupAlarm)
                    ?: d.stillProbeAfterVehicleBackupAlarm).let { if (it in STILL_PROBE_AFTER_VEHICLE_BACKUP_ALARMS) it else "off" },
                stillProbeAfterVehicleBackupGraceMs = (o.obj("motion")?.optLong("stillProbeAfterVehicleBackupGraceMs", d.stillProbeAfterVehicleBackupGraceMs)
                    ?: d.stillProbeAfterVehicleBackupGraceMs).coerceIn(1_000, 600_000),
                fullTrackingWhileStill = o.obj("motion")?.optBoolean("fullTrackingWhileStill", d.fullTrackingWhileStill)
                    ?: d.fullTrackingWhileStill,
                notification = NotificationSettings.from(o.obj("notification")),
                entrypointLibrary = o.obj("backgroundEntrypoint")?.str("library"),
                entrypointFunction = o.obj("backgroundEntrypoint")?.str("function"),
            )
        }
    }
}

/**
 * Native only reads the service part of the config. Filter, mock and send
 * settings are consumed by the background Dart isolate (single owner).
 */
/** Persists the config so the service can restart itself (sticky, boot, task removed). */
internal object ConfigStore {
    private const val PREFS = "flutter_get_background_loc"
    private const val KEY_CONFIG = "config"
    private const val KEY_RUNNING = "was_running"
    private const val KEY_RESTART_BLOCKED = "restart_blocked"

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun save(ctx: Context, config: JSONObject) {
        prefs(ctx).edit().putString(KEY_CONFIG, config.toString()).apply()
    }

    fun loadJson(ctx: Context): JSONObject? =
        prefs(ctx).getString(KEY_CONFIG, null)?.let { runCatching { JSONObject(it) }.getOrNull() }

    @Volatile private var cached: Pair<String, ServiceConfig>? = null

    /**
     * Parsed config, memoised by its stored JSON string: repeated calls (service
     * start, restart scheduler, health) only cost one SharedPreferences read.
     */
    fun load(ctx: Context): ServiceConfig {
        val raw = prefs(ctx).getString(KEY_CONFIG, null) ?: return ServiceConfig.from(JSONObject())
        cached?.let { if (it.first == raw) return it.second }
        val cfg = ServiceConfig.from(runCatching { JSONObject(raw) }.getOrNull() ?: JSONObject())
        cached = raw to cfg
        return cfg
    }

    /** Never throws: a broken config must not prevent startForeground(). */
    fun loadSafe(ctx: Context): ServiceConfig =
        runCatching { load(ctx) }.getOrElse { ServiceConfig.from(JSONObject()) }

    /** Reads the SharedPreferences file off the main thread so the first service start is cheap. */
    fun prewarm(ctx: Context) {
        val app = ctx.applicationContext
        Thread({ runCatching { load(app) } }, "fgbl-prewarm").start()
    }

    fun setWasRunning(ctx: Context, running: Boolean) {
        prefs(ctx).edit().putBoolean(KEY_RUNNING, running).apply()
    }

    /** Why the last automatic restart was blocked (null = not blocked). */
    fun restartBlocked(ctx: Context): String? = prefs(ctx).getString(KEY_RESTART_BLOCKED, null)

    fun setRestartBlocked(ctx: Context, reason: String?) {
        prefs(ctx).edit().apply { if (reason == null) remove(KEY_RESTART_BLOCKED) else putString(KEY_RESTART_BLOCKED, reason) }.apply()
    }

    fun wasRunning(ctx: Context): Boolean = prefs(ctx).getBoolean(KEY_RUNNING, false)

    fun getFlag(ctx: Context, key: String) = prefs(ctx).getBoolean(key, false)
    fun setFlag(ctx: Context, key: String) = setFlagValue(ctx, key, true)
    fun setFlagValue(ctx: Context, key: String, value: Boolean) = prefs(ctx).edit().putBoolean(key, value).apply()
}
