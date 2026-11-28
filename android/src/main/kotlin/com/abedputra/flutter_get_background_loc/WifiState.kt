package com.abedputra.flutter_get_background_loc

import android.content.Context
import android.net.wifi.WifiManager
import android.os.Build
import android.os.SystemClock

/**
 * Wi-Fi radio state for the indoor score / health. The fused provider positions
 * with access-point scans, so the radio must be **on** - it does not have to be
 * connected to a network. Cached for a few seconds (binder call per fix otherwise).
 */
internal object WifiState {
    private const val TTL_MS = 10_000L
    @Volatile private var at = 0L
    @Volatile private var enabled: Boolean? = null
    @Volatile private var scan: Boolean? = null

    private fun refresh(ctx: Context) {
        val now = SystemClock.elapsedRealtime()
        if (at != 0L && now - at < TTL_MS) return
        at = now
        try {
            val wm = ctx.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            if (wm == null) {
                enabled = null
                scan = null
                return
            }
            val on = wm.isWifiEnabled
            enabled = on
            // "Wi-Fi scanning" (Settings > Location) lets scans run with the radio off.
            @Suppress("DEPRECATION")
            val always = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                runCatching { wm.isScanAlwaysAvailable }.getOrDefault(false)
            } else {
                runCatching { wm.isScanAlwaysAvailable }.getOrDefault(false)
            }
            scan = on || always
        } catch (_: Exception) {
            // SecurityException when ACCESS_WIFI_STATE was removed by the app.
            enabled = null
            scan = null
        }
    }

    /** Radio on? `null` = unknown. */
    fun isEnabled(ctx: Context): Boolean? {
        refresh(ctx)
        return enabled
    }

    /** Can access points be scanned (radio on, or always-available scanning)? */
    fun scanAvailable(ctx: Context): Boolean? {
        refresh(ctx)
        return scan
    }
}
