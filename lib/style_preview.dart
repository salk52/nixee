import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'app_state.dart';
import 'slide_overlay.dart';
import 'slideshow.dart';
import 'theme.dart';

/// Full-screen try-out of the slideshow lettering on one of the user's photos.
/// ◀ ▶ changes the font (or the template), ▲ ▼ the text size. Changes are
/// saved as they are made, like everywhere in Settings.
class StylePreviewScreen extends StatefulWidget {
  const StylePreviewScreen({super.key, this.templates = false});

  /// ◀ ▶ goes through the templates instead of the fonts.
  final bool templates;

  @override
  State<StylePreviewScreen> createState() => _StylePreviewScreenState();
}

class _StylePreviewScreenState extends State<StylePreviewScreen> {
  final _focus = FocusNode(debugLabel: 'style preview');

  /// Stands in until a photo is loaded (or when there is none).
  Asset _asset = Asset({
    'id': 'sample',
    'localDateTime': '2020-05-10T12:00:00Z',
    'exifInfo': {'city': 'Florence', 'country': 'Italy'},
  });
  ImageProvider? _image;

  Settings get s => AppState.I.settings.value;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      _loadPhoto();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  /// The photo the slideshow was on, or else a random one; preferably one with
  /// a place, so that every line of the template is there to judge.
  Future<void> _loadPhoto() async {
    final last = AppState.I.lastShown;
    var pick = last;
    if (last == null || last.place.isEmpty) {
      try {
        final some = await AppState.I.api.random();
        pick = some.where((a) => a.place.isNotEmpty).firstOrNull ?? last ?? some.firstOrNull;
      } catch (_) {} // offline: the last photo or the sample will do
    }
    if (pick == null || !mounted) return;
    final width = (MediaQuery.sizeOf(context).longestSide * MediaQuery.devicePixelRatioOf(context)).round();
    final image = AppState.I.api.preview(pick.id, width: width);
    var failed = false;
    await precacheImage(image, context, onError: (_, _) => failed = true);
    if (failed || !mounted) return;
    setState(() {
      _asset = pick!;
      _image = image;
    });
  }

  void _set(Settings n) {
    AppState.I.updateSettings(n);
    setState(() {});
  }

  void _change(int dir) {
    if (widget.templates) {
      _set(s.copyWith(template: SlideTemplate.values[(s.template.index + dir) % SlideTemplate.values.length]));
    } else {
      _set(s.copyWith(font: SlideFont.values[(s.font.index + dir) % SlideFont.values.length]));
    }
  }

  void _resize(int dir) {
    final next = (s.textSize + dir * 10).clamp(Settings.minTextSize, Settings.maxTextSize);
    if (next != s.textSize) _set(s.copyWith(textSize: next));
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    final k = e.logicalKey;
    if (Keys.isSelect(k) || k == Keys.menu) {
      if (e is KeyDownEvent) Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    if (!Keys.isPress(e)) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowLeft) {
      _change(-1);
    } else if (k == LogicalKeyboardKey.arrowRight) {
      _change(1);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      _resize(1);
    } else if (k == LogicalKeyboardKey.arrowDown) {
      _resize(-1);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: _focus,
        onKeyEvent: _onKey,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (image == null)
              const ColoredBox(color: C.surfaceHi)
            else
              SlidePhoto(asset: _asset, image: image, fit: s.fit, kenBurns: false, duration: Duration.zero),
            SlideOverlay(
              asset: _asset,
              template: s.template,
              font: s.font,
              scale: s.textSize / 100,
              showClock: s.showClock,
              showCaption: s.showCaption || !s.showClock, // never an empty preview
              hud: false,
              fade: kMed,
            ),
            // Between the clock and the photo details of every template.
            Align(alignment: const Alignment(0, 0.25), child: _panel()),
          ],
        ),
      ),
    );
  }

  Widget _panel() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
    decoration: BoxDecoration(color: const Color(0xB3000000), borderRadius: BorderRadius.circular(20)),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.templates ? s.template.label : s.font.label, style: T.section),
        const SizedBox(height: 4),
        Text('Size ${s.textSize}%', style: T.body.copyWith(color: C.muted)),
        const SizedBox(height: 10),
        Text('◀ ▶  ${widget.templates ? 'template' : 'font'}     ▲ ▼  size     OK  done', style: T.caption),
      ],
    ),
  );
}
