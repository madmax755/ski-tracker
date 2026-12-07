/// What a skier has to set in the phone's own settings so that the maker's
/// battery saving leaves the recorder alone. Pure Dart: a table keyed by the
/// lower-cased manufacturer name, plus a generic Android entry and an iPhone
/// one.
///
/// The app cannot read or change any of these settings; it can only say where
/// they are. Menu names move between OS versions, so every path that is known
/// to vary carries a note saying so. Nothing here is a deep link.
library;

/// The name the app has in the phone's settings.
const guidanceAppName = 'Fall Line';

/// A recording left open is picked up again within this many hours (kept in
/// step with `TrackingService.resumeWindow`).
const guidanceResumeHours = 6;

/// One thing to do by hand in the phone's settings.
class GuidanceStep {
  /// Stable id, stored when the user ticks the step off.
  final String id;

  /// What to do, as an instruction: "Allow background activity".
  final String title;

  /// Where it is: menu names from the Settings app's first page inwards.
  /// Empty when the step is not in Settings (the recent-apps view).
  final List<String> path;

  /// What to do once there.
  final String how;

  /// What it protects against, in one line.
  final String why;

  /// Where else to look when the menu is not where [path] says.
  final String? note;

  /// Whether the app's own page in the system settings is on the way there,
  /// so a button that opens that page saves most of the walk.
  final bool viaAppPage;

  const GuidanceStep({
    required this.id,
    required this.title,
    this.path = const [],
    required this.how,
    required this.why,
    this.note,
    this.viaAppPage = false,
  });
}

/// The guidance for one family of phones.
class DeviceGuidance {
  /// The manufacturer as people call it: "OnePlus".
  final String maker;

  /// The maker's Android flavour, when it has a name: "OxygenOS".
  final String? system;

  /// One or two sentences on why this phone needs more than the checks above.
  final String intro;

  /// Things to set by hand, most important first.
  final List<GuidanceStep> steps;

  /// Where battery optimisation is switched off by hand, for when the
  /// system's own prompt does not appear. Null: the prompt is the way.
  final String? batteryByHand;

  /// Things worth knowing that are not settings.
  final List<String> goodToKnow;

  const DeviceGuidance({
    required this.maker,
    this.system,
    required this.intro,
    this.steps = const [],
    this.batteryByHand,
    this.goodToKnow = const [],
  });

  /// "OnePlus (OxygenOS)" or just "iPhone".
  String get name => system == null ? maker : '$maker ($system)';
}

/// Join a menu path for display: "Settings › Apps › Fall Line".
String formatGuidancePath(List<String> path) => path.join(' › ');

// ---------------------------------------------------------------------------
// Shared wording
// ---------------------------------------------------------------------------

const _swipeAndroid = 'Swiping $guidanceAppName away from the recent-apps view does not stop the recording: '
    'it runs as its own service, and its notification stays. '
    'If the notification is gone after a swipe, the phone closed the app: go through the phone settings '
    'under Background recording.';

const _forceStop = '"Force stop" on the app\'s page in Settings ends the recording. So does switching the phone off.';

const _resume = 'If a recording is ever cut off, open the app again: within $guidanceResumeHours hours it carries on '
    'with the same recording, and nothing recorded so far is lost.';

const _lockWhy = 'Keeps "Clear all" and the phone\'s own clean-up from closing the app.';

// ---------------------------------------------------------------------------
// OnePlus, Oppo, Realme: OxygenOS, ColorOS and realme UI share one base.
// ---------------------------------------------------------------------------

const _colorOsSteps = [
  GuidanceStep(
    id: 'background-activity',
    title: 'Allow background activity',
    path: ['Settings', 'Apps', 'App management', guidanceAppName, 'Battery usage'],
    how: 'Turn on "Allow background activity". If "Allow auto-launch" is shown, turn that on too.',
    why: 'Without it the phone may close the recorder a few minutes after the screen goes dark.',
    note: 'On some versions the page is called "Battery" or "Power saver", '
        'and auto-launch is under Settings › Apps › Auto-launch.',
    viaAppPage: true,
  ),
  GuidanceStep(
    id: 'lock-recents',
    title: 'Lock the app in the recent-apps view',
    how: 'Open the recent-apps view, tap the three dots above the $guidanceAppName card and choose "Lock". '
        'On older versions, long-press the card instead.',
    why: _lockWhy,
  ),
];

const _colorOsBattery = 'Settings › Battery › More settings › Optimise battery use › $guidanceAppName › Don\'t optimise. '
    'On older versions it is under Settings › Battery › Battery optimisation.';

const _colorOsNotes = [
  _swipeAndroid,
  'Ordinary power saving mode is usually fine. "Super power saving mode" closes everything in the background, '
      'the recorder included: keep it off while you ski.',
  _forceStop,
  _resume,
];

DeviceGuidance _colorOs(String maker, String system) => DeviceGuidance(
      maker: maker,
      system: system,
      intro: '$system has its own battery saving on top of Android\'s, and it is strict. '
          'The app cannot see or change it, so these are done by hand, once.',
      steps: _colorOsSteps,
      batteryByHand: _colorOsBattery,
      goodToKnow: _colorOsNotes,
    );

// ---------------------------------------------------------------------------
// Xiaomi, Redmi, Poco: MIUI and HyperOS.
// ---------------------------------------------------------------------------

DeviceGuidance _xiaomi(String maker) => DeviceGuidance(
      maker: maker,
      system: 'MIUI / HyperOS',
      intro: 'MIUI and HyperOS close apps they think are idle, even ones that are recording. '
          'The app cannot see or change that, so these are done by hand, once.',
      steps: const [
        GuidanceStep(
          id: 'battery-saver-none',
          title: 'Set battery saver to "No restrictions"',
          path: ['Settings', 'Apps', 'Manage apps', guidanceAppName, 'Battery saver'],
          how: 'Choose "No restrictions".',
          why: 'With any other choice the phone stops the recorder once the screen has been off for a while.',
          note: 'On some versions the entry is called "Battery usage" or "Background settings".',
          viaAppPage: true,
        ),
        GuidanceStep(
          id: 'autostart',
          title: 'Turn on autostart',
          path: ['Settings', 'Apps', 'Manage apps', guidanceAppName, 'Autostart'],
          how: 'Switch "Autostart" on.',
          why: 'Lets the recorder come back by itself if the phone has closed it.',
          note: 'On some versions it is under Settings › Apps › Permissions › Autostart, '
              'or is called "Background autostart".',
          viaAppPage: true,
        ),
        GuidanceStep(
          id: 'lock-recents',
          title: 'Lock the app in the recent-apps view',
          how: 'Open the recent-apps view, long-press the $guidanceAppName card and tap the padlock.',
          why: _lockWhy,
        ),
      ],
      goodToKnow: const [
        _swipeAndroid,
        '"Battery saver" is usually fine once the steps above are done. '
            '"Ultra battery saver" closes everything in the background: keep it off while you ski.',
        _forceStop,
        _resume,
      ],
    );

// ---------------------------------------------------------------------------
// Samsung: One UI.
// ---------------------------------------------------------------------------

const _samsung = DeviceGuidance(
  maker: 'Samsung',
  system: 'One UI',
  intro: 'Samsung puts apps "to sleep" by itself when it thinks they are not being used. '
      'The app cannot see or change that list, so check it by hand, once.',
  steps: [
    GuidanceStep(
      id: 'never-sleeping',
      title: 'Add the app to "Never sleeping apps"',
      path: ['Settings', 'Battery', 'Background usage limits', 'Never sleeping apps'],
      how: 'Add $guidanceAppName. Also make sure it is not listed under "Sleeping apps" or "Deep sleeping apps".',
      why: 'A sleeping app is not allowed to run in the background, so the recording would stop in your pocket.',
      note: 'On older versions: Settings › Battery and device care › Battery › Background usage limits. '
          'On newer ones the list is called "Never auto sleeping apps".',
    ),
    GuidanceStep(
      id: 'lock-recents',
      title: 'Keep the app open in the recent-apps view',
      how: 'Open the recent-apps view, tap the $guidanceAppName icon above its card and choose "Keep open".',
      why: _lockWhy,
      note: 'On older versions the choice is called "Lock this app".',
    ),
  ],
  batteryByHand: 'Settings › Apps › $guidanceAppName › Battery › Unrestricted.',
  goodToKnow: [
    _swipeAndroid,
    'Power saving is fine, unless its option "Limit apps and Home screen" is on: '
        'that stops everything in the background.',
    _forceStop,
    _resume,
  ],
);

// ---------------------------------------------------------------------------
// Huawei and Honor: EMUI and MagicOS.
// ---------------------------------------------------------------------------

DeviceGuidance _huawei(String maker, String system) => DeviceGuidance(
      maker: maker,
      system: system,
      intro: '$system decides by itself which apps may keep running, and closes the rest soon after the screen '
          'turns off. The app cannot see or change that, so these are done by hand, once.',
      steps: const [
        GuidanceStep(
          id: 'app-launch',
          title: 'Manage app launch by hand',
          path: ['Settings', 'Battery', 'App launch'],
          how: 'Switch "Manage automatically" off for $guidanceAppName, then leave all three switches on: '
              'Auto-launch, Secondary launch and Run in background.',
          why: 'Apps that are managed automatically are closed shortly after the screen turns off.',
          note: 'On some versions it is under Settings › Apps › App launch, or is called "Launch manager".',
        ),
        GuidanceStep(
          id: 'lock-recents',
          title: 'Lock the app in the recent-apps view',
          how: 'Open the recent-apps view and swipe down on the $guidanceAppName card until a padlock appears.',
          why: _lockWhy,
        ),
      ],
      goodToKnow: const [
        _swipeAndroid,
        '"Power saving mode" and "Ultra power saving" limit what runs in the background: keep both off while you ski.',
        _forceStop,
        _resume,
      ],
    );

// ---------------------------------------------------------------------------
// Any other Android phone.
// ---------------------------------------------------------------------------

const _genericAndroid = DeviceGuidance(
  maker: 'Android',
  intro: 'On this phone the checks above are normally all that is needed. '
      'Some makers add their own battery saving: if a recording ever stops by itself, look in the '
      'phone\'s battery settings for a list of apps allowed to run in the background.',
  batteryByHand: 'Settings › Apps › $guidanceAppName › Battery (or "App battery usage") › Unrestricted.',
  goodToKnow: [
    'Swiping $guidanceAppName away from the recent-apps view does not stop the recording: '
        'it runs as its own service, and its notification stays.',
    'Battery saver is fine. An "extreme" battery saver pauses most apps: keep it off while you ski.',
    _forceStop,
    _resume,
  ],
);

// ---------------------------------------------------------------------------
// iPhone.
// ---------------------------------------------------------------------------

const _iphone = DeviceGuidance(
  maker: 'iPhone',
  intro: 'An iPhone keeps recording with the screen locked as long as the app is not closed. '
      'There is little to set; what there is, and what to avoid, is below.',
  steps: [
    GuidanceStep(
      id: 'ios-background-refresh',
      title: 'Keep Background App Refresh on',
      path: ['Settings', 'General', 'Background App Refresh'],
      how: 'Leave it on (Wi-Fi and mobile data, or Wi-Fi) and leave $guidanceAppName switched on in the list, '
          'if it is listed.',
      why: 'Recording does not depend on it, but with it off iOS is stricter with apps running in the background.',
    ),
  ],
  goodToKnow: [
    'Do not swipe $guidanceAppName away in the app switcher while recording: iOS stops location for apps '
        'closed that way. Locking the phone or using other apps is fine.',
    'A blue marker at the top of the screen while recording is iOS showing that your location is in use. '
        'That is expected.',
    'Low Power Mode is fine. Location Services and Precise Location must stay on.',
    'If a recording is ever cut off, open the app again: within $guidanceResumeHours hours it carries on '
        'with the same recording, and nothing recorded so far is lost.',
    'A copy installed with your own Apple ID stops opening after 7 days. Sign it again before a trip; '
        'your recorded days stay on the phone.',
  ],
);

/// Guidance per Android manufacturer, keyed by the lower-cased name the phone
/// reports (`Build.MANUFACTURER`, or `Build.BRAND` for sub-brands).
final Map<String, DeviceGuidance> androidGuidanceByManufacturer = {
  'oneplus': _colorOs('OnePlus', 'OxygenOS'),
  'oppo': _colorOs('Oppo', 'ColorOS'),
  'realme': _colorOs('Realme', 'realme UI'),
  'xiaomi': _xiaomi('Xiaomi'),
  'redmi': _xiaomi('Redmi'),
  'poco': _xiaomi('Poco'),
  'samsung': _samsung,
  'huawei': _huawei('Huawei', 'EMUI'),
  'honor': _huawei('Honor', 'MagicOS'),
};

/// The guidance for the phone in hand. [manufacturer] and [brand] are what
/// the phone reports, in any letter case. A sub-brand wins over its parent
/// (a Poco reports manufacturer "Xiaomi", brand "POCO"). Unknown Android
/// phones get the generic entry; [ios] gets the iPhone one.
DeviceGuidance guidanceFor({required bool ios, String manufacturer = '', String brand = ''}) {
  if (ios) return _iphone;
  final m = manufacturer.trim().toLowerCase();
  final b = brand.trim().toLowerCase();
  return androidGuidanceByManufacturer[b] ?? androidGuidanceByManufacturer[m] ?? _genericAndroid;
}

/// Whether [manufacturer] / [brand] has an entry of its own.
bool hasOwnGuidance({String manufacturer = '', String brand = ''}) =>
    androidGuidanceByManufacturer.containsKey(brand.trim().toLowerCase()) ||
    androidGuidanceByManufacturer.containsKey(manufacturer.trim().toLowerCase());
