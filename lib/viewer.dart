import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'actions.dart';
import 'api.dart';
import 'app_state.dart';
import 'feed.dart';
import 'slideshow.dart';
import 'theme.dart';
import 'tv.dart';
import 'widgets.dart';

class ViewerScreen extends StatefulWidget {
  const ViewerScreen({super.key, required this.feed, required this.initialIndex});
  final AssetFeed feed;
  final int initialIndex;

  @override
  State<ViewerScreen> createState() => _ViewerScreenState();
}

class _ViewerScreenState extends State<ViewerScreen> {
  late final PageController _pc = PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;
  final _root = FocusNode(debugLabel: 'viewer');
  final _bar = FocusNode(debugLabel: 'viewer-bar');
  bool _overlay = false;
  bool _info = false;
  bool _hint = true;
  Timer? _hideTimer;

  VideoPlayerController? _video;
  String? _videoId;
  bool _videoFailed = false;

  AssetFeed get feed => widget.feed;
  List<Asset> get items => feed.items;
  Asset get asset => items[_index];
  ImmichApi get api => AppState.I.api;

  @override
  void initState() {
    super.initState();
    feed.addListener(_onFeed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _root.requestFocus();
      _precache();
    });
    _prepareVideo();
    Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _hint = false);
    });
  }

  @override
  void dispose() {
    feed.removeListener(_onFeed);
    _hideTimer?.cancel();
    _video?.dispose();
    _pc.dispose();
    _root.dispose();
    _bar.dispose();
    AppState.I.suppressScreensaver = false;
    super.dispose();
  }

  void _onFeed() {
    if (mounted) setState(() {});
  }

  int get _decodeW {
    final s = MediaQuery.sizeOf(context);
    return (s.longestSide * MediaQuery.devicePixelRatioOf(context)).round();
  }

  void _precache() {
    for (final d in const [1, -1, 2]) {
      final i = _index + d;
      if (i >= 0 && i < items.length && !items[i].isVideo) {
        precacheImage(api.preview(items[i].id, width: _decodeW), context, onError: (_, _) {});
      }
    }
  }

  void _go(int d) {
    final ni = _index + d;
    if (ni < 0) return;
    if (ni >= items.length) {
      if (feed.hasMore) feed.loadMore();
      return;
    }
    setState(() {
      _index = ni;
      _info = _info && _overlay;
    });
    _pc.animateToPage(ni, duration: const Duration(milliseconds: 420), curve: Curves.easeInOutCubic);
    if (ni > items.length - 8) feed.loadMore();
    _prepareVideo();
    _precache();
    if (_overlay) _armHide();
  }

  Future<void> _prepareVideo() async {
    final old = _video;
    _video = null;
    _videoId = null;
    _videoFailed = false;
    AppState.I.suppressScreensaver = false;
    await old?.dispose();
    if (!mounted || !asset.isVideo) return;
    final id = asset.id;
    final c = VideoPlayerController.networkUrl(api.videoUri(id), httpHeaders: api.headers);
    _video = c;
    _videoId = id;
    try {
      await c.initialize();
      if (!mounted || _video != c) return;
      AppState.I.suppressScreensaver = true;
      await c.play();
      setState(() {});
    } catch (_) {
      if (mounted && _video == c) setState(() => _videoFailed = true);
    }
  }

  void _togglePlay() {
    final v = _video;
    if (v == null || !v.value.isInitialized) return;
    v.value.isPlaying ? v.pause() : v.play();
    setState(() {});
  }

  // ---------- overlay ----------

  void _showOverlay() {
    setState(() {
      _overlay = true;
      _hint = false;
    });
    _bar.requestFocus();
    _armHide();
  }

  void _hideOverlay() {
    _hideTimer?.cancel();
    setState(() {
      _overlay = false;
      _info = false;
    });
    _root.requestFocus();
  }

  void _armHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 7), () {
      if (mounted && _overlay && !_info) _hideOverlay();
    });
  }

  Future<void> _toggleFavorite() async {
    final a = asset;
    final v = !a.isFavorite;
    setState(() => a.isFavorite = v);
    try {
      await api.setFavorite(a.id, v);
      if (mounted) {
        showToast(
          context,
          v ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          v ? 'Added to favorites' : 'Removed from favorites',
          iconColor: v ? C.heart : C.text,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => a.isFavorite = !v);
        showToast(context, Icons.error_outline_rounded, 'Couldn\'t update favorite');
      }
    }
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
    _hideTimer?.cancel();
    setState(() {
      _menu = true;
      _overlay = false;
      _info = false;
    });
  }

  void _closeMenu() {
    if (!_menu) return;
    setState(() => _menu = false);
    _root.requestFocus();
  }

  void _onRemoved(Asset a) {
    setState(() => _menu = false);
    feed.remove(a.id);
    if (items.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _index = _index.clamp(0, items.length - 1));
    _pc.jumpToPage(_index);
    _root.requestFocus();
    _prepareVideo();
    _precache();
  }

  void _slideshow() {
    _video?.pause();
    Navigator.of(context).push(fadeRoute(SlideshowScreen(source: FeedSource(feed, start: _index))));
  }

  KeyEventResult _onRootKey(FocusNode _, KeyEvent e) {
    final k = e.logicalKey;
    if (Keys.isSelect(k)) {
      if (e is KeyDownEvent) {
        if (asset.isVideo) _togglePlay();
        _showOverlay();
      }
      return KeyEventResult.handled;
    }
    if (!Keys.isPress(e)) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowLeft) {
      _go(-1);
    } else if (k == LogicalKeyboardKey.arrowRight) {
      _go(1);
    } else if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown || k == Keys.menu) {
      if (e is KeyDownEvent) _showOverlay();
    } else if (k == Keys.play) {
      if (e is KeyDownEvent) _openMenu();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _onBarKey(KeyEvent e) {
    _armHide();
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown || k == Keys.menu) {
      _hideOverlay();
      return KeyEventResult.handled;
    }
    if (k == Keys.play) {
      _openMenu();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ---------- build ----------

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const Scaffold(body: StatusView.loading());
    if (_index >= items.length) _index = items.length - 1;
    final portrait = MediaQuery.sizeOf(context).height > MediaQuery.sizeOf(context).width;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_menu) {
          _backInMenu();
        } else if (_overlay || _info) {
          _hideOverlay();
        } else {
          Navigator.of(context).pop(_index);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _root,
          onKeyEvent: _onRootKey,
          child: Stack(
            fit: StackFit.expand,
            children: [
              PageView.builder(
                controller: _pc,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: items.length,
                itemBuilder: (_, i) => _page(i),
              ),
              _bottomOverlay(portrait),
              _infoPanel(portrait),
              if (_menu) ...[
                const Positioned.fill(child: ColoredBox(color: Color(0x66000000))),
                Positioned.fill(
                  child: PhotoActionsPanel(
                    key: _menuKey,
                    asset: asset,
                    onClose: _closeMenu,
                    onRemoved: _onRemoved,
                    onChanged: () => setState(() {}),
                    trailing: [
                      PanelAction(Icons.slideshow_rounded, 'Slideshow from here', () {
                        _closeMenu();
                        _slideshow();
                      }),
                    ],
                  ),
                ),
              ],
              // First-open hint
              Positioned(
                left: 0,
                right: 0,
                bottom: 36,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: _hint && !_overlay ? 1 : 0,
                    duration: kMed,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                        decoration: BoxDecoration(color: const Color(0xB3000000), borderRadius: BorderRadius.circular(30)),
                        child: Text('◀ ▶  browse     OK  options', style: T.label.copyWith(color: const Color(0xE6FFFFFF))),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _page(int i) {
    final a = items[i];
    final v = _video;
    final showVideo = a.isVideo && a.id == _videoId && v != null && v.value.isInitialized;
    return Stack(
      fit: StackFit.expand,
      children: [
        SoftBackdrop(assetId: a.id, dim: 0.5),
        if (showVideo)
          Center(
            child: AspectRatio(aspectRatio: v.value.aspectRatio, child: VideoPlayer(v)),
          )
        else
          NetImage(
            api.preview(a.id, width: _decodeW),
            fit: BoxFit.contain,
            placeholder: Colors.transparent,
          ),
        if (a.isVideo && !showVideo)
          Center(
            child: _videoFailed && a.id == _videoId
                ? const StatusView.message('This video can\'t be played on the frame.', icon: Icons.videocam_off_outlined)
                : const SizedBox(width: 44, height: 44, child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white)),
          ),
      ],
    );
  }

  Widget _bottomOverlay(bool portrait) {
    final a = asset;
    final when = a.takenAt;
    final details = [
      if (when != null) fmtTime(when),
      if (a.place.isNotEmpty) a.place,
      feed.hasMore ? '${_index + 1}' : '${_index + 1} of ${items.length}',
    ].join('   ·   ');

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(when != null ? fmtDate(when, weekday: true) : a.fileName, style: T.title),
        const SizedBox(height: 6),
        Text(details, style: T.body.copyWith(color: const Color(0xCCFFFFFF))),
      ],
    );

    final bar = TvButtonBar(
      focusNode: _bar,
      onKey: _onBarKey,
      actions: [
        if (a.isVideo)
          TvAction(
            _video?.value.isPlaying == true ? Icons.pause_rounded : Icons.play_arrow_rounded,
            _video?.value.isPlaying == true ? 'Pause' : 'Play',
            _togglePlay,
          ),
        if (!a.isGoogle)
          TvAction(
            a.isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            a.isFavorite ? 'Favorited' : 'Favorite',
            _toggleFavorite,
            active: a.isFavorite,
          ),
        TvAction(Icons.info_outline_rounded, 'Details', () {
          setState(() => _info = !_info);
          _armHide();
        }),
        TvAction(Icons.slideshow_rounded, 'Slideshow', _slideshow),
        TvAction(Icons.more_horiz_rounded, '', _openMenu),
      ],
    );

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !_overlay,
        child: AnimatedOpacity(
          opacity: _overlay ? 1 : 0,
          duration: kMed,
          child: AnimatedSlide(
            offset: _overlay ? Offset.zero : const Offset(0, 0.15),
            duration: kMed,
            curve: Curves.easeOutCubic,
            child: Container(
              padding: const EdgeInsets.fromLTRB(48, 90, 48, 40),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Color(0xE6000000), Color(0x99000000), Color(0x00000000)],
                  stops: [0, 0.55, 1],
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (a.isVideo && _video != null) ...[_VideoProgress(controller: _video!), const SizedBox(height: 22)],
                  if (portrait) ...[
                    text,
                    const SizedBox(height: 22),
                    bar,
                  ] else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(child: text),
                        const SizedBox(width: 24),
                        bar,
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _infoPanel(bool portrait) {
    final a = asset;
    final e = a.exif;
    final when = a.takenAt;
    final camera = [e['make'], e['model']].whereType<String>().join(' ').trim();
    final shot = [
      if (e['fNumber'] != null) 'ƒ/${(e['fNumber'] as num).toStringAsFixed(1)}',
      if (e['exposureTime'] != null) '${e['exposureTime']} s',
      if (e['focalLength'] != null) '${(e['focalLength'] as num).round()} mm',
      if (e['iso'] != null) 'ISO ${e['iso']}',
    ].join('   ');
    final w = a.json['width'] ?? e['exifImageWidth'];
    final h = a.json['height'] ?? e['exifImageHeight'];
    final bytes = (e['fileSizeInByte'] as num?)?.toDouble();
    final file = [if (w != null && h != null) '$w × $h', if (bytes != null) '${(bytes / 1048576).toStringAsFixed(1)} MB'].join('   ·   ');
    final people = a.peopleNames;

    Widget row(IconData icon, String title, [String? sub]) => Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: C.muted, size: 22),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: T.label),
                if (sub != null && sub.isNotEmpty) ...[const SizedBox(height: 3), Text(sub, style: T.caption)],
              ],
            ),
          ),
        ],
      ),
    );

    final panelW = portrait ? MediaQuery.sizeOf(context).width : 420.0;
    return Positioned(
      top: portrait ? null : 0,
      bottom: portrait ? 0 : 0,
      right: 0,
      width: panelW,
      height: portrait ? MediaQuery.sizeOf(context).height * 0.55 : null,
      child: IgnorePointer(
        ignoring: !_info,
        child: AnimatedSlide(
          offset: _info ? Offset.zero : (portrait ? const Offset(0, 1) : const Offset(1, 0)),
          duration: kMed,
          curve: Curves.easeOutCubic,
          child: Container(
            color: const Color(0xF2151822),
            padding: const EdgeInsets.fromLTRB(36, 44, 36, 36),
            child: SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('DETAILS', style: T.overline),
                  const SizedBox(height: 22),
                  if (when != null) row(Icons.calendar_today_rounded, fmtDate(when, weekday: true), fmtTime(when)),
                  if (a.place.isNotEmpty) row(Icons.place_outlined, a.place, e['state'] as String?),
                  if (camera.isNotEmpty) row(Icons.camera_alt_outlined, camera, shot),
                  if (e['lensModel'] != null) row(Icons.camera_outlined, '${e['lensModel']}'),
                  row(a.isVideo ? Icons.videocam_outlined : Icons.image_outlined, a.fileName, file),
                  if (people.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final p in people)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                            decoration: BoxDecoration(color: C.surfaceHi, borderRadius: BorderRadius.circular(20)),
                            child: Text(p, style: T.caption.copyWith(color: C.text)),
                          ),
                      ],
                    ),
                  ],
                  if (e['description'] is String && (e['description'] as String).trim().isNotEmpty) ...[
                    const SizedBox(height: 22),
                    Text('${e['description']}', style: T.body.copyWith(color: C.muted)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VideoProgress extends StatelessWidget {
  const _VideoProgress({required this.controller});
  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (_, v, _) {
        final total = v.duration.inMilliseconds;
        final p = total == 0 ? 0.0 : (v.position.inMilliseconds / total).clamp(0.0, 1.0);
        return Row(
          children: [
            Text(fmtDuration(v.position), style: T.caption.copyWith(color: Colors.white)),
            const SizedBox(width: 14),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(value: p, minHeight: 5, backgroundColor: const Color(0x33FFFFFF), color: Colors.white),
              ),
            ),
            const SizedBox(width: 14),
            Text(fmtDuration(v.duration), style: T.caption.copyWith(color: Colors.white)),
          ],
        );
      },
    );
  }
}
