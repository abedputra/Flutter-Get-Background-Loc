package com.abedputra.flutter_get_background_loc

/**
 * Decision table for the Android still/balanced silence probe alarm (0.13.4).
 *
 * The alarm is delivered to [StillProbeReceiver], not by starting
 * [LocationService] directly. Starting the service cold from AlarmManager
 * skipped [android.app.Service.startForeground] and could be killed on
 * Android 8+ if the process had died.
 *
 * This object has no Android imports so the table can be mirrored by a Dart
 * contract test (`test/still_probe_entry_test.dart`).
 */
internal object StillProbeEntry {
    enum class Action {
        /** The foreground service is already up: deliver ACTION_STILL_PROBE to it. */
        RUN_ON_RUNNING_SERVICE,

        /** Tracking should still be running but the process died: start the FGS
         *  (which calls startForeground first) and then run the probe. */
        RESTART_FOREGROUND_AND_PROBE,

        /** The user stopped tracking: do not start the service. */
        IGNORE,
    }

    /**
     * @param serviceRunning [LocationService.isRunning]
     * @param wasRunning [ConfigStore.wasRunning] — the sticky "tracking should be on" flag
     */
    fun decide(serviceRunning: Boolean, wasRunning: Boolean): Action = when {
        serviceRunning -> Action.RUN_ON_RUNNING_SERVICE
        wasRunning -> Action.RESTART_FOREGROUND_AND_PROBE
        else -> Action.IGNORE
    }
}
