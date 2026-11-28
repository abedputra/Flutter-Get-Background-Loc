/// Accurate background location for Flutter.
///
/// Native (Kotlin/Swift) = location service only (raw fixes, GNSS metrics,
/// IMU, OS mock flags). A headless background Dart isolate owns all
/// filtering (null-safe gating + Kinematic Adaptive EKF), anti-spoofing
/// heuristics and the single HTTP uploader with a persistent offline queue.
library;

import 'package:flutter/widgets.dart';

import 'src/background/background_runtime.dart';
import 'src/snap/road_snapper.dart';

export 'src/background/background_runtime.dart';
export 'src/filter/adaptive_ekf.dart' show AdaptiveKinematicEkf, EkfStep, VehicleModel;
export 'src/filter/location_filter_engine.dart';
export 'src/flutter_get_background_loc_base.dart';
export 'src/geo.dart' show haversineMeters, bearingDegrees;
export 'src/mock/mock_heuristics.dart';
export 'src/models/gnss_warmup.dart';
export 'src/models/indoor_state.dart';
export 'src/models/location_config.dart';
export 'src/models/tracking_preset.dart';
export 'src/models/notification_config.dart';
export 'src/models/location_fix.dart';
export 'src/models/motion_models.dart';
export 'src/models/status_models.dart';
export 'src/motion/drive_mode_detector.dart';
export 'src/motion/motion_tracker.dart';
export 'src/snap/road_snapper.dart';
export 'src/baro/barometer_tracker.dart' show BarometerTracker;
export 'src/indoor/indoor_scorer.dart' show IndoorScorer;
export 'src/oem/oem_background_helper.dart';
export 'src/permission/background_disclosure.dart';
export 'src/permission/permission_flow.dart';
export 'src/oem/oem_models.dart';
export 'src/pipeline/location_pipeline.dart';
export 'src/platform/flutter_get_background_loc_platform.dart';
export 'src/sender/location_uploader.dart'
    show
        LocationUploader,
        HttpPoster,
        NetworkTypeProvider,
        FlushGuard,
        KeepAliveHttpPoster,
        sharedHttpPoster,
        oneShotHttpPoster,
        defaultHttpPoster;
export 'src/sender/payload_builder.dart';
export 'src/sender/persistent_queue.dart';
export 'src/sender/sequence_counter.dart';
export 'src/util/uuid.dart';

/// Entry point of the headless background engine. Started natively by the
/// Android LocationService / iOS LocationTracker – do not call it yourself.
@pragma('vm:entry-point')
Future<void> flutterGetBackgroundLocBackgroundMain() => runFlutterGetBackgroundLoc();

/// Runs the background runtime. Call this from your own entry point (see
/// `LocationConfig.backgroundEntrypoint`) to plug custom objects - currently a
/// [RoadSnapper] - into the background isolate.
Future<void> runFlutterGetBackgroundLoc({RoadSnapper? roadSnapper}) async {
  WidgetsFlutterBinding.ensureInitialized();
  // NOTE: no DartPluginRegistrant.ensureInitialized() here. The engine that runs
  // this entry point is a root isolate created natively (headless FlutterEngine);
  // Flutter registers plugins itself (Android: FlutterEngine constructor, iOS:
  // BackgroundEngine) and calling it from a root isolate can crash in release.
  await BackgroundRuntime(roadSnapper: roadSnapper).start();
}
