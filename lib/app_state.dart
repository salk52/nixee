import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

enum SlideFit { smart, fill, fit }

/// Layout of the clock and photo details over the slideshow.
enum SlideTemplate {
  corner('Corner clock'),
  classic('Classic'),
  postcard('Postcard'),
  postcard2('Postcard 02'),
  calendar('Calendar'),
  bigClock('Big clock'),
  line('Thin line'),
  midnight('Midnight');

  const SlideTemplate(this.label);
  final String label;
}

/// Lettering of the slideshow's clock and photo details.
enum SlideFont {
  template("Template's own", null),
  playfair('Playfair Display', 'PlayfairDisplay'),
  cormorant('Cormorant Garamond', 'CormorantGaramond', minWeight: 500),
  cinzel('Cinzel', 'Cinzel'),
  josefin('Josefin Sans', 'JosefinSans', minWeight: 300),
  poiret('Poiret One', 'PoiretOne'),
  bebas('Bebas Neue', 'BebasNeue'),
  grotesk('Space Grotesk', 'SpaceGrotesk'),
  mono('Space Mono', 'SpaceMono'),
  caveat('Caveat', 'Caveat', minWeight: 500, script: true),
  pacifico('Pacifico', 'Pacifico', script: true);

  const SlideFont(this.label, this.family, {this.minWeight = 400, this.script = false});
  final String label;
  final String? family;

  /// Thinnest weight that still reads well across a room.
  final int minWeight;

  /// Handwriting: never set in all capitals.
  final bool script;
}

enum SleepReason { manual, noMotion, schedule }

class Settings {
  const Settings({
    this.interval = 15,
    this.source = 'all',
    this.kenBurns = true,
    this.showClock = true,
    this.showCaption = true,
    this.template = SlideTemplate.corner,
    this.font = SlideFont.template,
    this.textSize = 100,
    this.fit = SlideFit.smart,
    this.screensaverMinutes = 5,
    this.startInSlideshow = false,
    this.motionSleepMinutes = 5,
    this.kenBurnsLevel = 2,
    this.scheduleOn = true,
    this.wakeAt = 7 * 60,
    this.sleepAt = 22 * 60,
    this.brightness = 0,
  });

  /// Display brightness in percent (10..100); 0 = leave the system brightness alone.
  final int brightness;

  final int interval; // seconds per photo
  final String source; // all | favorites | album:<id> | person:<id>
  final bool kenBurns;
  final bool showClock;
  final bool showCaption;
  final SlideTemplate template;
  final SlideFont font;

  /// Size of the slideshow lettering, in percent of the template's own.
  final int textSize;
  static const minTextSize = 70;
  static const maxTextSize = 150;

  final SlideFit fit;
  final int screensaverMinutes; // 0 = off
  final bool startInSlideshow;
  final int motionSleepMinutes; // 0 = off

  /// Pan & zoom amount when [kenBurns] is on: 1 low, 2 medium, 3 high.
  final int kenBurnsLevel;

  /// On hours: the frame is awake from [wakeAt] to [sleepAt] (minutes after
  /// midnight; may wrap past midnight) and asleep otherwise.
  final bool scheduleOn;
  final int wakeAt;
  final int sleepAt;

  Settings copyWith({
    int? interval,
    String? source,
    bool? kenBurns,
    bool? showClock,
    bool? showCaption,
    SlideTemplate? template,
    SlideFont? font,
    int? textSize,
    SlideFit? fit,
    int? screensaverMinutes,
    bool? startInSlideshow,
    int? motionSleepMinutes,
    int? kenBurnsLevel,
    bool? scheduleOn,
    int? wakeAt,
    int? sleepAt,
    int? brightness,
  }) => Settings(
    brightness: brightness ?? this.brightness,
    interval: interval ?? this.interval,
    source: source ?? this.source,
    kenBurns: kenBurns ?? this.kenBurns,
    showClock: showClock ?? this.showClock,
    showCaption: showCaption ?? this.showCaption,
    template: template ?? this.template,
    font: font ?? this.font,
    textSize: textSize ?? this.textSize,
    fit: fit ?? this.fit,
    screensaverMinutes: screensaverMinutes ?? this.screensaverMinutes,
    startInSlideshow: startInSlideshow ?? this.startInSlideshow,
    motionSleepMinutes: motionSleepMinutes ?? this.motionSleepMinutes,
    kenBurnsLevel: kenBurnsLevel ?? this.kenBurnsLevel,
    scheduleOn: scheduleOn ?? this.scheduleOn,
    wakeAt: wakeAt ?? this.wakeAt,
    sleepAt: sleepAt ?? this.sleepAt,
  );

  Map<String, dynamic> toJson() => {
    'interval': interval,
    'source': source,
    'kenBurns': kenBurns,
    'showClock': showClock,
    'showCaption': showCaption,
    'template': template.name,
    'font': font.name,
    'textSize': textSize,
    'fit': fit.name,
    'screensaverMinutes': screensaverMinutes,
    'startInSlideshow': startInSlideshow,
    'motionSleepMinutes': motionSleepMinutes,
    'kenBurnsLevel': kenBurnsLevel,
    'scheduleOn': scheduleOn,
    'wakeAt': wakeAt,
    'sleepAt': sleepAt,
    'brightness': brightness,
  };

  static Settings fromJson(Map<String, dynamic> j) => Settings(
    interval: (j['interval'] as num?)?.toInt() ?? 15,
    source: j['source'] as String? ?? 'all',
    kenBurns: j['kenBurns'] as bool? ?? true,
    showClock: j['showClock'] as bool? ?? true,
    showCaption: j['showCaption'] as bool? ?? true,
    template: SlideTemplate.values.firstWhere((t) => t.name == j['template'], orElse: () => SlideTemplate.corner),
    font: SlideFont.values.firstWhere((f) => f.name == j['font'], orElse: () => SlideFont.template),
    textSize: ((j['textSize'] as num?)?.toInt() ?? 100).clamp(minTextSize, maxTextSize),
    fit: SlideFit.values.firstWhere((f) => f.name == j['fit'], orElse: () => SlideFit.smart),
    screensaverMinutes: (j['screensaverMinutes'] as num?)?.toInt() ?? 5,
    startInSlideshow: j['startInSlideshow'] as bool? ?? false,
    motionSleepMinutes: (j['motionSleepMinutes'] as num?)?.toInt() ?? 5,
    kenBurnsLevel: ((j['kenBurnsLevel'] as num?)?.toInt() ?? 2).clamp(1, 3),
    scheduleOn: j['scheduleOn'] as bool? ?? true,
    wakeAt: (j['wakeAt'] as num?)?.toInt() ?? 7 * 60,
    sleepAt: (j['sleepAt'] as num?)?.toInt() ?? 22 * 60,
    brightness: ((j['brightness'] as num?)?.toInt() ?? 0).clamp(0, 100),
  );
}

/// Global app state. Small app, one instance: kept deliberately simple.
class AppState {
  AppState._();
  static final AppState I = AppState._();

  static const _frame = MethodChannel('lumen/frame');

  late SharedPreferences _prefs;
  final ValueNotifier<Credentials?> creds = ValueNotifier(null);
  final ValueNotifier<Settings> settings = ValueNotifier(const Settings());

  /// "Power" on the remote dims the frame to black instead of leaving the app.
  final ValueNotifier<bool> sleeping = ValueNotifier(false);

  /// Fires when the user has been idle for the screensaver delay.
  final ValueNotifier<int> idleTick = ValueNotifier(0);
  Timer? _idleTimer;
  bool suppressScreensaver = false;

  /// Photos shown by slideshows since Nixee started (for Storage & stats).
  int photosShown = 0;

  /// The photo a slideshow showed last (background of the lettering preview).
  Asset? lastShown;
  final DateTime startedAt = DateTime.now();

  /// Storage / memory / device facts from Android (see MainActivity.frameInfo).
  Future<Map<String, dynamic>> frameInfo() async => Map<String, dynamic>.from(await _frame.invokeMethod<Map>('frameInfo') ?? const {});

  ImmichApi? _api;
  ImmichApi get api => _api!;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    final c = _prefs.getString('creds');
    if (c != null) {
      try {
        _setCreds(Credentials.fromJson(jsonDecode(c) as Map<String, dynamic>));
      } catch (_) {}
    }
    final s = _prefs.getString('settings');
    if (s != null) {
      try {
        settings.value = Settings.fromJson(jsonDecode(s) as Map<String, dynamic>);
      } catch (_) {}
    }
    // The device was woken natively (remote Power key etc.) while we were "asleep".
    _frame.setMethodCallHandler((call) async {
      if (call.method == 'woke') _onNativeWake();
    });
    resetIdle();
    applyBrightness();
    // If the app died while asleep, the backlight may still be off.
    try {
      await _frame.invokeMethod('screenOn');
    } catch (_) {}
  }

  /// Applies the configured brightness to the window (no-op while asleep).
  Future<void> applyBrightness() async {
    if (sleeping.value) return;
    final b = settings.value.brightness;
    try {
      await _frame.invokeMethod('setBrightness', b <= 0 ? -1.0 : b / 100.0);
    } catch (_) {}
  }

  void _setCreds(Credentials? c) {
    _api = c == null ? null : ImmichApi(c);
    creds.value = c;
  }

  Future<void> saveCreds(Credentials c) async {
    await _prefs.setString('creds', jsonEncode(c.toJson()));
    _setCreds(c);
  }

  Future<void> signOut() async {
    await _prefs.remove('creds');
    lastShown = null;
    _setCreds(null);
  }

  Future<void> updateSettings(Settings s) async {
    settings.value = s;
    _lastPresence = DateTime.now();
    await _prefs.setString('settings', jsonEncode(s.toJson()));
    applyBrightness();
    resetIdle();
    // Re-evaluate on hours without treating the edit as "evening has come":
    // someone is using Settings, so the 5-minute grace applies.
    _wasOffHours = null;
    checkSchedule();
  }

  // ---------- sleep ----------

  /// Why the frame is asleep. Movement only wakes a [SleepReason.noMotion]
  /// sleep; a sleep from the remote's Power button needs a button press.
  SleepReason? sleepReason;

  Future<void> setSleeping(bool v, {SleepReason reason = SleepReason.manual}) async {
    if (sleeping.value == v) return;
    sleepReason = v ? reason : null;
    sleeping.value = v;
    if (!v) _lastPresence = DateTime.now();
    if (v) {
      try {
        await _frame.invokeMethod('setBrightness', 0.0);
        await _frame.invokeMethod('screenOff'); // really kill the backlight
      } catch (_) {}
    } else {
      try {
        await _frame.invokeMethod('screenOn');
      } catch (_) {}
      await applyBrightness();
    }
    resetIdle();
  }

  /// Android turned the display back on while we were asleep. Only a remote key
  /// may wake a manual or scheduled sleep: if none arrives shortly (IR noise,
  /// a stray wake), go straight back to sleep.
  Future<void> _onNativeWake() async {
    if (!sleeping.value) return;
    final at = DateTime.now();
    await Future.delayed(const Duration(milliseconds: 2500));
    if (!sleeping.value) return; // a key press already woke us (see main.dart)
    if (sleepReason == SleepReason.noMotion) {
      setSleeping(false); // woken by something real: fine for "nobody around"
    } else if (!_lastKey.isAfter(at)) {
      try {
        await _frame.invokeMethod('screenOff');
      } catch (_) {}
    }
  }

  // ---------- motion sensor ----------

  /// null = not checked yet, false = this frame has no readable sensor.
  final ValueNotifier<bool?> motionAvailable = ValueNotifier(null);

  /// Live sensor reading (for the Settings screen).
  final ValueNotifier<bool> motionNow = ValueNotifier(false);

  DateTime _lastPresence = DateTime.now();
  Timer? _motionTimer;
  bool _polling = false;
  int _readFailures = 0;

  /// A remote button press counts as someone being there.
  void noteActivity() {
    final now = DateTime.now();
    _lastPresence = now;
    _lastKey = now;
  }

  void startMotionSensor() {
    _motionTimer?.cancel();
    _motionTimer = Timer.periodic(const Duration(milliseconds: 600), (_) => _pollMotion());
    _scheduleTimer?.cancel();
    _scheduleTimer = Timer.periodic(const Duration(seconds: 20), (_) => checkSchedule());
    checkSchedule();
  }

  // ---------- on hours ----------

  /// How long the remote keeps the frame awake outside on hours.
  static const offHoursGrace = Duration(minutes: 5);

  DateTime _lastKey = DateTime.now();
  Timer? _scheduleTimer;
  bool? _wasOffHours;

  /// True outside the on hours set in Settings (never when the schedule is off).
  bool get offHours {
    final s = settings.value;
    if (!s.scheduleOn || s.wakeAt == s.sleepAt) return false;
    final now = DateTime.now();
    final m = now.hour * 60 + now.minute;
    final on = s.wakeAt < s.sleepAt ? (m >= s.wakeAt && m < s.sleepAt) : (m >= s.wakeAt || m < s.sleepAt);
    return !on;
  }

  /// Runs every 20 s (and when the schedule settings change).
  void checkSchedule() {
    final off = offHours;
    final was = _wasOffHours;
    _wasOffHours = off;

    // Morning: wake up, whatever put the frame to sleep (even the Power button).
    if (was == true && !off) {
      if (sleeping.value) setSleeping(false);
      return;
    }
    if (!off) {
      // Schedule turned off / changed while asleep because of it: wake up.
      if (sleeping.value && sleepReason == SleepReason.schedule) setSleeping(false);
      return;
    }
    if (sleeping.value) {
      // Asleep for "nobody's around" when off hours begin: stay asleep until morning.
      if (sleepReason == SleepReason.noMotion) sleepReason = SleepReason.schedule;
      return;
    }
    // Evening, or the remote woke it at night and it has been left alone a while.
    if (was == false || DateTime.now().difference(_lastKey) >= offHoursGrace) {
      setSleeping(true, reason: SleepReason.schedule);
    }
  }

  Future<void> _pollMotion() async {
    if (_polling) return;
    _polling = true;
    try {
      final v = await _frame.invokeMethod<int>('readMotion') ?? -1;
      if (v < 0) {
        if (++_readFailures >= 5) {
          motionAvailable.value = false;
          _motionTimer?.cancel(); // no sensor: stop asking
        }
        return;
      }
      _readFailures = 0;
      motionAvailable.value = true;
      final moving = v > 0;
      motionNow.value = moving;
      final now = DateTime.now();
      if (moving) {
        _lastPresence = now;
        if (sleeping.value && sleepReason == SleepReason.noMotion) setSleeping(false);
        return;
      }
      final m = settings.value.motionSleepMinutes;
      // Off hours are handled by checkSchedule (motion must not wake the frame then).
      if (m > 0 && !offHours && !sleeping.value && creds.value != null && now.difference(_lastPresence) >= Duration(minutes: m)) {
        setSleeping(true, reason: SleepReason.noMotion);
      }
    } catch (_) {
      // channel not ready / transient: try again next tick
    } finally {
      _polling = false;
    }
  }

  // ---------- screensaver idle timer ----------

  void resetIdle() {
    _idleTimer?.cancel();
    final m = settings.value.screensaverMinutes;
    if (m <= 0) return;
    _idleTimer = Timer(Duration(minutes: m), () {
      if (!sleeping.value && !suppressScreensaver && creds.value != null) {
        idleTick.value++;
      }
    });
  }
}
