import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'google.dart';
import 'theme.dart';
import 'widgets.dart';

String fmtBytes(num? b) {
  if (b == null) return '—';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = b.toDouble();
  var u = 0;
  while (v >= 1024 && u < units.length - 1) {
    v /= 1024;
    u++;
  }
  return '${v < 10 && u > 0 ? v.toStringAsFixed(1) : v.toStringAsFixed(0)} ${units[u]}';
}

String _fmtUptime(Duration d) {
  if (d.inDays > 0) return '${d.inDays} d ${d.inHours % 24} h';
  if (d.inHours > 0) return '${d.inHours} h ${d.inMinutes % 60} min';
  if (d.inMinutes > 0) return '${d.inMinutes} min';
  return 'under a minute';
}

String _num(num? n) {
  if (n == null) return '—';
  final s = n.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// Settings → Storage & stats. ▲ ▼ scroll, OK (twice) clears the image cache.
class StatsScreen extends StatefulWidget {
  const StatsScreen({super.key});

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  final _focus = FocusNode(debugLabel: 'stats');
  final _scroll = ScrollController();
  Map<String, dynamic>? _frame;
  Map<String, num?>? _library;
  String? _ip;
  bool _confirmClear = false;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
    _loadFrame();
    AppState.I.api.libraryStats().then((s) {
      if (mounted) setState(() => _library = s);
    }, onError: (_) {});
    NetworkInterface.list(type: InternetAddressType.IPv4).then((list) {
      for (final i in list) {
        for (final a in i.addresses) {
          if (!a.isLoopback && !a.isLinkLocal && mounted) {
            setState(() => _ip ??= a.address);
          }
        }
      }
    });
  }

  Future<void> _loadFrame() async {
    try {
      final f = await AppState.I.frameInfo();
      if (mounted) setState(() => _frame = f);
    } catch (_) {
      if (mounted) setState(() => _frame = const {});
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _clearCache() async {
    setState(() => _clearing = true);
    try {
      await DefaultCacheManager().emptyCache();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
    await _loadFrame();
    if (!mounted) return;
    setState(() {
      _clearing = false;
      _confirmClear = false;
    });
    showToast(context, Icons.check_rounded, 'Image cache cleared');
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    final k = e.logicalKey;
    if (Keys.isSelect(k)) {
      if (e is KeyDownEvent && !_clearing) {
        if (_confirmClear) {
          _clearCache();
        } else {
          setState(() => _confirmClear = true);
        }
      }
      return KeyEventResult.handled;
    }
    if (!Keys.isPress(e)) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown) {
      if (!_scroll.hasClients) return KeyEventResult.handled;
      final p = _scroll.position;
      final to = (p.pixels + (k == LogicalKeyboardKey.arrowDown ? 260 : -260)).clamp(0.0, p.maxScrollExtent);
      _scroll.animateTo(to, duration: kMed, curve: Curves.easeOutCubic);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight) {
      if (_confirmClear) setState(() => _confirmClear = false);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const SoftBackdrop(assetId: null),
          SafeArea(
            child: Focus(
              focusNode: _focus,
              onKeyEvent: _onKey,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: SingleChildScrollView(
                    controller: _scroll,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(48, 40, 48, 80),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text('Storage & stats', style: T.display),
                        const SizedBox(height: 8),
                        Text('▲ ▼ scroll     OK  clear image cache     Back  done', style: T.caption),
                        const SizedBox(height: 26),
                        _storageCard(),
                        const SizedBox(height: 18),
                        _libraryCard(),
                        const SizedBox(height: 18),
                        _googleCard(),
                        const SizedBox(height: 18),
                        _frameCard(),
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

  // ---------- cards ----------

  Widget _card(String title, List<Widget> children) => Container(
    padding: const EdgeInsets.fromLTRB(26, 22, 26, 24),
    decoration: BoxDecoration(color: const Color(0x14FFFFFF), borderRadius: BorderRadius.circular(20)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: T.overline),
        const SizedBox(height: 16),
        ...children,
      ],
    ),
  );

  Widget _loading() => const Padding(
    padding: EdgeInsets.symmetric(vertical: 18),
    child: Center(
      child: SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5, color: C.accent)),
    ),
  );

  static const _cCache = C.accent;
  static const _cGoogle = C.accent2;
  static const _cNixee = Color(0xFF5BC0EB);
  static const _cOther = Color(0xFF5E6479);

  Widget _storageCard() {
    final f = _frame;
    if (f == null) return _card('FRAME STORAGE', [_loading()]);
    final total = (f['storageTotal'] as num?)?.toDouble() ?? 0;
    final free = (f['storageFree'] as num?)?.toDouble() ?? 0;
    final cache = (f['cacheBytes'] as num?)?.toDouble() ?? 0;
    final google = (f['googleBytes'] as num?)?.toDouble() ?? 0;
    final app = (f['appBytes'] as num?)?.toDouble() ?? 0;
    final nixeeOther = (app - cache - google).clamp(0.0, double.infinity);
    final used = (total - free).clamp(0.0, double.infinity);
    final other = (used - app).clamp(0.0, double.infinity);
    if (total <= 0) return _card('FRAME STORAGE', [Text('Couldn\'t read storage.', style: T.body.copyWith(color: C.muted))]);

    final segments = [(cache, _cCache), (google, _cGoogle), (nixeeOther, _cNixee), (other, _cOther)];
    return _card('FRAME STORAGE', [
      Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(fmtBytes(free), style: T.display.copyWith(fontSize: 40)),
          const SizedBox(width: 10),
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('free of ${fmtBytes(total)}', style: T.body.copyWith(color: C.muted)),
          ),
        ],
      ),
      const SizedBox(height: 16),
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          height: 14,
          child: Row(
            // Stretch, or the childless colour blocks collapse to zero height.
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (v, c) in segments)
                if (v / total >= 0.004)
                  Expanded(
                    flex: (v / total * 1000).round(),
                    child: ColoredBox(color: c),
                  ),
              Expanded(
                flex: (free / total * 1000).round().clamp(1, 1000),
                child: const ColoredBox(color: Color(0x1FFFFFFF)),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 18),
      _legend(_cCache, 'Photo cache (Immich)', fmtBytes(cache)),
      _legend(_cGoogle, 'Google Photos copies', fmtBytes(google)),
      _legend(_cNixee, 'Nixee app data', fmtBytes(nixeeOther)),
      _legend(_cOther, 'Android & other apps', fmtBytes(other)),
      _legend(const Color(0x40FFFFFF), 'Free', fmtBytes(free)),
      const SizedBox(height: 16),
      AnimatedContainer(
        duration: kFast,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        decoration: BoxDecoration(color: _confirmClear ? const Color(0xFFE5484D) : Colors.white, borderRadius: BorderRadius.circular(14)),
        child: Row(
          children: [
            _clearing
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: C.bg))
                : Icon(Icons.cleaning_services_outlined, color: _confirmClear ? Colors.white : C.bg, size: 22),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                _confirmClear ? 'Press OK again to clear ${fmtBytes(cache)}' : 'Clear image cache',
                style: T.body.copyWith(color: _confirmClear ? Colors.white : C.bg, fontWeight: FontWeight.w500),
              ),
            ),
            if (!_confirmClear) Text('Photos download again when shown', style: T.caption.copyWith(color: const Color(0xFF3A3F52))),
          ],
        ),
      ),
    ]);
  }

  Widget _legend(Color c, String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(label, style: T.body)),
        Text(
          value,
          style: T.body.copyWith(color: C.muted, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ],
    ),
  );

  Widget _tiles(List<(String, String)> items) => LayoutBuilder(
    builder: (context, box) {
      const gap = 12.0;
      final cols = box.maxWidth > 600 ? 3 : 2;
      final w = (box.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final (value, label) in items)
            Container(
              width: w,
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
              decoration: BoxDecoration(color: const Color(0x0FFFFFFF), borderRadius: BorderRadius.circular(14)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(value, style: T.title.copyWith(fontSize: 26, fontFeatures: const [FontFeature.tabularFigures()])),
                  const SizedBox(height: 2),
                  Text(label, style: T.caption),
                ],
              ),
            ),
        ],
      );
    },
  );

  Widget _libraryCard() {
    final l = _library;
    if (l == null) return _card('IMMICH LIBRARY', [_loading()]);
    final size = l['diskSize'], use = l['diskUse'];
    return _card('IMMICH LIBRARY', [
      _tiles([
        (_num(l['photos']), 'photos'),
        (_num(l['videos']), 'videos'),
        (_num(l['favorites']), 'favorites'),
        (_num(l['albums']), 'albums'),
        (_num(l['people']), 'people'),
        (fmtBytes(l['myUsage']), 'your uploads'),
      ]),
      if (size != null && use != null && size > 0) ...[
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(child: Text('Server disk', style: T.body)),
            Text('${fmtBytes(use)} of ${fmtBytes(size)}', style: T.body.copyWith(color: C.muted)),
          ],
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: LinearProgressIndicator(
            value: (use / size).clamp(0.0, 1.0).toDouble(),
            minHeight: 10,
            backgroundColor: const Color(0x1FFFFFFF),
            color: use / size > 0.9 ? const Color(0xFFE5484D) : C.accent,
          ),
        ),
      ],
    ]);
  }

  Widget _googleCard() {
    final g = GooglePhotos.I;
    final f = _frame;
    return _card('GOOGLE PHOTOS', [
      if (!g.connected && g.items.isEmpty)
        Text('Not connected. Settings → Google Photos.', style: T.body.copyWith(color: C.muted))
      else
        _tiles([
          (_num(g.items.length), 'photos on the frame'),
          (fmtBytes(f?['googleBytes'] as num?), 'space used'),
          (g.connected ? 'Yes' : 'No', 'account connected'),
        ]),
    ]);
  }

  Widget _frameCard() {
    final f = _frame ?? const {};
    final ramTotal = f['ramTotal'] as num?, ramAvail = f['ramAvail'] as num?;
    final uptime = f['uptimeMs'] is num ? Duration(milliseconds: (f['uptimeMs'] as num).toInt()) : null;
    final nixeeUp = DateTime.now().difference(AppState.I.startedAt);
    return _card('THIS FRAME', [
      _tiles([
        (_num(AppState.I.photosShown), 'photos shown since ${fmtTime(AppState.I.startedAt)}'),
        (ramAvail == null ? '—' : fmtBytes(ramAvail), 'memory free of ${fmtBytes(ramTotal)}'),
        (uptime == null ? '—' : _fmtUptime(uptime), 'since last restart'),
      ]),
      const SizedBox(height: 18),
      _info('Nixee', 'v${f['version'] ?? '?'}  ·  running ${_fmtUptime(nixeeUp)}'),
      _info('Device', '${f['model'] ?? '—'}  ·  Android ${f['android'] ?? '—'}'),
      _info('Network', _ip ?? '—'),
      _info('Screen', () {
        final s = MediaQuery.sizeOf(context);
        final dpr = MediaQuery.devicePixelRatioOf(context);
        return '${(s.width * dpr).round()} × ${(s.height * dpr).round()}';
      }()),
    ]);
  }

  Widget _info(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        SizedBox(
          width: 120,
          child: Text(label, style: T.body.copyWith(color: C.muted)),
        ),
        Expanded(child: Text(value, style: T.body)),
      ],
    ),
  );
}
