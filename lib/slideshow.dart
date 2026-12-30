import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'actions.dart';
import 'api.dart';
import 'app_state.dart';
import 'feed.dart';
import 'settings.dart';
import 'slide_overlay.dart';
import 'theme.dart';
import 'widgets.dart';

class SlideshowScreen extends StatefulWidget {
  const SlideshowScreen({super.key, required this.source, this.title, this.screensaver = false});

  final SlideSource source;
  final String? title;
  final bool screensaver;

  /// Number of slideshows on the navigator stack (used by the screensaver).
  static int active = 0;

  @override
  State<SlideshowScreen> createState() => _SlideshowScreenState();
}

class _SlideshowScreenState extends State<SlideshowScreen> {
  static const _fade = Duration(milliseconds: 1400);

  final _focus = FocusNode(debugLabel: 'slideshow');
  final List<Asset> _history = [];
  final List<Asset> _queue = [];
  int _pos = -1;
  Asset? _current;
  int _serial = 0;

  Timer? _timer;
  Timer? _hudTimer;
  bool _paused = false;
  bool _hud = true;
  bool _busy = false;
  Future<void>? _filling;
  late SlideSource _source = widget.source;
  int _fails = 0;
  int _emptyBatches = 0;
  String? _error;

  ImmichApi get api => AppState.I.api;
  Settings get settings => AppState.I.settings.value;

  @override
  void initState() {
    super.initState();
    SlideshowScreen.active++;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      _next();
    });
    _flashHud();
  }

  @override
  void dispose() {
    SlideshowScreen.active--;
    _timer?.cancel();
    _hudTimer?.cancel();
    _focus.dispose();
    super.dispose();
  }

  int get _decodeW {
    final s = MediaQuery.sizeOf(context);
    return (s.longestSide * MediaQuery.devicePixelRatioOf(context)).round();
  }

  ImageProvider _provider(Asset a) => api.preview(a.id, width: _decodeW);

  // ---------- queue ----------

  /// Callers share one running fetch, so waiting for it really waits.
  Future<void> _fill() => _filling ??= _fetch().whenComplete(() => _filling = null);

  Future<void> _fetch() async {
    final source = _source;
    try {
      final batch = (await source.nextBatch()).where((a) => !a.isVideo).toList();
      if (source != _source) return; // "Photos from" changed meanwhile
      if (batch.isEmpty) {
        _emptyBatches++;
      } else {
        _emptyBatches = 0;
        _queue.addAll(batch);
      }
    } catch (e) {
      if (source != _source) return;
      _error = '$e';
      _emptyBatches++;
    }
  }

  Future<Asset?> _take() async {
    while (_queue.isEmpty) {
      if (_emptyBatches >= 3) return null;
      await _fill();
      if (!mounted) return null;
    }
    return _queue.removeAt(0);
  }

  /// Warm the decode of the upcoming photo so the crossfade starts instantly.
  Future<void> _prefetch() async {
    if (_pos < _history.length - 1) {
      precacheImage(_provider(_history[_pos + 1]), context, onError: (_, _) {});
      return;
    }
    if (_queue.isEmpty) await _fill();
    if (mounted && _queue.isNotEmpty) {
      precacheImage(_provider(_queue.first), context, onError: (_, _) {});
    }
  }

  // ---------- playback ----------

  Future<void> _next() async {
    if (_busy) return;
    _busy = true;
    _timer?.cancel();
    try {
      Asset? a;
      if (_pos < _history.length - 1) {
        a = _history[_pos + 1];
      } else {
        a = await _take();
        if (a == null) {
          if (mounted) setState(() => _error ??= 'There are no photos to show.');
          return;
        }
        _history.add(a);
        if (_history.length > 300) {
          _history.removeAt(0);
          _pos--;
        }
      }
      _pos++;
      await _show(a);
    } finally {
      _busy = false;
    }
  }

  Future<void> _prev() async {
    if (_busy || _pos <= 0) return;
    _busy = true;
    _timer?.cancel();
    try {
      _pos--;
      await _show(_history[_pos]);
    } finally {
      _busy = false;
    }
  }

  Future<void> _show(Asset a) async {
    var failed = false;
    await precacheImage(
      _provider(a),
      context,
      onError: (_, _) => failed = true,
    ).timeout(const Duration(seconds: 25), onTimeout: () => failed = true);
    if (!mounted) return;
    // The menu opened while this photo was loading: stay on the photo the
    // menu is about. (_closeMenu restarts the timer; this one comes next.)
    final cur = _current;
    if (_menu && cur != null) {
      final i = _history.indexWhere((h) => h.id == cur.id);
      if (i >= 0) _pos = i;
      return;
    }
    if (failed) {
      _fails++;
      if (_fails < 6) {
        _busy = false;
        unawaited(_next());
      } else {
        setState(() => _error = 'Couldn\'t load photos from the server.');
      }
      return;
    }
    _fails = 0;
    AppState.I.photosShown++;
    AppState.I.lastShown = a;
    _source.shown(a); // no-repeat bookkeeping (counts only what was really displayed)
    setState(() {
      _current = a;
      _serial++;
      _error = null;
    });
    _schedule();
    unawaited(_prefetch());
  }

  void _schedule() {
    _timer?.cancel();
    _timer = Timer(Duration(seconds: settings.interval), () {
      if (!mounted) return;
      if (_paused || _menu || _inSettings || AppState.I.sleeping.value) {
        _schedule();
      } else {
        _next();
      }
    });
  }

  void _flashHud() {
    setState(() => _hud = true);
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _hud = false);
    });
  }

  // ---------- settings ----------

  bool _inSettings = false;

  /// Settings on top of the slideshow, which waits and then carries on with
  /// the new settings.
  Future<void> _openSettings() async {
    if (_inSettings) return;
    final before = settings.source;
    final nav = Navigator.of(context);
    final here = ModalRoute.of(context);
    // Settings left open: go back to the photos when the screensaver is due.
    void onIdle() => nav.popUntil((r) => r == here);

    _timer?.cancel();
    setState(() {
      _inSettings = true;
      _hud = false;
    });
    AppState.I.idleTick.addListener(onIdle);
    try {
      await nav.push(fadeRoute(const SettingsScreen()));
    } finally {
      AppState.I.idleTick.removeListener(onIdle);
    }
    if (!mounted) return; // disconnected from the server
    setState(() => _inSettings = false);
    _focus.requestFocus();

    // Follow a new "Photos from", unless this slideshow plays something else
    // (an album or memory opened from Home).
    final src = _source;
    if (settings.source != before && src is BagSource && src.key == BagSource.fromSetting(before).key) {
      _source = BagSource.fromSetting(settings.source);
      _queue.clear();
      if (_pos < _history.length - 1) _history.removeRange(_pos + 1, _history.length);
      _emptyBatches = 0;
      _error = null;
      _next();
    }
    _schedule(); // also covers a photo that was still loading
  }

  // ---------- photo menu ----------

  bool _menu = false;
  final _menuKey = GlobalKey<PhotoActionsPanelState>();

  void _backInMenu() {
    final panel = _menuKey.currentState;
    if (panel != null) {
      panel.handleBack();
    } else {
      _closeMenu();
    }
  }

  void _openMenu() {
    if (_current == null) return;
    _timer?.cancel(); // paused until the menu is hidden
    setState(() {
      _menu = true;
      _hud = false;
    });
  }

  void _closeMenu() {
    if (!_menu) return;
    setState(() => _menu = false);
    _focus.requestFocus();
    _schedule(); // give the photo a full interval after the menu closes
  }

  /// The photo was trashed or archived in Immich: drop it and show the next.
  void _onRemoved(Asset a) {
    setState(() => _menu = false);
    _focus.requestFocus();
    final i = _history.indexWhere((h) => h.id == a.id);
    if (i >= 0) {
      _history.removeAt(i);
      if (i <= _pos) _pos--;
    }
    _queue.removeWhere((q) => q.id == a.id);
    final src = _source;
    if (src is FeedSource) src.feed.remove(a.id);
    src.forget(a.id);
    _busy = false;
    _next();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    final k = e.logicalKey;
    if (!Keys.isPress(e)) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowRight) {
      _next();
      _flashHud();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft) {
      _prev();
      _flashHud();
      return KeyEventResult.handled;
    }
    if (e is! KeyDownEvent) return KeyEventResult.handled;
    // Slideshow button: photo menu.
    if (k == Keys.play) {
      _openMenu();
      return KeyEventResult.handled;
    }
    if (k == Keys.menu) {
      _openSettings();
      return KeyEventResult.handled;
    }
    // The screensaver works exactly like a slideshow; only Back leaves it.
    if (Keys.isSelect(k)) {
      setState(() => _paused = !_paused);
      _flashHud();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown) {
      _flashHud();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ---------- build ----------

  @override
  Widget build(BuildContext context) {
    final s = settings;
    final a = _current;

    return PopScope(
      canPop: !_menu,
      onPopInvokedWithResult: (didPop, _) {
        // Back with the menu open: close it (or the album list) and keep playing.
        if (!didPop) _backInMenu();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _focus,
          onKeyEvent: _onKey,
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedSwitcher(
                duration: _fade,
                switchInCurve: Curves.easeInOut,
                switchOutCurve: Curves.easeInOut,
                layoutBuilder: (cur, prev) => Stack(fit: StackFit.expand, children: [...prev, ?cur]),
                child: a == null
                    ? const SizedBox.expand()
                    : SlidePhoto(
                        key: ValueKey(_serial),
                        asset: a,
                        image: _provider(a),
                        fit: s.fit,
                        kenBurns: s.kenBurns,
                        level: s.kenBurnsLevel,
                        frozen: _menu || _paused || _inSettings,
                        duration: Duration(seconds: s.interval) + _fade * 2,
                      ),
              ),

              if (a == null) _error != null ? StatusView.message(_error!, icon: Icons.photo_outlined) : const StatusView.loading(),

              if (a != null)
                SlideOverlay(
                  asset: a,
                  template: s.template,
                  font: s.font,
                  scale: s.textSize / 100,
                  showClock: s.showClock,
                  showCaption: s.showCaption,
                  hud: _hud,
                  fade: _fade,
                ),

              // HUD
              Positioned(
                left: 40,
                right: 40,
                top: 32,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: _hud || _paused ? 1 : 0,
                    duration: kMed,
                    child: Row(
                      children: [
                        _chip(Icons.slideshow_rounded, widget.screensaver ? 'Screensaver' : (widget.title ?? 'Slideshow')),
                        if (_paused) ...[const SizedBox(width: 10), _chip(Icons.pause_rounded, 'Paused')],
                        const Spacer(),
                        AnimatedOpacity(
                          opacity: _hud ? 1 : 0,
                          duration: kMed,
                          child: _chip(null, '◀ ▶  skip     OK  pause     Back  exit'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Photo menu (slideshow button).
              if (a != null)
                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: !_menu,
                    child: AnimatedOpacity(
                      opacity: _menu ? 1 : 0,
                      duration: kMed,
                      child: const ColoredBox(color: Color(0x66000000)),
                    ),
                  ),
                ),
              if (a != null && _menu)
                Positioned.fill(
                  child: PhotoActionsPanel(
                    key: _menuKey,
                    asset: a,
                    onClose: _closeMenu,
                    onRemoved: _onRemoved,
                    onChanged: () => setState(() {}),
                    leading: [
                      PanelAction(
                        _paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                        _paused ? 'Resume slideshow' : 'Pause on this photo',
                        () {
                          setState(() => _paused = !_paused);
                          _closeMenu();
                          _flashHud();
                        },
                      ),
                    ],
                    trailing: [
                      PanelAction(
                        Icons.close_rounded,
                        widget.screensaver ? 'Close screensaver' : 'Stop slideshow',
                        () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(IconData? icon, String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
    decoration: BoxDecoration(color: const Color(0x8C000000), borderRadius: BorderRadius.circular(30)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 18, color: Colors.white), const SizedBox(width: 8)],
        Text(text, style: T.label.copyWith(fontSize: 15, color: Colors.white)),
      ],
    ),
  );
}

/// One photo, framed for the screen, with optional Ken Burns motion.
class SlidePhoto extends StatefulWidget {
  const SlidePhoto({
    super.key,
    required this.asset,
    required this.image,
    required this.fit,
    required this.kenBurns,
    required this.duration,
    this.frozen = false,
    this.level = 2,
  });

  /// Pan & zoom amount: 1 low, 2 medium, 3 high.
  final int level;

  /// Pan & zoom holds still (menu open / paused).
  final bool frozen;

  final Asset asset;
  final ImageProvider image;
  final SlideFit fit;
  final bool kenBurns;
  final Duration duration;

  @override
  State<SlidePhoto> createState() => _SlidePhotoState();
}

class _SlidePhotoState extends State<SlidePhoto> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration);
  late final math.Random _rnd = math.Random(widget.asset.id.hashCode);
  late final Alignment _from = _randomAlign();
  late final Alignment _to = _randomAlign();
  late final bool _zoomIn = _rnd.nextBool();

  // Per level (low / medium / high): how far the zoom goes and how far the
  // focus point can wander across the photo.
  static const _zoomFill = [0.06, 0.13, 0.24];
  static const _zoomWhole = [0.025, 0.05, 0.10];
  static const _wander = [0.45, 0.8, 1.0];

  int get _lvl => widget.level.clamp(1, 3) - 1;

  Alignment _randomAlign() {
    final w = _wander[_lvl];
    return Alignment((_rnd.nextDouble() * 2 - 1) * w, (_rnd.nextDouble() * 2 - 1) * w);
  }

  @override
  void initState() {
    super.initState();
    if (widget.kenBurns && !widget.frozen) _c.forward();
  }

  @override
  void didUpdateWidget(SlidePhoto old) {
    super.didUpdateWidget(old);
    if (!widget.kenBurns || old.frozen == widget.frozen) return;
    if (widget.frozen) {
      _c.stop();
    } else {
      _c.forward(); // continues from where it stopped
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final screen = box.maxWidth / box.maxHeight;
        final photo = widget.asset.aspect;
        bool cover;
        switch (widget.fit) {
          case SlideFit.fill:
            cover = true;
          case SlideFit.fit:
            cover = false;
          case SlideFit.smart:
            // Fill when the photo's shape is close to the screen's; otherwise show it whole.
            cover = photo != null && (photo >= 1) == (screen >= 1) && (photo / screen - 1).abs() < 0.38;
        }

        final img = Image(
          image: widget.image,
          fit: cover ? BoxFit.cover : BoxFit.contain,
          width: double.infinity,
          height: double.infinity,
          filterQuality: FilterQuality.low,
          gaplessPlayback: true,
        );

        final zoom = cover ? _zoomFill[_lvl] : _zoomWhole[_lvl];
        final moving = !widget.kenBurns
            ? img
            : AnimatedBuilder(
                animation: _c,
                child: img,
                builder: (_, child) {
                  final t = Curves.easeInOutSine.transform(_c.value);
                  final scale = _zoomIn ? 1 + zoom * t : 1 + zoom * (1 - t);
                  return Transform.scale(scale: scale, alignment: Alignment.lerp(_from, _to, t)!, child: child);
                },
              );

        if (cover) return ClipRect(child: moving);
        return Stack(
          fit: StackFit.expand,
          children: [
            SoftBackdrop(assetId: widget.asset.id, dim: 0.35),
            ClipRect(child: moving),
          ],
        );
      },
    );
  }
}
