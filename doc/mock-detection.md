# Mock-location detection


No `QUERY_ALL_PACKAGES`, no third-party packages. Combined score `mockScore = 1 − Π(1 − wᵢ)`:

| Reason (`mockReasons`) | Weight | Source |
|---|---|---|
| `isMock` / `isFromMockProvider` / `isSimulatedBySoftware` | 1.0 | OS flag (**hard evidence**) |
| `imuStationaryButMoved` | 0.6 | Position moved > 10 m (and > accuracy) while the IMU says still. Suppressed (reason `indoorDrift`, score 0) when the jump is < `driftAccuracyFactor` (3) × accuracy, or the sky view is poor (`indoorScore ≥ 0.3`) and the jump is < `indoorDriftMaxMeters` |
| `teleport` | 0.5 | Implied speed > 300 km/h |
| native heuristic (e.g. a GPS fix with 0 satellites, accessory source) | 0.4 | native |
| `developerOptions` | 0.05 | hint only, **never counts as a signal** |

`mockSuspected` is `true` only for an **OS mock flag**, or for heuristics when `mockScore ≥
suspectThreshold` (0.5) **and** at least `minIndependentSignals` (2) different heuristic layers fired.
A single noisy cue (for example GNSS multipath wander next to a window while the phone lies still)
never accuses an honest user, and developer options alone never flag anything. Use
`fix.mockByOsFlag` (hard) and `fix.mockByHeuristics` (soft) to tell them apart in your UI.

IMU: Android `TYPE_LINEAR_ACCELERATION` (fallback: accelerometer + low-pass), iOS
`CMDeviceMotion.userAcceleration`, 20 Hz, RMS per fix interval (`imuRms`, `imuSamples`).

```dart
LocationConfig(
  enableImu: true,
  mock: MockConfig(
    enabled: true,                 // false = no mock info at all
    imuStationaryRms: 0.15,        // m/s² – below this the phone counts as still
    minImuSamples: 5,
    minDisplacementMeters: 10,
    teleportSpeedKmh: 300,
    suspectThreshold: 0.5,
    minIndependentSignals: 2,
  ),
)
```

### Play Integrity (Android)

```dart
final token = await bgLocation.requestIntegrityToken(
  cloudProjectNumber: 123456789012,   // your Google Cloud project number
  requestHash: sha256OfRequest,       // optional, binds the token to a request
);
// Send the token to your server.
```

Uses the *standard request* of `com.google.android.play:integrity` (provider cached). **Decode the
verdict on your server** (`playintegrity.googleapis.com/v1/<package>:decodeIntegrityToken` with a
service account); never trust a decision made on the device. Check `appIntegrity`, `deviceIntegrity`
(`MEETS_DEVICE_INTEGRITY`) and `requestDetails.requestHash`. On iOS the method throws
`PlatformException(code: 'unsupported')` (use App Attest / DeviceCheck).
