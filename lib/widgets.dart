import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'theme.dart';

/// Fade + slight zoom page transition.
Route<R> fadeRoute<R>(Widget page) => PageRouteBuilder<R>(
  transitionDuration: kMed,
  reverseTransitionDuration: const Duration(milliseconds: 240),
  pageBuilder: (_, _, _) => page,
  transitionsBuilder: (_, a, _, child) {
    final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: c,
      child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(c), child: child),
    );
  },
);

/// Network image that fades in once decoded, over a quiet placeholder.
class NetImage extends StatelessWidget {
  const NetImage(this.image, {super.key, this.fit = BoxFit.cover, this.placeholder = C.surfaceHi, this.icon});

  final ImageProvider image;
  final BoxFit fit;
  final Color placeholder;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: placeholder,
      child: Image(
        image: image,
        fit: fit,
        width: double.infinity,
        height: double.infinity,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, sync) {
          if (sync) return child;
          return AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: kMed, curve: Curves.easeOut, child: child);
        },
        errorBuilder: (_, _, _) => Center(child: Icon(icon ?? Icons.broken_image_outlined, color: C.faint, size: 28)),
      ),
    );
  }
}

/// A full-bleed, soft, "blurred" backdrop made from a tiny thumbnail decode
/// scaled up with bilinear filtering. Costs nothing on a Mali-400, unlike a
/// real blur.
class SoftBackdrop extends StatelessWidget {
  const SoftBackdrop({super.key, required this.assetId, this.dim = 0.55});

  static Widget tracking(ValueNotifier<String?> id, {required double dim}) => RepaintBoundary(
    child: ValueListenableBuilder<String?>(
      valueListenable: id,
      builder: (_, value, _) => SoftBackdrop(assetId: value, dim: dim),
    ),
  );

  final String? assetId;
  final double dim;

  @override
  Widget build(BuildContext context) {
    final id = assetId;
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: C.bg),
        AnimatedSwitcher(
          duration: kSlow,
          switchInCurve: Curves.easeOut,
          child: id == null
              ? const SizedBox.expand()
              : Image(
                  key: ValueKey(id),
                  image: AppState.I.api.thumb(id, width: 24),
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: double.infinity,
                  filterQuality: FilterQuality.medium,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => const SizedBox.expand(),
                ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                C.bg.withValues(alpha: dim),
                C.bg.withValues(alpha: (dim + 0.25).clamp(0, 1)),
                C.bg.withValues(alpha: (dim + 0.4).clamp(0, 1)),
              ],
              stops: const [0, 0.55, 1],
            ),
          ),
        ),
      ],
    );
  }
}

/// The focus treatment shared by every tile: lift, white ring, soft shadow.
class FocusFrame extends StatelessWidget {
  const FocusFrame({super.key, required this.focused, required this.child, this.radius = 14, this.scale = 1.07, this.circle = false});

  final bool focused;
  final Widget child;
  final double radius;
  final double scale;
  final bool circle;

  @override
  Widget build(BuildContext context) {
    final shape = circle ? BoxShape.circle : BoxShape.rectangle;
    final br = circle ? null : BorderRadius.circular(radius);
    return AnimatedScale(
      scale: focused ? scale : 1,
      duration: kFast,
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: kFast,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          shape: shape,
          borderRadius: br,
          boxShadow: focused ? const [BoxShadow(color: Color(0x99000000), blurRadius: 16, offset: Offset(0, 8))] : const [],
        ),
        foregroundDecoration: BoxDecoration(
          shape: shape,
          borderRadius: br,
          border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 3),
        ),
        child: circle ? ClipOval(child: child) : ClipRRect(borderRadius: br!, child: child),
      ),
    );
  }
}

/// Pill-shaped button used in headers and overlays (visual only).
class Pill extends StatelessWidget {
  const Pill({super.key, required this.icon, required this.label, required this.focused, this.active = false, this.compact = false});

  final IconData icon;
  final String label;
  final bool focused;
  final bool active; // e.g. "favorited"
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final fg = focused ? C.bg : C.text;
    return AnimatedScale(
      scale: focused ? 1.06 : 1,
      duration: kFast,
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: kFast,
        padding: EdgeInsets.symmetric(horizontal: compact ? 16 : 22, vertical: compact ? 10 : 12),
        decoration: BoxDecoration(color: focused ? Colors.white : const Color(0x26FFFFFF), borderRadius: BorderRadius.circular(40)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22, color: active ? C.heart : fg),
            if (label.isNotEmpty) ...[const SizedBox(width: 10), Text(label, style: T.label.copyWith(color: fg))],
          ],
        ),
      ),
    );
  }
}

/// Live clock (updates on the minute).
class Clock extends StatefulWidget {
  const Clock({
    super.key,
    this.big = false,
    this.showDate = true,
    this.align = CrossAxisAlignment.end,
    this.timeStyle,
    this.dateStyle,
    this.gap,
  });
  final bool big;
  final bool showDate;
  final CrossAxisAlignment align;

  /// Overrides of the [big] / small look.
  final TextStyle? timeStyle;
  final TextStyle? dateStyle;
  final double? gap;

  @override
  State<Clock> createState() => _ClockState();
}

class _ClockState extends State<Clock> {
  Timer? _t;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  void _schedule() {
    final now = DateTime.now();
    _t = Timer(Duration(seconds: 60 - now.second, milliseconds: -now.millisecond + 20), () {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
      _schedule();
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const shadow = [Shadow(color: Color(0x99000000), blurRadius: 12)];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: widget.align,
      children: [
        Text(
          fmtTime(_now),
          style:
              widget.timeStyle ??
              (widget.big
                  ? const TextStyle(
                      fontFamily: kFont,
                      fontSize: 76,
                      fontWeight: FontWeight.w300,
                      height: 1,
                      letterSpacing: -2,
                      color: Colors.white,
                      shadows: shadow,
                    )
                  : const TextStyle(fontFamily: kFont, fontSize: 26, fontWeight: FontWeight.w500, color: C.text)),
        ),
        if (widget.showDate)
          Padding(
            padding: EdgeInsets.only(top: widget.gap ?? (widget.big ? 6 : 0)),
            child: Text(
              fmtDate(_now, weekday: true, year: false),
              style:
                  widget.dateStyle ??
                  (widget.big
                      ? const TextStyle(
                          fontFamily: kFont,
                          fontSize: 20,
                          fontWeight: FontWeight.w400,
                          color: Color(0xE6FFFFFF),
                          shadows: shadow,
                        )
                      : T.caption),
            ),
          ),
      ],
    );
  }
}

/// Brief, centered confirmation ("Added to favorites").
void showToast(BuildContext context, IconData icon, String text, {Color iconColor = C.text}) {
  final overlay = Overlay.of(context);
  late OverlayEntry entry;
  final visible = ValueNotifier(false);
  entry = OverlayEntry(
    builder: (_) => Positioned(
      left: 0,
      right: 0,
      bottom: 56,
      child: IgnorePointer(
        // Overlay entries sit outside the page's Material: give text a style.
        child: Material(
          type: MaterialType.transparency,
          child: Center(
            child: ValueListenableBuilder<bool>(
              valueListenable: visible,
              builder: (_, v, child) => AnimatedOpacity(
                opacity: v ? 1 : 0,
                duration: kMed,
                child: AnimatedSlide(
                  offset: v ? Offset.zero : const Offset(0, 0.3),
                  duration: kMed,
                  curve: Curves.easeOutCubic,
                  child: child,
                ),
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                decoration: BoxDecoration(color: const Color(0xF21F2331), borderRadius: BorderRadius.circular(40)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, color: iconColor, size: 22),
                    const SizedBox(width: 12),
                    Text(text, style: T.label),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  WidgetsBinding.instance.addPostFrameCallback((_) => visible.value = true);
  Timer(const Duration(milliseconds: 1800), () => visible.value = false);
  Timer(const Duration(milliseconds: 2200), () {
    entry.remove();
    visible.dispose();
  });
}

/// Centered spinner / message used while things load or fail.
class StatusView extends StatelessWidget {
  const StatusView.loading({super.key}) : message = null, onRetry = null, icon = null;
  const StatusView.message(this.message, {super.key, this.icon = Icons.cloud_off_rounded, this.onRetry});

  final String? message;
  final IconData? icon;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    if (message == null) {
      return const Center(
        child: SizedBox(width: 36, height: 36, child: CircularProgressIndicator(strokeWidth: 3, color: C.accent)),
      );
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: C.faint),
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Text(
              message!,
              style: T.body.copyWith(color: C.muted),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}

/// Gradient wordmark.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.size = 30});
  final double size;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: size * 0.95,
          height: size * 0.95,
          decoration: BoxDecoration(gradient: C.accentGradient, borderRadius: BorderRadius.circular(size * 0.3)),
          child: Icon(Icons.wb_sunny_rounded, size: size * 0.6, color: C.bg),
        ),
        SizedBox(width: size * 0.4),
        Text(
          'Nixee',
          style: TextStyle(fontFamily: kFont, fontSize: size, fontWeight: FontWeight.w600, letterSpacing: -0.5, color: C.text),
        ),
      ],
    );
  }
}
