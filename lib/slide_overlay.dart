import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'app_state.dart';
import 'theme.dart';
import 'widgets.dart';

const _shadow = [Shadow(color: Color(0x99000000), blurRadius: 12)];
const _soft = Color(0xD9FFFFFF);
const _edge = 48.0;
const _sand = Color(0xFFDCAE85); // Midnight's second color

/// Clock and photo details drawn over a slideshow photo, laid out by [template].
class SlideOverlay extends StatelessWidget {
  const SlideOverlay({
    super.key,
    required this.asset,
    required this.template,
    this.font = SlideFont.template,
    this.scale = 1,
    required this.showClock,
    required this.showCaption,
    required this.hud,
    required this.fade,
  });

  final Asset asset;
  final SlideTemplate template;
  final SlideFont font;

  /// Text size, relative to the template's own.
  final double scale;
  final bool showClock;
  final bool showCaption;

  /// The key hints are showing in the top right corner: a clock there hides.
  final bool hud;

  /// Crossfade between two photos' details.
  final Duration fade;

  @override
  Widget build(BuildContext context) {
    final when = asset.takenAt;
    final caption = showCaption && (when != null || asset.place.isNotEmpty);
    final clockBelow = template == SlideTemplate.classic || template == SlideTemplate.line;

    return IgnorePointer(
      child: RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Legibility gradients behind the text.
            if (caption || (showClock && clockBelow))
              template == SlideTemplate.classic
                  ? _shade(height: 260, color: const Color(0x99000000))
                  : _shade(height: 380, color: const Color(0xB3000000)),
            if (showClock && !clockBelow)
              _shade(height: template == SlideTemplate.bigClock ? 420 : 260, color: const Color(0x80000000), top: true),
            ...switch (template) {
              SlideTemplate.corner => [if (showClock) _topRight(_bigClock), if (caption) _bottom(48, _corner(when))],
              SlideTemplate.classic => [
                if (caption) _bottom(40, _classic(when), right: showClock ? 390 * _grow : _edge),
                if (showClock) Positioned(right: _edge, bottom: 36, child: _bigClock),
              ],
              SlideTemplate.postcard => [
                if (showClock) _topRight(_smallClock),
                if (caption) _bottom(56, _postcard(when), align: Alignment.bottomCenter),
              ],
              SlideTemplate.postcard2 => [
                if (showClock) _topRight(_smallClock),
                if (caption) _bottom(56, _postcard2(when), align: Alignment.bottomCenter),
              ],
              SlideTemplate.calendar => [if (showClock) _topRight(_smallClock), if (caption) _bottom(44, _calendar(when))],
              SlideTemplate.bigClock => [
                if (showClock)
                  Positioned(
                    left: _edge,
                    right: _edge,
                    top: 72,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Clock(
                        big: true,
                        align: CrossAxisAlignment.center,
                        gap: 14,
                        timeStyle: _style(190, weight: FontWeight.w300, spacing: -6, height: 1),
                        dateStyle: _style(36),
                      ),
                    ),
                  ),
                if (caption) _bottom(48, _centered(when), align: Alignment.bottomCenter),
              ],
              SlideTemplate.midnight => [
                if (showClock) _topRight(_midnightClock),
                if (caption) _bottom(48, _midnight(when), align: Alignment.bottomRight),
              ],
              SlideTemplate.line => [
                if (caption || showClock)
                  Positioned(
                    left: _edge,
                    right: _edge,
                    bottom: 40,
                    child: Container(
                      padding: const EdgeInsets.only(top: 18),
                      decoration: const BoxDecoration(
                        border: Border(top: BorderSide(color: Color(0x88FFFFFF))),
                      ),
                      child: Row(
                        children: [
                          Expanded(child: _swap(caption ? _line(when) : const SizedBox.shrink(), Alignment.centerLeft)),
                          if (showClock) ...[
                            const SizedBox(width: 24),
                            Clock(big: true, showDate: false, timeStyle: _style(34, weight: FontWeight.w500)),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            },
          ],
        ),
      ),
    );
  }

  // ---------- lettering ----------

  /// [family] is the template's own font; a font chosen in Settings wins.
  /// Letters a font lacks (e.g. Cyrillic) fall back to the app's font.
  TextStyle _style(
    double size, {
    FontWeight weight = FontWeight.w400,
    Color color = Colors.white,
    double spacing = 0,
    double? height,
    String family = kFont,
  }) {
    final own = font.family == null;
    final w = own || weight.value >= font.minWeight ? weight : FontWeight(font.minWeight);
    return TextStyle(
      fontFamily: font.family ?? family,
      fontFamilyFallback: const [kFont],
      fontSize: size * scale,
      fontWeight: w,
      // Variable fonts otherwise show their default, often hairline, weight.
      fontVariations: own ? null : [FontVariation.weight(w.value.toDouble())],
      color: color,
      letterSpacing: own ? spacing * scale : 0, // tuned for the template's own font
      height: height,
      shadows: _shadow,
    );
  }

  /// Midnight's lettering: tall condensed capitals over a typewriter line.
  TextStyle _poster(double size) => _style(size, spacing: size * 0.02, height: 1, family: 'BebasNeue');
  TextStyle _mono(double size) => _style(size, color: _sand, spacing: size * 0.08, height: 1.2, family: 'SpaceMono');

  // ---------- placement ----------

  /// Room that has to grow with larger text, but not shrink with smaller.
  double get _grow => math.max(1, scale);

  Widget _shade({required double height, required Color color, bool top = false}) => Positioned(
    left: 0,
    right: 0,
    top: top ? 0 : null,
    bottom: top ? null : 0,
    height: height * _grow,
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: top ? Alignment.topCenter : Alignment.bottomCenter,
          end: top ? Alignment.bottomCenter : Alignment.topCenter,
          colors: [color, const Color(0x00000000)],
        ),
      ),
    ),
  );

  Widget _topRight(Widget clock) => Positioned(
    right: _edge,
    top: 44,
    child: AnimatedOpacity(opacity: hud ? 0 : 1, duration: kMed, child: clock),
  );

  Widget _bottom(double bottom, Widget child, {double right = _edge, Alignment align = Alignment.bottomLeft}) =>
      Positioned(left: _edge, right: right, bottom: bottom, child: _swap(child, align));

  Widget _swap(Widget child, Alignment align) => AnimatedSwitcher(
    duration: fade,
    layoutBuilder: (cur, prev) => Stack(alignment: align, children: [...prev, ?cur]),
    child: KeyedSubtree(key: ValueKey(asset.id), child: child),
  );

  Widget get _bigClock => Clock(
    big: true,
    timeStyle: _style(76, weight: FontWeight.w300, spacing: -2, height: 1),
    dateStyle: _style(24, color: const Color(0xE6FFFFFF)),
  );

  Widget get _smallClock => Clock(big: true, showDate: false, timeStyle: _style(48, weight: FontWeight.w300, spacing: -1, height: 1));

  // White, not sand: the top of a photo is often bright sky.
  Widget get _midnightClock => Clock(
    big: true,
    gap: 8,
    timeStyle: _poster(76),
    dateStyle: _mono(24).copyWith(color: Colors.white),
  );

  // ---------- photo details ----------

  Widget _text(String s, TextStyle style) => Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);

  /// A date: shrinks rather than being cut off.
  Widget _date(String s, TextStyle style) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(s, maxLines: 1, style: style),
  );

  /// [text], followed by a heart when the photo is a favorite.
  Widget _hearted(Widget text, double heart) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(child: text),
      if (asset.isFavorite) ...[
        SizedBox(width: heart * scale * 0.45),
        Icon(Icons.favorite_rounded, color: C.heart, size: heart * scale, shadows: _shadow),
      ],
    ],
  );

  Widget _place(double size) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.place_outlined, size: size * scale, color: _soft, shadows: _shadow),
      SizedBox(width: size * scale / 3),
      Flexible(child: _text(asset.place, _style(size, color: _soft))),
    ],
  );

  Widget _stacked(List<Widget> children, double gap) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (i, c) in children.indexed) ...[if (i > 0) SizedBox(height: gap), c],
    ],
  );

  Widget _classic(DateTime? when) => _stacked([
    if (when != null) _hearted(_date(fmtDate(when), _style(36, weight: FontWeight.w500)), 28),
    if (asset.place.isNotEmpty) _place(26),
  ], 4);

  Widget _corner(DateTime? when) => _stacked([
    if (when != null) _hearted(_date(fmtDate(when), _style(60, weight: FontWeight.w500, spacing: -1, height: 1.15)), 40),
    if (asset.place.isNotEmpty) _place(32),
  ], 8);

  /// The place is the headline; without one, the date takes over.
  Widget _postcard(DateTime? when) {
    final place = asset.place;
    final headline = place.isNotEmpty ? place : fmtDate(when!);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Long place names shrink to fit instead of being cut off.
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(headline, maxLines: 1, style: _style(72, weight: FontWeight.w300, spacing: -1, height: 1.15)),
        ),
        if ((place.isNotEmpty && when != null) || asset.isFavorite)
          Container(width: 64, height: 2, margin: const EdgeInsets.symmetric(vertical: 20), color: const Color(0xCCFFFFFF)),
        if (place.isNotEmpty && when != null)
          _hearted(_date(fmtDate(when), _style(40, color: _soft)), 28)
        else if (asset.isFavorite)
          Icon(Icons.favorite_rounded, color: C.heart, size: 24 * scale, shadows: _shadow),
      ],
    );
  }

  /// CITY over COUNTRY / DATE; whatever comes first is the headline.
  Widget _midnight(DateTime? when) {
    final parts = [
      if (asset.city.isNotEmpty) asset.city,
      if (asset.country.isNotEmpty) asset.country,
      if (when != null) fmtShortDate(when),
    ].map((s) => font.script ? s : s.toUpperCase()).toList();
    final below = parts.skip(1).join(' / ');
    Widget fitted(String s, TextStyle style) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Text(s, maxLines: 1, style: style),
    );
    final headline = fitted(parts.first, _poster(100));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (below.isEmpty) _hearted(headline, 40) else headline,
        if (below.isNotEmpty) ...[const SizedBox(height: 12), _hearted(fitted(below, _mono(38)), 28)],
      ],
    );
  }

  /// Postcard without the line, and with a larger date.
  Widget _postcard2(DateTime? when) {
    final place = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(asset.place, maxLines: 1, style: _style(72, weight: FontWeight.w300, spacing: -1, height: 1.15)),
    );
    if (when == null) return _hearted(place, 40);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (asset.place.isNotEmpty) ...[place, const SizedBox(height: 10)],
        _hearted(_date(fmtDate(when), _style(40, spacing: 2)), 28),
      ],
    );
  }

  Widget _calendar(DateTime? when) {
    if (when == null) return _place(28);
    return Row(
      children: [
        Text('${when.day}', style: _style(180, weight: FontWeight.w300, spacing: -6, height: 0.9)),
        const SizedBox(width: 28),
        Expanded(
          child: _stacked([
            _hearted(_date(fmtMonthYear(when), _style(44, weight: FontWeight.w500, height: 1.15)), 32),
            if (asset.place.isNotEmpty) _place(28),
          ], 6),
        ),
      ],
    );
  }

  Widget _centered(DateTime? when) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (when != null) _hearted(_date(fmtDate(when), _style(40)), 28),
      if (when != null && asset.place.isNotEmpty) const SizedBox(height: 6),
      if (asset.place.isNotEmpty)
        when == null ? _hearted(_text(asset.place, _style(30)), 28) : _text(asset.place, _style(30, color: _soft)),
    ],
  );

  Widget _line(DateTime? when) => _hearted(
    FittedBox(
      fit: BoxFit.scaleDown,
      child: Text.rich(
        TextSpan(
          children: [
            if (when != null)
              TextSpan(
                text: fmtDate(when),
                style: _style(34, weight: FontWeight.w500),
              ),
            if (when != null && asset.place.isNotEmpty) const WidgetSpan(child: SizedBox(width: 20)),
            TextSpan(
              text: asset.place,
              style: _style(26, color: _soft),
            ),
          ],
        ),
        maxLines: 1,
      ),
    ),
    22,
  );
}
