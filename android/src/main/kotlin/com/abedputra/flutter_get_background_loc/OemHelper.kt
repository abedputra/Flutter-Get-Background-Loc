package com.abedputra.flutter_get_background_loc

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings

/**
 * OEM background-restriction helpers, written from scratch (no third-party
 * package): standard battery-optimization exemption + vendor autostart pages.
 *
 * Vendors expose NO API to read their autostart state, so we can only open the
 * right page (best effort) and let the Dart side remember that the user said
 * they configured it. Vendor activities are unofficial and change between ROM
 * versions: every candidate is checked with resolveActivity (package
 * visibility comes from the `<queries>` block in the plugin manifest – no
 * QUERY_ALL_PACKAGES) and then started inside try/catch.
 */
object OemHelper {
    enum class Family(val id: String) {
        XIAOMI("xiaomi"), OPPO("oppo"), VIVO("vivo"), HUAWEI("huawei"), SAMSUNG("samsung"),
        ONEPLUS("oneplus"), ASUS("asus"), LETV("letv"), HTC("htc"), NOKIA("nokia"),
        TRANSSION("transsion"), MEIZU("meizu"), OTHER("other"),
    }

    /** `package` to `class`. A class starting with '.' is relative to the package. */
    private fun c(pkg: String, cls: String) = pkg to (if (cls.startsWith(".")) pkg + cls else cls)

    /**
     * Known candidate settings pages per vendor, most specific / newest first.
     * KEEP the packages here in sync with `<queries>` in AndroidManifest.xml.
     */
    private val candidates: Map<Family, List<Pair<String, String>>> = mapOf(
        Family.XIAOMI to listOf(
            c("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"),
            c("com.miui.securitycenter", "com.miui.powercenter.PowerSettings"),
        ),
        Family.OPPO to listOf(
            c("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity"),
            c("com.coloros.safecenter", "com.coloros.safecenter.startupapp.StartupAppListActivity"),
            c("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.FakeActivity"),
            c("com.oplus.safecenter", "com.oplus.safecenter.permission.startup.StartupAppListActivity"),
            c("com.oplus.battery", "com.oplus.powermanager.fuelgaue.PowerUsageModelActivity"),
            c("com.coloros.oppoguardelf", "com.coloros.powermanager.fuelgaue.PowerUsageModelActivity"),
            c("com.oppo.safe", "com.oppo.safe.permission.startup.StartupAppListActivity"),
        ),
        Family.VIVO to listOf(
            c("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"),
            c("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.PurviewTabActivity"),
            c("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity"),
            c("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager"),
            c("com.iqoo.secure", "com.iqoo.secure.safeguard.PurviewTabActivity"),
        ),
        Family.HUAWEI to listOf(
            c("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
            c("com.huawei.systemmanager", "com.huawei.systemmanager.optimize.process.ProtectActivity"),
            c("com.huawei.systemmanager", "com.huawei.systemmanager.appcontrol.activity.StartupAppControlActivity"),
        ),
        Family.SAMSUNG to listOf(
            // Device Care. The real package is "lool" (not "looper").
            c("com.samsung.android.lool", "com.samsung.android.sm.ui.battery.BatteryActivity"),
            c("com.samsung.android.lool", "com.samsung.android.sm.battery.ui.BatteryActivity"),
            c("com.samsung.android.sm", "com.samsung.android.sm.ui.battery.BatteryActivity"),
            c("com.samsung.android.sm_cn", "com.samsung.android.sm.ui.battery.BatteryActivity"),
            c("com.samsung.android.lool", "com.samsung.android.sm.ui.cstyleboard.SmartManagerDashBoardActivity"),
            // Candidate from the original design; unverified (likely absent) – resolveActivity filters it.
            c("com.samsung.android.looper", "com.samsung.android.looper.OverviewActivity"),
        ),
        Family.ONEPLUS to listOf(
            c("com.oneplus.security", "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity"),
            c("com.oplus.battery", "com.oplus.powermanager.fuelgaue.PowerUsageModelActivity"),
        ),
        Family.ASUS to listOf(
            c("com.asus.mobilemanager", "com.asus.mobilemanager.autostart.AutoStartActivity"),
            c("com.asus.mobilemanager", "com.asus.mobilemanager.powersaver.PowerSaverSettings"),
            c("com.asus.mobilemanager", "com.asus.mobilemanager.MainActivity"),
        ),
        Family.LETV to listOf(
            c("com.letv.android.letvsafe", "com.letv.android.letvsafe.AutobootManageActivity"),
        ),
        Family.HTC to listOf(
            c("com.htc.pitroad", "com.htc.pitroad.landingpage.activity.LandingPageActivity"),
        ),
        Family.NOKIA to listOf(
            c("com.evenwell.powersaving.g3", "com.evenwell.powersaving.g3.exception.PowerSaverExceptionActivity"),
        ),
        Family.TRANSSION to listOf(
            c("com.itel.autobootmanager", "com.itel.autobootmanager.activity.AutoBootMgrActivity"),
            c("com.transsion.phonemaster", "com.cyin.himgr.autostart.AutoStartActivity"),
            c("com.transsion.phonemanager", "com.transsion.phonemanager.autostart.AutoStartActivity"),
        ),
        Family.MEIZU to listOf(
            c("com.meizu.safe", "com.meizu.safe.permission.SmartBGActivity"),
        ),
    )

    fun manufacturer(): String = Build.MANUFACTURER.orEmpty().trim().lowercase()

    /** Maps manufacturer + brand (poco/redmi/realme/iqoo... report as brands) to a family. */
    fun family(manufacturer: String = manufacturer(), brand: String = Build.BRAND.orEmpty().lowercase()): Family {
        val s = "$manufacturer $brand"
        return when {
            listOf("xiaomi", "poco", "redmi", "blackshark").any { s.contains(it) } -> Family.XIAOMI
            listOf("oppo", "realme").any { s.contains(it) } -> Family.OPPO
            listOf("vivo", "iqoo").any { s.contains(it) } -> Family.VIVO
            listOf("huawei", "honor").any { s.contains(it) } -> Family.HUAWEI
            s.contains("samsung") -> Family.SAMSUNG
            s.contains("oneplus") -> Family.ONEPLUS
            s.contains("asus") -> Family.ASUS
            listOf("letv", "leeco").any { s.contains(it) } -> Family.LETV
            s.contains("htc") -> Family.HTC
            listOf("nokia", "hmd").any { s.contains(it) } -> Family.NOKIA
            listOf("tecno", "infinix", "itel", "transsion").any { s.contains(it) } -> Family.TRANSSION
            s.contains("meizu") -> Family.MEIZU
            else -> Family.OTHER
        }
    }

    fun needsCustomAutostart(): Boolean = family() != Family.OTHER

    // ---------------------------------------------------- standard battery API

    fun isBatteryOptimizationIgnored(ctx: Context): Boolean {
        val pm = ctx.getSystemService(Context.POWER_SERVICE) as PowerManager
        return pm.isIgnoringBatteryOptimizations(ctx.packageName)
    }

    /**
     * Shows the system "ignore battery optimizations" dialog. Returns true when
     * already exempt or when a settings screen was launched. [start] launches an
     * intent (activity-aware, NEW_TASK fallback).
     */
    @android.annotation.SuppressLint("BatteryLife")
    fun requestDisableBatteryOptimization(ctx: Context, start: (Intent) -> Boolean): Boolean {
        if (isBatteryOptimizationIgnored(ctx)) return true
        val direct = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
            data = Uri.parse("package:${ctx.packageName}")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        if (start(direct)) return true
        // Some ROMs reject the direct dialog: open the full list instead.
        return start(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    // ------------------------------------------------------- vendor autostart

    /** Result of [openAutostartSettings]. `result` is `vendor`, `fallback` or `none`. */
    fun openAutostartSettings(ctx: Context, start: (Intent) -> Boolean): Map<String, Any?> {
        val fam = family()
        val pm = ctx.packageManager
        for ((pkg, cls) in candidates[fam].orEmpty()) {
            val intent = Intent().apply {
                component = ComponentName(pkg, cls)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            val resolvable = try {
                pm.resolveActivity(intent, 0) != null
            } catch (_: Exception) {
                false
            }
            if (!resolvable) continue
            // Exported=false / permission-protected pages throw: try the next candidate.
            if (start(intent)) return result("vendor", fam, "$pkg/$cls")
        }
        val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
            data = Uri.parse("package:${ctx.packageName}")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return if (start(details)) result("fallback", fam, null) else result("none", fam, null)
    }

    private fun result(kind: String, fam: Family, component: String?) = mapOf(
        "result" to kind,
        "manufacturer" to manufacturer(),
        "family" to fam.id,
        "component" to component,
    )

    // ------------------------------------------------------ "user confirmed" flag

    private const val FLAG_OEM_CONFIRMED = "oem_autostart_confirmed"

    fun isGuideConfirmed(ctx: Context) = ConfigStore.getFlag(ctx, FLAG_OEM_CONFIRMED)
    fun setGuideConfirmed(ctx: Context, confirmed: Boolean) = ConfigStore.setFlagValue(ctx, FLAG_OEM_CONFIRMED, confirmed)
}
