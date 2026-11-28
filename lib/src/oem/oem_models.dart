/// Phone vendors that ship an extra autostart / background manager.
enum OemVendor {
  /// Xiaomi, Redmi and POCO phones (MIUI / HyperOS).
  xiaomi('Xiaomi / Redmi / POCO'),

  /// Oppo and Realme phones (ColorOS).
  oppo('Oppo / Realme'),

  /// Vivo and iQOO phones (Funtouch / OriginOS).
  vivo('Vivo / iQOO'),

  /// Huawei and Honor phones.
  huawei('Huawei / Honor'),

  /// Samsung phones (One UI).
  samsung('Samsung'),

  /// OnePlus phones (OxygenOS).
  oneplus('OnePlus'),

  /// Asus phones.
  asus('Asus'),

  /// LeEco / Letv phones.
  letv('LeEco / Letv'),

  /// HTC phones.
  htc('HTC'),

  /// Nokia / HMD phones.
  nokia('Nokia / HMD'),

  /// Tecno, Infinix and itel phones.
  transsion('Tecno / Infinix / itel'),

  /// Meizu phones.
  meizu('Meizu'),

  /// Any other Android vendor.
  other('Android');

  const OemVendor(this.label);

  /// Human readable vendor name.
  final String label;

  /// Vendors without an extra manager (stock / Pixel / unknown).
  bool get hasCustomManager => this != other;

  /// Mirrors the native classification (manufacturer, lower-cased).
  static OemVendor fromManufacturer(String manufacturer) {
    final s = manufacturer.toLowerCase();
    bool any(List<String> k) => k.any(s.contains);
    if (any(['xiaomi', 'poco', 'redmi', 'blackshark'])) return xiaomi;
    if (any(['oppo', 'realme'])) return oppo;
    if (any(['vivo', 'iqoo'])) return vivo;
    if (any(['huawei', 'honor'])) return huawei;
    if (s.contains('samsung')) return samsung;
    if (s.contains('oneplus')) return oneplus;
    if (s.contains('asus')) return asus;
    if (any(['letv', 'leeco'])) return letv;
    if (s.contains('htc')) return htc;
    if (any(['nokia', 'hmd'])) return nokia;
    if (any(['tecno', 'infinix', 'itel', 'transsion'])) return transsion;
    if (s.contains('meizu')) return meizu;
    return other;
  }
}

/// What [FlutterGetBackgroundLoc.openOemAutostartSettings] managed to open.
enum OemSettingsOutcome {
  /// A vendor autostart / battery manager page was opened.
  vendor,

  /// No vendor page was available; the app details screen was opened instead.
  fallback,

  /// Nothing could be opened.
  none,
}

/// Outcome of [FlutterGetBackgroundLoc.openOemAutostartSettings].
class OemSettingsResult {
  /// Creates a OemSettingsResult.
  const OemSettingsResult({required this.outcome, this.manufacturer = '', this.component});

  /// Builds a OemSettingsResult from a map; missing keys keep their defaults.
  factory OemSettingsResult.fromMap(Map<dynamic, dynamic>? map) {
    final kind = map?['result'];
    return OemSettingsResult(
      outcome: switch (kind) {
        'vendor' => OemSettingsOutcome.vendor,
        'fallback' => OemSettingsOutcome.fallback,
        _ => OemSettingsOutcome.none,
      },
      manufacturer: (map?['manufacturer'] as String?) ?? '',
      component: map?['component'] as String?,
    );
  }

  /// Which page was opened.
  final OemSettingsOutcome outcome;

  /// Device manufacturer, lower-cased.
  final String manufacturer;

  /// `package/class` of the opened vendor page (outcome == vendor).
  final String? component;

  /// true when any settings page was opened.
  bool get opened => outcome != OemSettingsOutcome.none;

  /// true when the vendor-specific page was opened (not the generic fallback).
  bool get openedVendorPage => outcome == OemSettingsOutcome.vendor;

  @override
  String toString() => 'OemSettingsResult($outcome, $manufacturer, $component)';
}

/// Customisable texts of the guide dialog. `{brand}` and `{app}`
/// are replaced in [title] and [intro]; [steps] overrides the built-in
/// vendor-specific steps (also supports `{app}`).
class OemGuideTexts {
  /// Creates a OemGuideTexts.
  const OemGuideTexts({
    this.title = 'Allow Autostart ({brand})',
    this.intro =
        'To keep {app} recording location accurately while the screen is off or the app is closed:',
    this.openLabel = 'Open settings',
    this.laterLabel = 'Later',
    this.confirmLabel = "I've set it up, don't remind me again",
    this.footer =
        'The app cannot read this setting automatically, so tick the box above when you are done.',
    this.steps,
  });

  /// Dialog title.
  final String title;

  /// Introduction text; `{brand}` and `{app}` are substituted.
  final String intro;

  /// Label of the button that opens the settings.
  final String openLabel;

  /// Label of the button that postpones the setup.
  final String laterLabel;

  /// Label of the button the user taps after configuring autostart.
  final String confirmLabel;

  /// Footer text (for example a link to vendor instructions).
  final String footer;

  /// Per-vendor step override; vendors missing here use the built-in steps.
  final Map<OemVendor, List<String>>? steps;

  /// Substitutes `{brand}` and `{app}` in [template].
  String fill(String template, {required String brand, required String app}) =>
      template.replaceAll('{brand}', brand).replaceAll('{app}', app);
}

/// Built-in steps per vendor.
List<String> defaultOemSteps(OemVendor vendor) {
  const common = [
    'Turn on the "Autostart" switch for {app}.',
    'Set the battery saver for {app} to "No restrictions".',
  ];
  switch (vendor) {
    case OemVendor.xiaomi:
      return [
        'Turn on "Autostart" for {app}.',
        'Settings → Apps → {app} → Battery saver → "No restrictions".',
        'Open Recent apps and lock {app} (pull the card down / lock icon).',
      ];
    case OemVendor.oppo:
      return [
        'Turn on "Auto-start" / "Allow background activity" for {app}.',
        'Battery → turn off "Battery optimisation" for {app} (choose "No restrictions").',
        'Lock {app} in Recent apps.',
      ];
    case OemVendor.vivo:
      return [
        'Turn on "Autostart" for {app} (i Manager → App manager / Autostart).',
        'Battery → "High background power consumption" → allow {app}.',
      ];
    case OemVendor.huawei:
      return [
        'App launch → {app} → "Manage manually".',
        'Turn on Auto-launch, Secondary launch and Run in background.',
      ];
    case OemVendor.samsung:
      return [
        'Battery → "Background usage limits" → remove {app} from "Sleeping apps" / "Deep sleeping apps".',
        'Add {app} to "Never sleeping apps".',
        'Set the battery usage of {app} to "Unrestricted".',
      ];
    case OemVendor.oneplus:
      return [
        'Turn on "Auto-launch" / "Chain launch" for {app}.',
        'Battery → Battery optimisation → {app} → "Don\'t optimise".',
      ];
    case OemVendor.asus:
      return [
        'Mobile Manager → Autostart Manager → allow {app}.',
        'Battery → PowerMaster → choose {app} so it is not restricted.',
      ];
    case OemVendor.letv:
    case OemVendor.htc:
    case OemVendor.nokia:
    case OemVendor.transsion:
    case OemVendor.meizu:
    case OemVendor.other:
      return common;
  }
}
