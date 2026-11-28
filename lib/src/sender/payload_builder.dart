import '../models/location_config.dart';
import '../models/location_fix.dart';

/// Builds the JSON body POSTed to your server.
///
/// The native senders (Kotlin/Swift) produce exactly the same keys.
/// Example:
/// ```json
/// {"latitude":48.8584,"longitude":2.2945,"accuracy":4.2,"speed":8.3,
///  "speedKmh":29.9,"bearing":91.0,"isMock":false,"satellites":24,
///  "usedInFix":17,"cn0":31.5,"hdop":0.9,"batteryLevel":80,
///  "timestamp":"2026-11-27T12:00:00.000Z","timestampMs":1795...,
///  "filtered":true,"platform":"android","driverId":"D-01"}
/// ```
class LocationPayloadBuilder {
  const LocationPayloadBuilder._();

  /// Builds the JSON map for [fix]: the enabled [fields] plus [extraFields].
  static Map<String, dynamic> build(
    LocationFix fix, {
    Map<String, dynamic> extraFields = const {},
    PayloadConfig fields = const PayloadConfig(),
  }) {
    final payload = fix.toJson();
    payload['mockReasons'] = fix.mockReasons;
    fields.apply(payload);
    payload.addAll(extraFields);
    return payload;
  }
}
