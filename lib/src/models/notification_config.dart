import 'location_fix.dart';

/// Importance of the notification channel (Android 8+).
///
/// Android freezes a channel's importance after it was first created: to apply
/// a different importance on a device that already ran the app, also change
/// [NotificationConfig.channelId].
enum NotificationImportance {
  /// No sound, hidden in the status bar (`IMPORTANCE_MIN`).
  min,

  /// No sound, shown in the status bar (`IMPORTANCE_LOW`). The default.
  low,

  /// Makes a sound (`IMPORTANCE_DEFAULT`). Not recommended for a tracker.
  normal,

  /// Pops up as a heads-up notification (`IMPORTANCE_HIGH`).
  high;

  /// Parses an importance name; unknown values give the default.
  static NotificationImportance parse(Object? v) => NotificationImportance.values.firstWhere(
    (e) => e.name == v,
    orElse: () => NotificationImportance.low,
  );
}

/// Lock-screen visibility of the notification.
enum NotificationVisibility {
  /// Show everything.
  public,

  /// Hide the content on a secure lock screen (Android default).
  private,

  /// Show nothing at all.
  secret;

  /// Parses a visibility name; unknown values give the default.
  static NotificationVisibility parse(Object? v) => NotificationVisibility.values.firstWhere(
    (e) => e.name == v,
    orElse: () => NotificationVisibility.private,
  );
}

/// What a tap on the notification body does.
enum NotificationTapAction {
  /// Bring the app to the foreground (launcher intent). The default.
  openApp,

  /// Open [NotificationConfig.tapDeepLink] (`ACTION_VIEW`).
  deepLink,

  /// Do nothing.
  none;

  /// Parses a tap action name; unknown values give the default.
  static NotificationTapAction parse(Object? v) => NotificationTapAction.values.firstWhere(
    (e) => e.name == v,
    orElse: () => NotificationTapAction.openApp,
  );
}

/// Behaviour of a notification action button.
enum NotificationActionType {
  /// Stop tracking (and remove the notification).
  stop,

  /// Bring the app to the foreground. The action id is passed to the launch
  /// intent as the string extra `fgbl_action`.
  openApp,

  /// Open [NotificationAction.uri] (`ACTION_VIEW`).
  deepLink,

  /// Emit status `notificationAction` (message = the action [NotificationAction.id])
  /// on [FlutterGetBackgroundLoc.statusStream] without opening the app.
  event;

  /// Parses an action type name; unknown values give the default.
  static NotificationActionType parse(Object? v) => NotificationActionType.values.firstWhere(
    (e) => e.name == v,
    orElse: () => NotificationActionType.event,
  );
}

/// One button below the notification text (Android shows at most 3).
class NotificationAction {
  /// Creates a NotificationAction.
  const NotificationAction({
    required this.id,
    required this.label,
    this.type = NotificationActionType.event,
    this.uri,
    this.iconName,
  });

  /// A button that stops tracking.
  const NotificationAction.stop({String label = 'Stop', String id = 'stop'})
    : this(id: id, label: label, type: NotificationActionType.stop);

  /// A button that opens the app.
  const NotificationAction.openApp({required String label, String id = 'open'})
    : this(id: id, label: label, type: NotificationActionType.openApp);

  /// A button that opens [uri] (deep link or web page).
  const NotificationAction.deepLink({
    required String label,
    required String uri,
    String id = 'link',
  }) : this(id: id, label: label, type: NotificationActionType.deepLink, uri: uri);

  /// A button that only reports [id] on the status stream.
  const NotificationAction.event({required String id, required String label})
    : this(id: id, label: label, type: NotificationActionType.event);

  /// Identifier reported on the status stream / launch intent.
  final String id;

  /// Button label.
  final String label;

  /// What the button does.
  final NotificationActionType type;

  /// Target of [NotificationActionType.deepLink].
  final String? uri;

  /// Optional drawable/mipmap resource name for the button icon (rarely
  /// shown by modern Android versions).
  final String? iconName;

  /// Serializes this NotificationAction to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'id': id,
    'label': label,
    'type': type.name,
    'uri': uri,
    'iconName': iconName,
  };

  /// Builds a NotificationAction from a map; missing keys keep their defaults.
  factory NotificationAction.fromMap(Map<dynamic, dynamic> m) => NotificationAction(
    id: m['id'] as String? ?? '',
    label: m['label'] as String? ?? '',
    type: NotificationActionType.parse(m['type']),
    uri: m['uri'] as String?,
    iconName: m['iconName'] as String?,
  );

  @override
  bool operator ==(Object other) =>
      other is NotificationAction &&
      other.id == id &&
      other.label == label &&
      other.type == type &&
      other.uri == uri &&
      other.iconName == iconName;

  @override
  int get hashCode => Object.hash(id, label, type, uri, iconName);
}

/// Placeholder engine for [NotificationConfig.liveTextTemplate] /
/// [NotificationConfig.liveTitleTemplate]. The Android service uses the same
/// rules natively; this Dart twin lets you preview a template in your UI.
///
/// Placeholders: `{lat}` `{lng}` `{accuracy}` (m) `{speedKmh}` `{speedMs}`
/// `{speedMph}` `{bearing}` `{altitude}` (m) `{provider}` `{time}` (HH:mm:ss)
/// `{battery}` (%) `{satellites}` `{used}` `{mock}` (the mock label, or empty)
/// `{mockSuffix}` (`  •  <label>` when mock, else empty). Unknown placeholders
/// are left untouched.
class NotificationTemplate {
  const NotificationTemplate._();

  /// Raw fix text before the default template was customised.
  static const defaultLiveText = '{lat}, {lng}  ±{accuracy} m  •  {speedKmh} km/h{mockSuffix}';

  /// Substitutes the `{...}` placeholders of [template] with values of [fix].
  static String render(String template, LocationFix fix, {String mockLabel = 'FAKE GPS'}) {
    String dec(double? v, int digits, {String fallback = '-'}) =>
        v == null || v.isNaN ? fallback : v.toStringAsFixed(digits);
    final speed = fix.speed;
    final t = fix.timestamp.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    final values = <String, String>{
      'lat': fix.latitude.toStringAsFixed(6),
      'lng': fix.longitude.toStringAsFixed(6),
      'accuracy': dec(fix.accuracy, 0, fallback: '0'),
      'speedKmh': dec(speed == null ? null : speed * 3.6, 1, fallback: '0.0'),
      'speedMs': dec(speed, 1, fallback: '0.0'),
      'speedMph': dec(speed == null ? null : speed * 2.2369362921, 1, fallback: '0.0'),
      'bearing': dec(fix.bearing, 0),
      'altitude': dec(fix.altitude, 0),
      'provider': fix.provider ?? '-',
      'time': '${two(t.hour)}:${two(t.minute)}:${two(t.second)}',
      'battery': fix.batteryLevel?.toString() ?? '-',
      'satellites': fix.satellites?.toString() ?? '-',
      'used': fix.usedInFix?.toString() ?? '-',
      'mock': fix.isMock ? mockLabel : '',
      'mockSuffix': fix.isMock ? '  •  $mockLabel' : '',
    };
    return template.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) => values[m[1]] ?? m[0]!);
  }
}

/// The persistent notification of the Android foreground service.
///
/// Every field is optional; the defaults reproduce the behaviour of earlier
/// versions. iOS has no persistent notification (it shows the blue status-bar
/// indicator instead), so this class only affects Android.
///
/// Change it while tracking with [FlutterGetBackgroundLoc.updateNotification].
class NotificationConfig {
  /// Creates a NotificationConfig.
  const NotificationConfig({
    this.title = 'Location tracking active',
    this.text = 'Your location is being recorded in the background',
    this.channelId = 'flutter_get_background_loc',
    this.channelName = 'Background location',
    this.iconName,
    this.showLiveDetails = true,
    this.showStopAction = true,
    this.stopActionLabel = 'Stop',
    this.repostOnDismiss = true,
    this.locationDisabledText = 'Location is off - turn on GPS so tracking can continue',
    this.channelDescription,
    this.importance = NotificationImportance.low,
    this.visibility = NotificationVisibility.private,
    this.color,
    this.colorized = false,
    this.largeIconName,
    this.subText,
    this.bigText = false,
    this.showTimestamp,
    this.showBadge = false,
    this.ongoing = true,
    this.liveTextTemplate,
    this.liveTitleTemplate,
    this.mockLabel = 'FAKE GPS',
    this.liveUpdateIntervalMs = 5000,
    this.tapAction = NotificationTapAction.openApp,
    this.tapDeepLink,
    this.actions,
  });

  /// Notification title.
  final String title;

  /// Body text shown until the first fix (and always when [showLiveDetails] is false).
  final String text;

  /// Channel id. Changing it creates a new channel (needed to apply a new [importance]).
  final String channelId;

  /// Channel name shown in the system notification settings.
  final String channelName;

  /// Small status-bar icon: a drawable/mipmap resource NAME of your Android app
  /// (e.g. `ic_stat_location`; the plugin also ships `fgbl_ic_location`). It
  /// must be a white-on-transparent silhouette to look right. When it cannot
  /// be found the app launcher icon is used and an `error` event
  /// `notificationIconMissing` is emitted.
  final String? iconName;

  /// Replace [text] with the latest fix (see [liveTextTemplate]).
  final bool showLiveDetails;

  /// Show a Stop button. Ignored when [actions] is set.
  final bool showStopAction;

  /// Label of the Stop action button.
  final String stopActionLabel;

  /// Android 14+ lets users swipe away the foreground-service notification:
  /// re-post it right away (and emit status `notificationDismissed`).
  final bool repostOnDismiss;

  /// Text shown while device location is switched off.
  final String locationDisabledText;

  /// Description shown under the channel in the system settings.
  final String? channelDescription;

  /// Channel importance (applied the first time the channel is created).
  final NotificationImportance importance;

  /// Lock-screen visibility.
  final NotificationVisibility visibility;

  /// Accent colour as ARGB int (e.g. `Colors.teal.toARGB32()`).
  final int? color;

  /// Tint the whole notification with [color] (Android shows it only while
  /// the notification belongs to a foreground service).
  final bool colorized;

  /// Large icon (drawable/mipmap resource NAME) shown at the right of the
  /// notification. A missing resource is ignored (event `notificationIconMissing`).
  final String? largeIconName;

  /// Small line next to the app name in the notification header.
  final String? subText;

  /// Expand a long body text instead of truncating it to one line.
  final bool bigText;

  /// Show (true) / hide (false) the timestamp; null keeps the system default.
  final bool? showTimestamp;

  /// Allow an app-icon badge for this channel.
  final bool showBadge;

  /// Keep the notification pinned. Android 14+ lets users dismiss it anyway.
  final bool ongoing;

  /// Template of the live body text, e.g. `'{speedKmh} km/h · ±{accuracy} m'`.
  /// See [NotificationTemplate] for the placeholders. null = the built-in
  /// format ([NotificationTemplate.defaultLiveText]).
  final String? liveTextTemplate;

  /// Template of the title while a fix is available (null = [title]).
  final String? liveTitleTemplate;

  /// Value of `{mock}` / `{mockSuffix}` when the fix is flagged as mock.
  final String mockLabel;

  /// Minimum time between two live updates (minimum 1000 ms).
  final int liveUpdateIntervalMs;

  /// What a tap on the notification does.
  final NotificationTapAction tapAction;

  /// Target of [NotificationTapAction.deepLink].
  final String? tapDeepLink;

  /// Custom action buttons (max 3). null = the legacy Stop button controlled
  /// by [showStopAction]; an empty list = no buttons at all.
  final List<NotificationAction>? actions;

  /// The built-in live text format is the default one.
  String get effectiveLiveTextTemplate => liveTextTemplate ?? NotificationTemplate.defaultLiveText;

  /// A copy with the given fields replaced.
  NotificationConfig copyWith({
    String? title,
    String? text,
    String? channelId,
    String? channelName,
    String? iconName,
    bool? showLiveDetails,
    bool? showStopAction,
    String? stopActionLabel,
    bool? repostOnDismiss,
    String? locationDisabledText,
    String? channelDescription,
    NotificationImportance? importance,
    NotificationVisibility? visibility,
    int? color,
    bool? colorized,
    String? largeIconName,
    String? subText,
    bool? bigText,
    bool? showTimestamp,
    bool? showBadge,
    bool? ongoing,
    String? liveTextTemplate,
    String? liveTitleTemplate,
    String? mockLabel,
    int? liveUpdateIntervalMs,
    NotificationTapAction? tapAction,
    String? tapDeepLink,
    List<NotificationAction>? actions,
  }) => NotificationConfig(
    title: title ?? this.title,
    text: text ?? this.text,
    channelId: channelId ?? this.channelId,
    channelName: channelName ?? this.channelName,
    iconName: iconName ?? this.iconName,
    showLiveDetails: showLiveDetails ?? this.showLiveDetails,
    showStopAction: showStopAction ?? this.showStopAction,
    stopActionLabel: stopActionLabel ?? this.stopActionLabel,
    repostOnDismiss: repostOnDismiss ?? this.repostOnDismiss,
    locationDisabledText: locationDisabledText ?? this.locationDisabledText,
    channelDescription: channelDescription ?? this.channelDescription,
    importance: importance ?? this.importance,
    visibility: visibility ?? this.visibility,
    color: color ?? this.color,
    colorized: colorized ?? this.colorized,
    largeIconName: largeIconName ?? this.largeIconName,
    subText: subText ?? this.subText,
    bigText: bigText ?? this.bigText,
    showTimestamp: showTimestamp ?? this.showTimestamp,
    showBadge: showBadge ?? this.showBadge,
    ongoing: ongoing ?? this.ongoing,
    liveTextTemplate: liveTextTemplate ?? this.liveTextTemplate,
    liveTitleTemplate: liveTitleTemplate ?? this.liveTitleTemplate,
    mockLabel: mockLabel ?? this.mockLabel,
    liveUpdateIntervalMs: liveUpdateIntervalMs ?? this.liveUpdateIntervalMs,
    tapAction: tapAction ?? this.tapAction,
    tapDeepLink: tapDeepLink ?? this.tapDeepLink,
    actions: actions ?? this.actions,
  );

  /// Serializes this NotificationConfig to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'title': title,
    'text': text,
    'channelId': channelId,
    'channelName': channelName,
    'iconName': iconName,
    'showLiveDetails': showLiveDetails,
    'showStopAction': showStopAction,
    'stopActionLabel': stopActionLabel,
    'repostOnDismiss': repostOnDismiss,
    'locationDisabledText': locationDisabledText,
    'channelDescription': channelDescription,
    'importance': importance.name,
    'visibility': visibility.name,
    'color': color,
    'colorized': colorized,
    'largeIconName': largeIconName,
    'subText': subText,
    'bigText': bigText,
    'showTimestamp': showTimestamp,
    'showBadge': showBadge,
    'ongoing': ongoing,
    'liveTextTemplate': liveTextTemplate,
    'liveTitleTemplate': liveTitleTemplate,
    'mockLabel': mockLabel,
    'liveUpdateIntervalMs': liveUpdateIntervalMs,
    'tapAction': tapAction.name,
    'tapDeepLink': tapDeepLink,
    'actions': actions?.map((a) => a.toMap()).toList(),
  };

  /// Builds a NotificationConfig from a map; missing keys keep their defaults.
  factory NotificationConfig.fromMap(Map<dynamic, dynamic> m) {
    const d = NotificationConfig();
    final rawActions = m['actions'];
    return NotificationConfig(
      title: m['title'] as String? ?? d.title,
      text: m['text'] as String? ?? d.text,
      channelId: m['channelId'] as String? ?? d.channelId,
      channelName: m['channelName'] as String? ?? d.channelName,
      iconName: m['iconName'] as String?,
      showLiveDetails: m['showLiveDetails'] as bool? ?? d.showLiveDetails,
      showStopAction: m['showStopAction'] as bool? ?? d.showStopAction,
      stopActionLabel: m['stopActionLabel'] as String? ?? d.stopActionLabel,
      repostOnDismiss: m['repostOnDismiss'] as bool? ?? d.repostOnDismiss,
      locationDisabledText: m['locationDisabledText'] as String? ?? d.locationDisabledText,
      channelDescription: m['channelDescription'] as String?,
      importance: NotificationImportance.parse(m['importance']),
      visibility: NotificationVisibility.parse(m['visibility']),
      color: (m['color'] as num?)?.toInt(),
      colorized: m['colorized'] as bool? ?? d.colorized,
      largeIconName: m['largeIconName'] as String?,
      subText: m['subText'] as String?,
      bigText: m['bigText'] as bool? ?? d.bigText,
      showTimestamp: m['showTimestamp'] as bool?,
      showBadge: m['showBadge'] as bool? ?? d.showBadge,
      ongoing: m['ongoing'] as bool? ?? d.ongoing,
      liveTextTemplate: m['liveTextTemplate'] as String?,
      liveTitleTemplate: m['liveTitleTemplate'] as String?,
      mockLabel: m['mockLabel'] as String? ?? d.mockLabel,
      liveUpdateIntervalMs: (m['liveUpdateIntervalMs'] as num?)?.toInt() ?? d.liveUpdateIntervalMs,
      tapAction: NotificationTapAction.parse(m['tapAction']),
      tapDeepLink: m['tapDeepLink'] as String?,
      actions: rawActions is List
          ? rawActions.whereType<Map>().map(NotificationAction.fromMap).toList()
          : null,
    );
  }
}
