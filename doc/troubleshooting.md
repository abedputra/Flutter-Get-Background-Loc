# Field testing, troubleshooting & limitations

## Field testing

Use the example app (`example/`) or your own app. The example shows the filtered position with its
quality, motion and indoor state, the motion stream, heartbeats, `healthCheck()` and the status events
(`priorityChanged`, `stillProbe`, `watchdogRestart`, ...). For deeper checks log `rawLocationStream`,
`filterResultStream` and `rejectedFixStream` in your app.

1. **Open sky**: warm-up done in < 10 s, accuracy 2–5 m, HDOP < 1.5, `usedInFix` ≥ 10.
2. **Urban canyon**: watch `rejectedJump` / `rejectedHdop` / `rejectedSpeedJump`; compare the `raw` and
   filtered tracks (`sendFiltered: false` on one phone).
3. **Doze 30–60 min**: `adb shell dumpsys deviceidle force-idle`, then `unforce`; check that
   `healthCheck().fixCount` grows and `backgroundIsolateRunning = true`.
4. **App closed**: swipe it from recents; the notification stays, data keeps being sent **once** (check the
   server for duplicates).
5. **Hard kill**: `adb shell run-as <pkg> kill -9 <pid>` (debuggable build); the keep-alive alarm should
   bring the service back within `keepAliveMs`.
6. **Offline**: airplane mode for 5 minutes; the queue drains after reconnecting.
7. **Mock GPS**: with a mock-location app `isMock = true`, `mockScore = 1`. Developer options alone must
   show `mock: no`. A phone lying still must not accumulate `imuStationaryButMoved` accusations.
8. **iOS force-quit**: swipe the app away, then move 200–500 m; the app must be relaunched and data
   must flow again.
9. **Drive mode** (0.6.0): drive 2+ minutes; `driveMode` turns on within ~20 s above 15 km/h (immediately with the
   OS `vehicle` activity once above 10 km/h) and stays on through a red light shorter than 60 s. With a
   `RoadSnapper` the payload gains `snapped*` keys; with `driveActivityType` set, iOS keeps updating on
   unmapped roads (check this - see the risk above).
10. **Vendor autostart**: on Xiaomi/Oppo/Vivo/Samsung call `openOemAutostartSettings()`; the vendor
   page must open (otherwise the app-details fallback) and the dialog must not return once confirmed.

## Limitations

- **Force stop** (Settings → Force stop) on Android kills all components until the app is opened
  again. Restart through an alarm / boot can be refused by Android 12+ when the "all the time"
  permission is missing.
- The background isolate contains only this plugin; other plugins cannot be called there.
- If the background isolate fails to start, raw fixes are buffered (max 1000) and
  `healthCheck().warnings` reports it; there is no native upload fallback (deliberately, for the single
  owner).
- The EKF uses position + Doppler speed from the chipset; a position solution from raw
  pseudorange / carrier phase is not implemented (GnssMeasurement is used for quality metrics and the
  speed-uncertainty floor).
- HDOP is computed from satellite azimuth/elevation (single clock-bias approximation); iOS has no HDOP,
  so it always takes the accuracy fallback.
- The IMU heuristic can false-positive when a phone lies still but the GPS fix jumps far (large
  multipath); that is why one layer alone never sets `mockSuspected`. It can false-negative when a
  spoofer also shakes the phone.
- Play Integrity needs Google Play Services + a Cloud project linked in Play Console; the verdict is only
  valid when decoded on the server.
- `uuid` / `seq` only guarantee dedup/order if your server uses them; the 4xx bisect uses a few extra
  requests (≈ 2·log₂ n) when one record is bad; the start pre-check uses process importance
  (`IMPORTANCE_VISIBLE`) as the "app is in the foreground" signal – the OS still decides (failures are
  reported); `wifiOn` is Android only.
- `setAlarmClock` shows an alarm icon; `SCHEDULE_EXACT_ALARM` can be denied by the user (then only
  `restartBlocked` + a tap-to-resume notification). `flushLocations()` on Android is *best effort*
  (asynchronous in Play Services). Batching makes fixes arrive in groups (IMU/GNSS data only on the newest
  fix; motion is only noticed through activity recognition or when the batch arrives, at most
  `maxUpdateDelayCapMs`). `BGAppRefreshTask` cannot be guaranteed to run; a `CLBackgroundActivitySession`
  cannot be created when the app is relaunched in the background.
- **Indoor**: `coarse` / `held` fixes are best-effort estimates, not real GPS; there is no PDR
  dead-reckoning (no heading / step length): the position is held, not predicted. Barometer floors are
  *relative* (weather drift is absorbed slowly, AC / doors can pulse the pressure) and need calibration
  for absolute floor numbers. A large jump agreed on by accurate fixes without IMU motion is still held.
- **iOS**: no satellite / C/N0 / HDOP data (the indoor score uses accuracy and IMU only), `CMAltimeter`
  gives relative altitude since updates started, there is no update interval (balanced = 5 m distance),
  no permanent notification; relaunch after a force-quit relies on SLC / geofence (latency in minutes,
  not seconds); 20 regions per app (the plugin uses one).
