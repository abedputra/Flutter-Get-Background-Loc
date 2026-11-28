# Upload, payload & server

## Example payload

```json
{
  "latitude": 48.8583701, "longitude": 2.2944813,
  "accuracy": 3.8, "verticalAccuracy": 5.1, "altitude": 42.0,
  "speed": 8.33, "speedKmh": 30.0, "speedAccuracy": 0.4,
  "bearing": 91.5, "provider": "fused", "platform": "android",
  "isMock": false, "mockSuspected": false, "mockScore": 0.0, "mockReasons": [],
  "developerOptionsEnabled": false,
  "satellites": 31, "usedInFix": 19, "cn0": 33.2, "hdop": 0.8,
  "validMeasurements": 22, "measurementCn0": 34.0, "pseudorangeRateUncertainty": 0.12,
  "fullTracking": true, "imuRms": 0.84, "imuSamples": 20,
  "quality": "good", "ageMs": 0, "indoorLikely": false, "indoorScore": 0.0, "indoorReasons": [],
  "motionState": "moving", "activity": "walking", "stationary": false,
  "pressureHpa": 1009.8, "relativeAltitude": 0.0, "floorChange": 0, "floor": null,
  "verticalMotion": "none", "verticalSpeed": 0.0,
  "batteryLevel": 81, "isCharging": false, "wifiOn": true,
  "filtered": true, "rawLatitude": 48.8583732, "rawLongitude": 2.2944790, "rawAccuracy": 4.1,
  "timestamp": "2026-11-27T12:00:00.000Z", "timestampMs": 1795780800000,
  "uuid": "c6f6f49c-a54d-4bdd-8843-b9fafe795cae", "seq": 1,
  "driverId": "D-01"
}
```

`batchSize > 1` sends a JSON array. A 2xx response = success; 4xx (except 408/429) = dropped;
anything else / network errors = stays in the queue (`flutter_get_background_loc_queue.jsonl` in the
app data directory) and is retried (`retryBaseMs` × 2ⁿ + jitter, max `retryMaxMs`). Which groups of
fields are written is configurable (`SendConfig.payload`, see [Features & configuration](configuration.md)).

## Corruption-proof queue
- On load, **every line** of the queue file (`flutter_get_background_loc_queue.jsonl`) is `jsonDecode`d and
  must be a JSON object. Corrupt / torn lines (process died mid-write, disk full) are **discarded and
  counted**: status `queueCorrupt` + `LocationUploader.corruptLines`; the file is rewritten clean
  (temp file + atomic `rename`), and a missing trailing newline is repaired so the next append does not
  glue onto a torn line.
- Writes: appends are flushed, rewrites are atomic.
- **4xx bisect.** When the server answers 4xx (except 408/429) for a batch, the batch is split in two and
  each half retried (recursively) so **only the bad record(s)** are dropped; the rest is delivered.
  `SendResult.sentCount` / `droppedCount` report the outcome. A transient failure (5xx, timeout) while
  splitting stops the process and leaves the undelivered records in the queue.

## `uuid` + `seq` on every payload (server-side dedup & ordering)
`SendConfig.recordIds` (default `true`) adds to **every** record:

| Field  | Content |
|--------|-----|
| `uuid` | Random UUID v4 (`Random.secure`, no package), created **once** when the record enters the queue |
| `seq`  | A persisted, monotonically increasing integer (`<queue>.seq`; saved in blocks of 100 so it never goes backwards after a crash, gaps are allowed) |

Retries, re-sent batches after a timeout and restarts carry the **same** `uuid`/`seq`. Your server should:
1. **Dedup**: a unique index on `uuid` (`INSERT … ON CONFLICT (uuid) DO NOTHING`) and answer 2xx for duplicates.
2. **Order**: store `seq` (and `timestampMs`) and `ORDER BY seq` – OS batching / Wi-Fi-only makes requests
   arrive late or out of order. `seq` only grows per installation (it restarts from 1 if the app data is
   cleared); combine it with a device id / `driverId`.
3. Answer **4xx only for records that are really invalid** (they will be dropped); 5xx/429 are retried.

## Upload batching
```dart
SendConfig(
  url: '...',
  syncThreshold: 10,        // wait for >= 10 fixes; one request = JSON array (max(batchSize, syncThreshold))
  maxSyncLatencyMs: 120000, // but also send when the oldest fix is this old
  wifiOnly: true,           // Wi-Fi/ethernet only (queue keeps growing on cellular)
  disableOnCellular: false, // or: never on a cellular network
  stillOnlyIfMoved: true,   // while STILL: enqueue only when moved > stillMoveMeters (25 m)
  stillHeartbeatMs: 300000, //   or when the "heartbeat" is due
  keepAlive: true,          // one HttpClient is reused (HTTP keep-alive)
)
```
The queue is flushed **immediately** on a motion-state change, on a manual `sendLocation()` and via
`flushQueue()`. `wifiOnly` / `disableOnCellular` use `ConnectivityManager` (Android) and
`NWPathMonitor` (iOS); a blocked manual send returns a `SendResult` with the reason.

Uploads are sent with an explicit `Content-Length` (no chunked encoding): many servers and proxies
read a chunked body as empty (found on a real device in 0.5.2).
