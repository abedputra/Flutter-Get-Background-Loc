package com.abedputra.flutter_get_background_loc

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.location.Location
import android.os.BatteryManager
import android.os.Build
import android.os.SystemClock
import android.provider.Settings

/** Fake / mock GPS detection. */
internal object MockDetector {
    data class Result(val isMock: Boolean, val suspected: Boolean, val reasons: List<String>, val devOptions: Boolean?)

    fun check(ctx: Context, loc: Location, usedInFix: Int?, gnssFresh: Boolean): Result {
        val reasons = ArrayList<String>()
        val hard = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            loc.isMock
        } else {
            @Suppress("DEPRECATION")
            loc.isFromMockProvider
        }
        if (hard) reasons.add(if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) "isMock" else "fromMockProvider")
        loc.extras?.let { if (it.getBoolean("mockLocation", false)) reasons.add("extrasMockLocation") }
        var suspected = hard || reasons.isNotEmpty()
        // GPS-provider fix while the receiver reports zero satellites used.
        if (loc.provider == "gps" && gnssFresh && usedInFix == 0) {
            reasons.add("gpsFixWithoutSatellites"); suspected = true
        }
        val dev = runCatching {
            Settings.Global.getInt(ctx.contentResolver, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0) != 0
        }.getOrNull()
        return Result(hard || reasons.contains("extrasMockLocation"), suspected, reasons, dev)
    }
}

/** Battery level, cached for 30 s. */
internal object BatteryInfo {
    private var cachedAt = 0L
    private var level: Int? = null
    private var charging: Boolean? = null

    fun read(ctx: Context): Pair<Int?, Boolean?> {
        val now = SystemClock.elapsedRealtime()
        if (now - cachedAt > 30_000 || level == null) {
            val i: Intent? = ctx.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            if (i != null) {
                val l = i.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
                val s = i.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
                level = if (l >= 0 && s > 0) (l * 100 / s) else null
                val st = i.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
                charging = st == BatteryManager.BATTERY_STATUS_CHARGING || st == BatteryManager.BATTERY_STATUS_FULL
            }
            cachedAt = now
        }
        return Pair(level, charging)
    }
}
