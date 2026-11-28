package com.abedputra.flutter_get_background_loc

import android.annotation.SuppressLint
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Resource lookup + placeholder rendering shared by the tracking and resume notifications. */
internal object NotificationSupport {
    // Hard reference so shrinkResources cannot strip the bundled monochrome pin
    // (Dart looks it up by the string name `fgbl_ic_location`).
    @Suppress("unused")
    private val bundledPin: Int = R.drawable.fgbl_ic_location

    /** drawable first, then mipmap; 0 when the app has no such resource. */
    @SuppressLint("DiscouragedApi")
    fun resolveRes(ctx: Context, name: String?): Int {
        if (name.isNullOrBlank()) return 0
        for (type in listOf("drawable", "mipmap")) {
            val id = ctx.resources.getIdentifier(name, type, ctx.packageName)
            if (id != 0) return id
        }
        return 0
    }

    /** Small icon: configured resource -> app launcher icon -> system location icon. */
    fun smallIcon(ctx: Context, name: String?): Int =
        resolveRes(ctx, name).takeIf { it != 0 }
            ?: ctx.applicationInfo.icon.takeIf { it != 0 }
            ?: android.R.drawable.ic_menu_mylocation

    /** Large icon bitmap, or null when [name] is unset / missing / cannot be drawn. */
    fun largeIcon(ctx: Context, name: String?): Bitmap? {
        val id = resolveRes(ctx, name)
        if (id == 0) return null
        return runCatching {
            val d = ContextCompat.getDrawable(ctx, id) ?: return null
            if (d is BitmapDrawable && d.bitmap != null) return d.bitmap
            val w = d.intrinsicWidth.takeIf { it > 0 } ?: 128
            val h = d.intrinsicHeight.takeIf { it > 0 } ?: 128
            val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val c = Canvas(bmp)
            d.setBounds(0, 0, w, h)
            d.draw(c)
            bmp
        }.getOrNull()
    }

    fun importance(name: String): Int = when (name) {
        "min" -> NotificationManager.IMPORTANCE_MIN
        "normal" -> NotificationManager.IMPORTANCE_DEFAULT
        "high" -> NotificationManager.IMPORTANCE_HIGH
        else -> NotificationManager.IMPORTANCE_LOW
    }

    @Suppress("DEPRECATION")
    fun priority(name: String): Int = when (name) {
        "min" -> NotificationCompat.PRIORITY_MIN
        "normal" -> NotificationCompat.PRIORITY_DEFAULT
        "high" -> NotificationCompat.PRIORITY_HIGH
        else -> NotificationCompat.PRIORITY_LOW
    }

    fun visibility(name: String): Int = when (name) {
        "public" -> NotificationCompat.VISIBILITY_PUBLIC
        "secret" -> NotificationCompat.VISIBILITY_SECRET
        else -> NotificationCompat.VISIBILITY_PRIVATE
    }

    // Both braces must be escaped: Android ICU throws PatternSyntaxException on an
    // unescaped `}`, which used to crash object init and take the notification down with it.
    private val placeholder by lazy { Regex("\\{(\\w+)\\}") }

    /** Keep in sync with the Dart `NotificationTemplate.render`. */
    fun render(template: String, fix: FixData, mockLabel: String): String {
        fun num(v: Double?, digits: Int, fallback: String = "-") =
            if (v == null || v.isNaN()) fallback else String.format(Locale.US, "%.${digits}f", v)
        val speed = fix.speed
        val values = mapOf(
            "lat" to String.format(Locale.US, "%.6f", fix.latitude),
            "lng" to String.format(Locale.US, "%.6f", fix.longitude),
            "accuracy" to num(fix.accuracy, 0, "0"),
            "speedKmh" to num(speed?.let { it * 3.6 }, 1, "0.0"),
            "speedMs" to num(speed, 1, "0.0"),
            "speedMph" to num(speed?.let { it * 2.2369362921 }, 1, "0.0"),
            "bearing" to num(fix.bearing, 0),
            "altitude" to num(fix.altitude, 0),
            "provider" to (fix.provider ?: "-"),
            "time" to SimpleDateFormat("HH:mm:ss", Locale.US).format(Date(fix.timestamp)),
            "battery" to (fix.batteryLevel?.toString() ?: "-"),
            "satellites" to (fix.satellites?.toString() ?: "-"),
            "used" to (fix.usedInFix?.toString() ?: "-"),
            "mock" to if (fix.isMock) mockLabel else "",
            "mockSuffix" to if (fix.isMock) "  •  $mockLabel" else "",
        )
        return placeholder.replace(template) { values[it.groupValues[1]] ?: it.value }
    }
}

/** A custom `event` notification action was tapped: report it on the status stream. */
class NotificationActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra(EXTRA_ID) ?: return
        EventBus.status("notificationAction", id)
    }

    companion object {
        const val EXTRA_ID = "fgbl_action_id"
    }
}
