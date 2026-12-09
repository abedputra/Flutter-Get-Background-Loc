import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'flutter_get_background_loc_platform.dart';

/// [FlutterGetBackgroundLocPlatform] implementation that talks to the native side over method / event channels.
class MethodChannelFlutterGetBackgroundLoc extends FlutterGetBackgroundLocPlatform {
  /// The method channel used to call native code.
  @visibleForTesting
  final methodChannel = const MethodChannel('flutter_get_background_loc/methods');

  /// The event channel carrying native events (fixes, status, send results).
  @visibleForTesting
  final eventChannel = const EventChannel('flutter_get_background_loc/events');

  Stream<Map<dynamic, dynamic>>? _events;

  @override
  Stream<Map<dynamic, dynamic>> get events => _events ??= eventChannel
      .receiveBroadcastStream()
      .where((e) => e is Map)
      .map((e) => e as Map<dynamic, dynamic>);

  Future<T> _call<T>(String method, T fallback, [Object? args]) async =>
      (await methodChannel.invokeMethod<T>(method, args)) ?? fallback;

  @override
  Future<bool> startService(Map<String, dynamic> config) => _call('startService', false, config);
  @override
  Future<bool> stopService() => _call('stopService', false);
  @override
  Future<bool> updateConfig(Map<String, dynamic> config) => _call('updateConfig', false, config);
  @override
  Future<bool> applyPreset(Map<String, dynamic> config) async {
    try {
      return await _call('applyPreset', false, config);
    } on MissingPluginException {
      return updateConfig(config); // platform without the in-place path (iOS)
    }
  }

  @override
  Future<Map<dynamic, dynamic>> warmUpGnss(Map<String, dynamic> args) async {
    try {
      return (await methodChannel.invokeMethod<Map>('warmUpGnss', args)) ?? const {};
    } on MissingPluginException {
      return const {
        'success': false,
        'reason': 'unsupported',
        'message': 'Native side has no warm-up',
      };
    }
  }

  @override
  Future<bool> updateNotification(Map<String, dynamic> notification) =>
      _call('updateNotification', false, notification);
  @override
  Future<bool> setNotificationText(Map<String, dynamic> args) =>
      _call('setNotificationText', false, args);
  @override
  Future<Map<dynamic, dynamic>> usageDescriptions() => _call<Map>('usageDescriptions', const {});
  @override
  Future<Map<dynamic, dynamic>?> getConfig() => methodChannel.invokeMethod<Map>('getConfig');
  @override
  Future<bool> isRunning() => _call('isRunning', false);
  @override
  Future<Map<dynamic, dynamic>> healthCheck() => _call<Map>('healthCheck', const {});
  @override
  Future<Map<dynamic, dynamic>?> getLastFix() => methodChannel.invokeMethod<Map>('getLastFix');
  @override
  Future<String> checkPermission() => _call('checkPermission', 'unknown');
  @override
  Future<String> requestPermission() => _call('requestPermission', 'unknown');
  @override
  Future<String> requestBackgroundPermission() => _call('requestBackgroundPermission', 'unknown');
  @override
  Future<bool> requestNotificationPermission() => _call('requestNotificationPermission', false);
  @override
  Future<bool> isIgnoringBatteryOptimizations() => _call('isBatteryOptimizationIgnored', false);
  @override
  Future<bool> requestIgnoreBatteryOptimizations() =>
      _call('requestDisableBatteryOptimization', false);
  @override
  Future<String> getManufacturer() => _call('getManufacturer', 'unknown');
  @override
  Future<bool> needsOemAutostart() => _call('needsOemAutostart', false);
  @override
  Future<Map<dynamic, dynamic>> openOemAutostartSettings() =>
      _call<Map>('openOemAutostartSettings', const {'result': 'none'});
  @override
  Future<bool> isOemGuideConfirmed() => _call('isOemGuideConfirmed', false);
  @override
  Future<bool> setOemGuideConfirmed(bool confirmed) =>
      _call('setOemGuideConfirmed', false, {'confirmed': confirmed});
  @override
  Future<bool> openAppSettings() => _call('openAppSettings', false);
  @override
  Future<bool> openLocationSettings() => _call('openLocationSettings', false);
  @override
  Future<bool> checkActivityRecognitionPermission() =>
      _call('checkActivityRecognitionPermission', false);
  @override
  Future<bool> requestActivityRecognitionPermission() =>
      _call('requestActivityRecognitionPermission', false);
  @override
  Future<bool> setLocationPriority(
    String priority,
    int intervalMs, {
    double minDistanceMeters = 0,
    String? iosAccuracy,
    bool? stillProbeBackoffActive,
    int? stillProbeIntervalMs,
    bool? stillProbeAfterVehicle,
  }) => _call('setLocationPriority', false, {
    'priority': priority,
    'intervalMs': intervalMs,
    'minDistanceMeters': minDistanceMeters,
    'iosAccuracy': iosAccuracy,
    'stillProbeBackoffActive': ?stillProbeBackoffActive,
    'stillProbeIntervalMs': ?stillProbeIntervalMs,
    'stillProbeAfterVehicle': ?stillProbeAfterVehicle,
  });
  @override
  Future<bool> setActivityType(String activityType) =>
      _call('setActivityType', false, {'activityType': activityType});
  @override
  Future<bool> flushLocations() => _call('flushLocations', false);
  @override
  Future<String> networkType() => _call('networkType', 'unknown');
  @override
  Future<int?> beginBackgroundTask() => methodChannel.invokeMethod<int>('beginBackgroundTask');
  @override
  Future<void> endBackgroundTask(int id) =>
      methodChannel.invokeMethod('endBackgroundTask', {'id': id});
  @override
  Future<bool> canScheduleExactAlarms() => _call('canScheduleExactAlarms', true);
  @override
  Future<bool> openExactAlarmSettings() => _call('openExactAlarmSettings', false);
  @override
  Future<String> requestTemporaryFullAccuracy(String purposeKey) =>
      _call('requestTemporaryFullAccuracy', 'full', {'purposeKey': purposeKey});
  @override
  Future<bool> flushQueue() async =>
      ((await methodChannel.invokeMethod<Map>('flushQueue')) ?? const {})['accepted'] == true;
  @override
  Future<bool> calibrateFloor(int floor) => _call('calibrateFloor', false, {'floor': floor});
  @override
  Future<Map<dynamic, dynamic>> sendNow(Map<String, dynamic> args) =>
      _call<Map>('sendNow', const {}, args);
  @override
  Future<bool> clearQueue() => _call('clearQueue', false);
  @override
  Future<Map<dynamic, dynamic>> backgroundReady() => _call<Map>('backgroundReady', const {});
  @override
  Future<void> publish(Map<String, dynamic> event) => methodChannel.invokeMethod('publish', event);
  @override
  Future<String> requestIntegrityToken(int cloudProjectNumber, String? requestHash) async =>
      (await methodChannel.invokeMethod<String>('requestIntegrityToken', {
        'cloudProjectNumber': cloudProjectNumber,
        'requestHash': requestHash,
      }))!;
}
