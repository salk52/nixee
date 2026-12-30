import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'apps.dart';
import 'google.dart';
import 'google_screen.dart';
import 'stats_screen.dart';
import 'app_state.dart';
import 'pairing.dart';
import 'style_preview.dart';
import 'theme.dart';
import 'widgets.dart';

class _Row {
  const _Row.header(this.label) : icon = null, value = null, change = null, activate = null;
  const _Row(this.icon, this.label, {this.value, this.change, this.activate});

  final IconData? icon;
  final String label;
  final String? value;
  final void Function(int dir)? change; // ◀ ▶
  final VoidCallback? activate; // OK
  bool get isHeader => icon == null;
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _focus = FocusNode(debugLabel: 'settings');
  final _keys = <int, GlobalKey>{};
  int _index = 1;
  List<Album> _albums = [];
  String? _serverVersion;

  static const _intervals = [5, 10, 15, 30, 60, 120, 300];
  static const _screensaver = [0, 1, 2, 5, 10, 30];
  static const _brightness = [0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100];
  static const _motionSleep = [0, 1, 2, 5, 10, 15, 30, 60];

  Settings get s => AppState.I.settings.value;
  void _set(Settings n) {
    AppState.I.updateSettings(n);
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
    AppState.I.motionNow.addListener(_onMotion);
    _loadFreeSpace();
    AppState.I.motionAvailable.addListener(_onMotion);
    AppState.I.api.albums().then((a) {
      if (mounted) setState(() => _albums = a);
    }, onError: (_) {});
    AppState.I.api.serverVersion().then((v) {
      if (mounted) setState(() => _serverVersion = v);
    }, onError: (_) {});
  }

  /// The lettering on a real photo, to choose font / template and size by eye.
  Future<void> _preview({bool templates = false}) async {
    await Navigator.of(context).push(fadeRoute(StylePreviewScreen(templates: templates)));
    if (!mounted) return;
    setState(() {});
    _focus.requestFocus();
  }

  String? _freeSpace;

  static String _hhmm(int minutes) => '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

  Future<void> _loadFreeSpace() async {
    try {
      final f = await AppState.I.frameInfo();
      if (mounted) setState(() => _freeSpace = fmtBytes(f['storageFree'] as num?));
    } catch (_) {}
  }

  void _onMotion() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    AppState.I.motionNow.removeListener(_onMotion);
    AppState.I.motionAvailable.removeListener(_onMotion);
    _focus.dispose();
    super.dispose();
  }

  V _cycle<V>(List<V> list, V current, int dir) {
    final i = list.indexOf(current);
    return list[((i < 0 ? 0 : i) + dir) % list.length];
  }

  String _secs(int v) => v < 60 ? '$v seconds' : (v == 60 ? '1 minute' : '${v ~/ 60} minutes');

  List<(String, String)> get _sources => [
    ('all', 'All photos'),
    ('favorites', 'Favorites'),
    if (GooglePhotos.I.items.isNotEmpty) ('google', 'Google Photos'),
    if (GooglePhotos.I.items.isNotEmpty) ('mixed', 'Immich + Google Photos'),
    for (final a in _albums) ('album:${a.id}', a.name),
  ];

  String get _sourceLabel {
    for (final (id, label) in _sources) {
      if (id == s.source) return label;
    }
    return s.source.startsWith('album:') ? 'An album' : 'All photos';
  }

  List<_Row> _rows() {
    final creds = AppState.I.creds.value;
    final host = creds == null ? '' : Uri.tryParse(creds.server)?.authority ?? creds.server;
    return [
      const _Row.header('SLIDESHOW'),
      _Row(
        Icons.photo_library_outlined,
        'Photos from',
        value: _sourceLabel,
        change: (d) {
          final ids = _sources.map((e) => e.$1).toList();
          _set(s.copyWith(source: _cycle(ids, s.source, d)));
        },
      ),
      _Row(
        Icons.timer_outlined,
        'Each photo for',
        value: _secs(s.interval),
        change: (d) => _set(s.copyWith(interval: _cycle(_intervals, s.interval, d))),
      ),
      _Row(
        Icons.crop_free_rounded,
        'Framing',
        value: switch (s.fit) {
          SlideFit.smart => 'Smart',
          SlideFit.fill => 'Fill the screen',
          SlideFit.fit => 'Show whole photo',
        },
        change: (d) => _set(s.copyWith(fit: _cycle(SlideFit.values, s.fit, d))),
      ),
      _Row(
        Icons.motion_photos_on_outlined,
        'Slow pan & zoom',
        // Off → Low → Medium → High (one setting step = one ◀ ▶ press).
        value: !s.kenBurns ? 'Off' : const ['Low', 'Medium', 'High'][s.kenBurnsLevel - 1],
        change: (d) {
          final now = s.kenBurns ? s.kenBurnsLevel : 0;
          final next = (now + d) % 4;
          _set(next == 0 ? s.copyWith(kenBurns: false) : s.copyWith(kenBurns: true, kenBurnsLevel: next));
        },
      ),
      _Row(
        Icons.dashboard_customize_outlined,
        'Template',
        value: s.template.label,
        change: (d) => _set(s.copyWith(template: _cycle(SlideTemplate.values, s.template, d))),
        activate: () => _preview(templates: true),
      ),
      _Row(
        Icons.text_fields_rounded,
        'Font',
        value: s.textSize == 100 ? s.font.label : '${s.font.label}  ·  ${s.textSize}%',
        change: (d) => _set(s.copyWith(font: _cycle(SlideFont.values, s.font, d))),
        activate: _preview,
      ),
      _Row(
        Icons.schedule_rounded,
        'Clock',
        value: s.showClock ? 'On' : 'Off',
        change: (_) => _set(s.copyWith(showClock: !s.showClock)),
      ),
      _Row(
        Icons.place_outlined,
        'Date & place',
        value: s.showCaption ? 'On' : 'Off',
        change: (_) => _set(s.copyWith(showCaption: !s.showCaption)),
      ),
      const _Row.header('FRAME'),
      _Row(
        Icons.brightness_6_outlined,
        'Brightness',
        value: s.brightness == 0 ? 'System' : '${s.brightness}%',
        change: (d) => _set(s.copyWith(brightness: _cycle(_brightness, s.brightness, d))),
      ),
      _Row(
        Icons.power_settings_new_rounded,
        'On hours',
        value: s.scheduleOn ? '${_hhmm(s.wakeAt)} – ${_hhmm(s.sleepAt)}' : 'Always on',
        change: (_) => _set(s.copyWith(scheduleOn: !s.scheduleOn)),
      ),
      if (s.scheduleOn) ...[
        _Row(
          Icons.wb_twilight_rounded,
          'Wake up at',
          value: _hhmm(s.wakeAt),
          change: (d) => _set(s.copyWith(wakeAt: (s.wakeAt + d * 30) % (24 * 60))),
        ),
        _Row(
          Icons.bedtime_off_outlined,
          'Go to sleep at',
          value: _hhmm(s.sleepAt),
          change: (d) => _set(s.copyWith(sleepAt: (s.sleepAt + d * 30) % (24 * 60))),
        ),
      ],
      _Row(
        Icons.bedtime_outlined,
        'Screensaver',
        value: s.screensaverMinutes == 0 ? 'Off' : 'After ${plural(s.screensaverMinutes, 'minute')}',
        change: (d) => _set(s.copyWith(screensaverMinutes: _cycle(_screensaver, s.screensaverMinutes, d))),
      ),
      if (AppState.I.motionAvailable.value != false) ...[
        _Row(
          Icons.nights_stay_outlined,
          'Sleep when nobody\'s around',
          value: s.motionSleepMinutes == 0 ? 'Off' : 'After ${plural(s.motionSleepMinutes, 'minute')}',
          change: (d) => _set(s.copyWith(motionSleepMinutes: _cycle(_motionSleep, s.motionSleepMinutes, d))),
        ),
        _Row(
          Icons.sensors_rounded,
          'Motion sensor',
          value: AppState.I.motionAvailable.value == null
              ? 'Checking…'
              : (AppState.I.motionNow.value ? 'Movement detected' : 'No movement'),
        ),
      ],
      _Row(
        Icons.play_circle_outline_rounded,
        'Start with slideshow',
        value: s.startInSlideshow ? 'On' : 'Off',
        change: (_) => _set(s.copyWith(startInSlideshow: !s.startInSlideshow)),
      ),
      _Row(
        Icons.storage_rounded,
        'Storage & stats',
        value: _freeSpace == null ? null : '$_freeSpace free',
        activate: () async {
          await Navigator.of(context).push(fadeRoute(const StatsScreen()));
          _loadFreeSpace();
        },
      ),
      _Row(Icons.apps_rounded, 'Switch to another app', activate: () => Navigator.of(context).push(fadeRoute(const AppsScreen()))),
      const _Row.header('ACCOUNTS'),
      _Row(
        Icons.add_to_photos_outlined,
        'Google Photos',
        value: !GooglePhotos.I.connected
            ? 'Not connected'
            : (GooglePhotos.I.items.isEmpty ? 'Connected' : plural(GooglePhotos.I.items.length, 'photo')),
        activate: () async {
          await Navigator.of(context).push(fadeRoute(const GooglePhotosScreen()));
          if (mounted) setState(() {});
        },
      ),
      _Row(Icons.dns_outlined, 'Server', value: _serverVersion == null ? host : '$host  ·  v$_serverVersion'),
      _Row(Icons.person_outline_rounded, 'Signed in as', value: creds?.userName.isNotEmpty == true ? creds!.userName : '—'),
      _Row(
        Icons.link_off_rounded,
        'Disconnect and pair again',
        activate: () async {
          await AppState.I.signOut();
          if (!mounted) return;
          Navigator.of(context).pushAndRemoveUntil(fadeRoute(const PairingScreen()), (_) => false);
        },
      ),
    ];
  }

  void _move(List<_Row> rows, int dir) {
    var i = _index;
    do {
      i += dir;
    } while (i >= 0 && i < rows.length && rows[i].isHeader);
    if (i < 0 || i >= rows.length) return;
    setState(() => _index = i);
    final ctx = _keys[i]?.currentContext;
    if (ctx != null) Scrollable.ensureVisible(ctx, alignment: 0.5, duration: kMed, curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows();
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const SoftBackdrop(assetId: null),
          SafeArea(
            child: Focus(
              focusNode: _focus,
              onKeyEvent: (_, e) {
                final k = e.logicalKey;
                final row = rows[_index];
                if (Keys.isSelect(k)) {
                  if (e is KeyDownEvent) {
                    if (row.activate != null) {
                      row.activate!();
                    } else {
                      row.change?.call(1);
                    }
                  }
                  return KeyEventResult.handled;
                }
                if (!Keys.isPress(e)) return KeyEventResult.ignored;
                if (k == LogicalKeyboardKey.arrowUp) {
                  _move(rows, -1);
                } else if (k == LogicalKeyboardKey.arrowDown) {
                  _move(rows, 1);
                } else if (k == LogicalKeyboardKey.arrowLeft) {
                  row.change?.call(-1);
                } else if (k == LogicalKeyboardKey.arrowRight) {
                  row.change?.call(1);
                } else if (k == Keys.menu && e is KeyDownEvent) {
                  Navigator.of(context).maybePop();
                } else {
                  return KeyEventResult.ignored;
                }
                return KeyEventResult.handled;
              },
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(48, 40, 48, 80),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text('Settings', style: T.display),
                        const SizedBox(height: 8),
                        Text('▲ ▼ choose     ◀ ▶ change     OK  open     Back  done', style: T.caption),
                        const SizedBox(height: 18),
                        for (var i = 0; i < rows.length; i++)
                          KeyedSubtree(
                            key: _keys.putIfAbsent(i, GlobalKey.new),
                            child: rows[i].isHeader ? _header(rows[i]) : _tile(rows[i], i == _index),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(_Row r) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 26, 0, 10),
    child: Text(r.label, style: T.overline),
  );

  Widget _tile(_Row r, bool focused) {
    final fg = focused ? C.bg : C.text;
    final sub = focused ? const Color(0xFF3A3F52) : C.muted;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: AnimatedScale(
        scale: focused ? 1.02 : 1,
        duration: kFast,
        child: AnimatedContainer(
          duration: kFast,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
          decoration: BoxDecoration(color: focused ? Colors.white : const Color(0x14FFFFFF), borderRadius: BorderRadius.circular(16)),
          child: Row(
            children: [
              Icon(r.icon, color: focused ? C.bg : C.muted, size: 24),
              const SizedBox(width: 18),
              Expanded(
                child: Text(
                  r.label,
                  style: T.body.copyWith(color: fg, fontWeight: FontWeight.w500),
                ),
              ),
              if (r.value != null) ...[
                if (focused && r.change != null) Icon(Icons.chevron_left_rounded, color: sub, size: 24),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: Text(
                    r.value!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: T.body.copyWith(color: sub),
                  ),
                ),
                if (focused && r.change != null) Icon(Icons.chevron_right_rounded, color: sub, size: 24),
              ],
              if (r.activate != null) ...[
                if (r.value != null) const SizedBox(width: 10),
                Icon(Icons.arrow_forward_rounded, color: sub, size: 22),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
