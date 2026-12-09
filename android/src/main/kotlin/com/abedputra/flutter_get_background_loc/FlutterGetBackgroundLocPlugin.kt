package com.abedputra.flutter_get_background_loc

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.common.PluginRegistry
import org.json.JSONObject

/** Flutter bridge: MethodChannel (control) + EventChannel (data stream). */
class FlutterGetBackgroundLocPlugin :
    FlutterPlugin, MethodCallHandler, ActivityAware, EventChannel.StreamHandler,
    PluginRegistry.RequestPermissionsResultListener {

    private lateinit var methodChannel: MethodChannel
    private lateinit var eventChannel: EventChannel
    private lateinit var context: Context
    private var activity: Activity? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var pendingResult: Result? = null
    private var pendingCode = 0
    private val endpoint = Endpoint()

    companion object {
        private const val REQ_LOCATION = 7101
        private const val REQ_BACKGROUND = 7102
        private const val REQ_NOTIFICATION = 7103
        private const val REQ_ACTIVITY = 7104
        private const val FLAG_ASKED_LOCATION = "asked_location"
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        ConfigStore.prewarm(context)
        methodChannel = MethodChannel(binding.binaryMessenger, "flutter_get_background_loc/methods")
        methodChannel.setMethodCallHandler(this)
        eventChannel = EventChannel(binding.binaryMessenger, "flutter_get_background_loc/events")
        eventChannel.setStreamHandler(this)
        EventBus.register(endpoint)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        endpoint.sink = null
        EventBus.unregister(endpoint) // the service keeps running without the UI
    }

    // EventChannel
    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        endpoint.sink = events
        if (endpoint.isBackground) {
            EventBus.flushPending()
        } else {
            // UI opened: deliver fixes the OS is still batching and report a blocked restart.
            LocationService.flush()
            ConfigStore.restartBlocked(context)?.let { EventBus.status("restartBlocked", it) }
        }
    }

    override fun onCancel(arguments: Any?) {
        endpoint.sink = null
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        try {
            when (call.method) {
                "startService" -> {
                    val cfg = JsonUtil.fromAny(call.arguments) ?: JSONObject()
                    ConfigStore.save(context, cfg)
                    // false + an `error` event (startBlocked / startForegroundFailed) when Android won't allow it.
                    result.success(LocationService.start(context) == null)
                }
                "updateConfig" -> {
                    val cfg = JsonUtil.fromAny(call.arguments) ?: JSONObject()
                    ConfigStore.save(context, cfg)
                    if (LocationService.isRunning) LocationService.start(context, LocationService.ACTION_UPDATE)
                    result.success(true)
                }
                "applyPreset" -> {
                    // Tracking preset switch: save, then re-apply in place (no restart of the service).
                    val cfg = JsonUtil.fromAny(call.arguments) ?: JSONObject()
                    ConfigStore.save(context, cfg)
                    if (LocationService.isRunning && !LocationService.applyConfigLive()) {
                        LocationService.start(context, LocationService.ACTION_UPDATE)
                    }
                    result.success(true)
                }
                "warmUpGnss" -> GnssWarmUp.run(context, call.arguments as? Map<*, *> ?: emptyMap<String, Any?>()) { result.success(it) }
                "updateNotification" -> {
                    // Replace only the notification block of the stored config; tracking is not restarted.
                    val n = JsonUtil.fromAny(call.arguments) ?: JSONObject()
                    val cfg = ConfigStore.loadJson(context) ?: JSONObject()
                    cfg.put("notification", n)
                    ConfigStore.save(context, cfg)
                    LocationService.refreshNotification()
                    result.success(true)
                }
                "setNotificationText" -> {
                    LocationService.setNotificationText(
                        call.argument<String>("title"),
                        call.argument<String>("text"),
                        call.argument<Boolean>("clear") == true,
                    )
                    result.success(true)
                }
                "usageDescriptions" -> result.success(mapOf("isIos" to false)) // iOS only
                "stopService" -> {
                    LocationService.stop(context)
                    result.success(true)
                }
                "getConfig" -> result.success(ConfigStore.loadJson(context)?.let { JsonUtil.toMap(it) })
                "isRunning" -> result.success(LocationService.isRunning)
                "healthCheck" -> result.success(health())
                "getLastFix" -> result.success(LocationService.lastFix?.toMap())
                "checkPermission" -> result.success(permissionStatus())
                "requestPermission" -> requestLocation(result)
                "requestBackgroundPermission" -> requestBackground(result)
                "requestNotificationPermission" -> requestNotification(result)
                "checkActivityRecognitionPermission" -> result.success(ActivityMonitor.hasPermission(context))
                "requestActivityRecognitionPermission" -> requestActivityRecognition(result)
                "setLocationPriority" -> result.success(
                    LocationService.setPriority(
                        call.argument<String>("priority") == "balanced",
                        (call.argument<Number>("intervalMs") ?: 0).toLong(),
                        (call.argument<Number>("minDistanceMeters") ?: 0).toFloat(),
                        call.argument<Boolean>("stillProbeBackoffActive"),
                        call.argument<Number>("stillProbeIntervalMs")?.toLong(),
                        call.argument<Boolean>("stillProbeAfterVehicle"),
                    ),
                )
                "setActivityType" -> result.success(true) // iOS only: no-op on Android
                "flushLocations" -> result.success(LocationService.flush())
                "flushQueue" -> result.success(relayCommand("flushQueue", null))
                "networkType" -> result.success(networkType())
                "canScheduleExactAlarms" -> result.success(RestartScheduler.canScheduleExactAlarms(context))
                "openExactAlarmSettings" -> result.success(openExactAlarmSettings())
                // iOS-only: harmless defaults on Android.
                "requestTemporaryFullAccuracy" -> result.success("full")
                "beginBackgroundTask" -> result.success(null)
                "endBackgroundTask" -> result.success(null)
                "calibrateFloor" -> result.success(
                    relayCommand("calibrateFloor", mapOf("floor" to call.argument<Number>("floor")))["accepted"] == true,
                )
                // Battery / OEM: new names + legacy aliases.
                "isBatteryOptimizationIgnored", "isIgnoringBatteryOptimizations" ->
                    result.success(isIgnoringBattery())
                "requestDisableBatteryOptimization", "requestIgnoreBatteryOptimizations" ->
                    result.success(requestIgnoreBattery())
                "getManufacturer" -> result.success(OemHelper.manufacturer())
                "needsOemAutostart" -> result.success(OemHelper.needsCustomAutostart())
                "openOemAutostartSettings" -> result.success(OemHelper.openAutostartSettings(context, ::launch))
                "isOemGuideConfirmed" -> result.success(OemHelper.isGuideConfirmed(context))
                "setOemGuideConfirmed" ->
                    result.success(true.also { OemHelper.setGuideConfirmed(context, call.argument<Boolean>("confirmed") ?: true) })
                "openAppSettings" -> result.success(
                    launch(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}"))),
                )
                "openLocationSettings" -> result.success(launch(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)))
                "sendNow" -> result.success(relayCommand("sendNow", call.arguments))
                "clearQueue" -> result.success(relayCommand("clearQueue", null)["accepted"] == true)
                "backgroundReady" -> {
                    endpoint.isBackground = true
                    EventBus.flushPending()
                    result.success(
                        mapOf(
                            "config" to ConfigStore.loadJson(context)?.let { JsonUtil.toMap(it) },
                            "storageDir" to context.filesDir.absolutePath,
                        ),
                    )
                }
                "publish" -> {
                    val event = call.arguments as? Map<*, *>
                    if (event != null) {
                        if (event["type"] == "sendResult") UploadStats.update(event)
                        @Suppress("UNCHECKED_CAST")
                        EventBus.toUi(event as Map<String, Any?>)
                    }
                    result.success(null)
                }
                "requestIntegrityToken" -> {
                    val project = (call.argument<Number>("cloudProjectNumber"))?.toLong()
                    if (project == null) {
                        result.error("bad_args", "cloudProjectNumber is required", null)
                    } else {
                        IntegrityHelper.request(context, project, call.argument<String>("requestHash")) { token, err ->
                            if (token != null) result.success(token) else result.error("integrity_error", err, null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("native_error", e.message, e.javaClass.name)
        }
    }

    // ---------------------------------------------------------- command relay

    /** UI -> background isolate. Native never uploads itself. */
    private fun relayCommand(command: String, args: Any?): Map<String, Any?> {
        if (!EventBus.backgroundAttached) {
            return mapOf("accepted" to false, "error" to "Background isolate not running (start the service first)")
        }
        val m = HashMap<String, Any?>()
        (args as? Map<*, *>)?.forEach { (k, v) -> m[k.toString()] = v }
        m["type"] = "command"
        m["command"] = command
        EventBus.toBackground(m)
        return mapOf("accepted" to true)
    }

    // ------------------------------------------------------------------- health

    private fun health(): Map<String, Any?> {
        val lm = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        val g = LocationService.gnss
        return mapOf(
            "platform" to "android",
            "isRunning" to LocationService.isRunning,
            "startedAt" to LocationService.startedAt,
            "lastFixAt" to LocationService.lastFixAt,
            "fixCount" to LocationService.fixCount,
            "lastGnssFixAt" to GnssFixClock.last(context),
            "provider" to LocationService.activeProvider,
            "backgroundIsolateRunning" to (BackgroundEngine.isRunning && EventBus.backgroundAttached),
            "imuActive" to LocationService.imuActive,
            "balancedPriority" to LocationService.balancedActive,
            "preset" to ConfigStore.load(context).preset,
            "priority" to ConfigStore.load(context).priority,
            "enableGnssMeasurements" to ConfigStore.load(context).enableGnssMeasurements,
            "canScheduleExactAlarms" to RestartScheduler.canScheduleExactAlarms(context),
            "restartBlocked" to ConfigStore.restartBlocked(context),
            "startBlocked" to LocationService.startBlockReason(context),
            "wifiEnabled" to WifiState.isEnabled(context),
            "wifiScanAvailable" to WifiState.scanAvailable(context),
            "locationBatching" to ConfigStore.load(context).power.locationBatching,
            "barometerActive" to LocationService.baroActive,
            "activityRecognitionPermission" to ActivityMonitor.hasPermission(context),
            "activityRecognitionRegistered" to ActivityMonitor.registered,
            "locationEnabled" to LocationManagerCompat.isLocationEnabled(lm),
            "gpsProviderEnabled" to runCatching { lm.isProviderEnabled(LocationManager.GPS_PROVIDER) }.getOrDefault(false),
            "permission" to permissionStatus(),
            "notificationIconName" to ConfigStore.load(context).notification.iconName,
            "notificationIconResolved" to ConfigStore.load(context).notification.iconName
                ?.takeIf { it.isNotBlank() }?.let { NotificationSupport.resolveRes(context, it) != 0 },
            "notificationLargeIconResolved" to ConfigStore.load(context).notification.largeIconName
                ?.takeIf { it.isNotBlank() }?.let { NotificationSupport.resolveRes(context, it) != 0 },
            "notificationPermission" to NotificationManagerCompat.from(context).areNotificationsEnabled(),
            "ignoringBatteryOptimizations" to isIgnoringBattery(),
            "powerSaveMode" to pm.isPowerSaveMode,
            "wakeLockHeld" to LocationService.wakeLockHeld,
            "fullTrackingActive" to (g?.fullTrackingActive ?: false),
            "measurementsStatus" to g?.measurementsStatus,
            "satellites" to g?.satellites,
            "usedInFix" to g?.usedInFix,
            "hdop" to g?.hdop,
            "cn0Top4" to g?.cn0Top4,
            "queueSize" to UploadStats.queueSize,
            "lastSendAt" to UploadStats.lastSendAt,
            "lastSendStatus" to UploadStats.lastStatus,
            "lastSendError" to UploadStats.lastError,
            "manufacturer" to Build.MANUFACTURER,
            "model" to Build.MODEL,
            "sdkInt" to Build.VERSION.SDK_INT,
        )
    }

    // -------------------------------------------------------------- permissions

    private fun granted(p: String) = ContextCompat.checkSelfPermission(context, p) == PackageManager.PERMISSION_GRANTED

    private fun permissionStatus(): String {
        val fine = granted(Manifest.permission.ACCESS_FINE_LOCATION)
        val coarse = granted(Manifest.permission.ACCESS_COARSE_LOCATION)
        if (!fine && !coarse) {
            val act = activity
            if (act != null && ConfigStore.getFlag(context, FLAG_ASKED_LOCATION) &&
                !ActivityCompat.shouldShowRequestPermissionRationale(act, Manifest.permission.ACCESS_FINE_LOCATION)
            ) return "deniedForever"
            return "denied"
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return "always"
        return if (granted(Manifest.permission.ACCESS_BACKGROUND_LOCATION)) "always" else "whileInUse"
    }

    private fun request(perms: Array<String>, code: Int, result: Result): Boolean {
        val act = activity
        if (act == null) {
            result.error("no_activity", "Permission requests need a foreground Activity", null)
            return false
        }
        if (pendingResult != null) {
            result.error("in_progress", "Another permission request is in progress", null)
            return false
        }
        pendingResult = result
        pendingCode = code
        ActivityCompat.requestPermissions(act, perms, code)
        return true
    }

    private fun requestLocation(result: Result) {
        if (granted(Manifest.permission.ACCESS_FINE_LOCATION)) return result.success(permissionStatus())
        if (request(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION), REQ_LOCATION, result)) {
            ConfigStore.setFlag(context, FLAG_ASKED_LOCATION)
        }
    }

    private fun requestBackground(result: Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || granted(Manifest.permission.ACCESS_BACKGROUND_LOCATION)) {
            return result.success(permissionStatus())
        }
        if (!granted(Manifest.permission.ACCESS_FINE_LOCATION) && !granted(Manifest.permission.ACCESS_COARSE_LOCATION)) {
            return result.success(permissionStatus())
        }
        // Android 11+: the system opens the app's location settings page.
        request(arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION), REQ_BACKGROUND, result)
    }

    private fun requestActivityRecognition(result: Result) {
        if (ActivityMonitor.hasPermission(context)) return result.success(true)
        request(arrayOf(Manifest.permission.ACTIVITY_RECOGNITION), REQ_ACTIVITY, result)
    }

    private fun requestNotification(result: Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU || granted(Manifest.permission.POST_NOTIFICATIONS)) {
            return result.success(true)
        }
        request(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_NOTIFICATION, result)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
        if (requestCode != pendingCode || pendingResult == null) return false
        val r = pendingResult!!
        pendingResult = null
        pendingCode = 0
        when (requestCode) {
            REQ_NOTIFICATION -> r.success(grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
            REQ_ACTIVITY -> {
                val ok = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
                // Register right away if the service is already running.
                if (ok && LocationService.isRunning) LocationService.start(context, LocationService.ACTION_UPDATE)
                r.success(ok)
            }
            else -> r.success(permissionStatus())
        }
        return true
    }

    private fun networkType(): String {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? android.net.ConnectivityManager ?: return "unknown"
        return try {
            val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return "none"
            when {
                caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
                caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
                else -> "unknown"
            }
        } catch (_: Exception) {
            "unknown"
        }
    }

    private fun openExactAlarmSettings(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return false
        val uri = Uri.parse("package:${context.packageName}")
        return launch(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, uri)) ||
            launch(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, uri))
    }

    private fun isIgnoringBattery() = OemHelper.isBatteryOptimizationIgnored(context)

    private fun requestIgnoreBattery() = OemHelper.requestDisableBatteryOptimization(context, ::launch)

    private fun launch(intent: Intent): Boolean = try {
        val act = activity
        if (act != null) act.startActivity(intent) else {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK); context.startActivity(intent)
        }
        true
    } catch (_: Exception) {
        false
    }

    // ------------------------------------------------------------- ActivityAware

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    override fun onDetachedFromActivity() {
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding = null
        activity = null
    }
}
