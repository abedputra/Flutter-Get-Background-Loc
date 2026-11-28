# Benchmarks

## Screenshots: battery vs accuracy

Per-preset runs from our internal test app on **one Android test device**: short sessions (about
5 minutes each), phone stationary and mostly indoors. Results vary a lot by device, sky view, network
and battery gauge, so treat them as an illustration, not a benchmark.

<table>
  <tr>
    <th>Power saver</th>
    <th>Balanced</th>
    <th>High accuracy</th>
  </tr>
  <tr>
    <td><img src="https://raw.githubusercontent.com/abedputra/Flutter-Get-Background-Loc/main/doc/images/battery_power_saver.jpg" width="260" alt="Battery vs accuracy, power saver preset"></td>
    <td><img src="https://raw.githubusercontent.com/abedputra/Flutter-Get-Background-Loc/main/doc/images/battery_balanced.jpg" width="260" alt="Battery vs accuracy, balanced preset"></td>
    <td><img src="https://raw.githubusercontent.com/abedputra/Flutter-Get-Background-Loc/main/doc/images/battery_high_accuracy.jpg" width="260" alt="Battery vs accuracy, high accuracy preset"></td>
  </tr>
</table>

| Preset | Session | Mean current | Drain | Accuracy p50 / p95 (filtered) | Fix rate |
|---|---|---|---|---|---|
| Power saver | 6 min | 266 mA | 5.7 %/h | no fix (indoors, network only) | 0.00 /s |
| Balanced | 5 min | 277 mA | ~6.5 %/h | 1.4 / 16.0 m | 0.17 /s |
| High accuracy | 5 min | 330 mA | ~7.8 %/h | 0.6 / 1.7 m | 1.01 /s |

`~` = estimated from the mean current and the battery capacity (the preset ran for less than the
8 minutes needed for a measured drain). The current includes the screen, which was on during the runs.

## Live accuracy example

The same test app with the balanced preset, phone still: filtered accuracy 1.7 m (raw 3.0 m),
39 of 76 visible satellites used, mean C/N0 23.6 dB-Hz, HDOP 0.5, quality `good` (classified as open sky), no mock-location
signal.

<img src="https://raw.githubusercontent.com/abedputra/Flutter-Get-Background-Loc/main/doc/images/live_accuracy.jpg" width="320" alt="Live accuracy example: filtered 1.7 m, raw 3.0 m, 39/76 satellites, HDOP 0.5">
