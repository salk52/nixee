import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'widgets.dart';

class _App {
  _App(Map m)
    : package = m['package'] as String,
      activity = m['activity'] as String,
      label = m['label'] as String,
      icon = m['icon'] as Uint8List?;
  final String package;
  final String activity;
  final String label;
  final Uint8List? icon;
}

/// Nixee is the frame's home app; this is how you reach everything else.
class AppsScreen extends StatefulWidget {
  const AppsScreen({super.key});

  @override
  State<AppsScreen> createState() => _AppsScreenState();
}

class _AppsScreenState extends State<AppsScreen> {
  static const _channel = MethodChannel('lumen/frame');
  final _focus = FocusNode(debugLabel: 'apps');
  final _keys = <int, GlobalKey>{};
  List<_App>? _apps;
  String? _error;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _channel
        .invokeListMethod<Map>('listApps')
        .then(
          (list) {
            if (!mounted) return;
            setState(() => _apps = (list ?? const []).map(_App.new).toList());
            WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
          },
          onError: (e) {
            if (mounted) setState(() => _error = '$e');
          },
        );
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<void> _launch(_App a) async {
    try {
      await _channel.invokeMethod('launchApp', {'package': a.package, 'activity': a.activity});
    } catch (_) {
      if (mounted) showToast(context, Icons.error_outline_rounded, 'Couldn\'t open ${a.label}');
    }
  }

  void _move(int d) {
    final n = _apps?.length ?? 0;
    final i = _index + d;
    if (i < 0 || i >= n) return;
    setState(() => _index = i);
    final ctx = _keys[i]?.currentContext;
    if (ctx != null) Scrollable.ensureVisible(ctx, alignment: 0.5, duration: kMed, curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final apps = _apps;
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
                if (apps == null || apps.isEmpty) return KeyEventResult.ignored;
                if (Keys.isSelect(k)) {
                  if (e is KeyDownEvent) _launch(apps[_index]);
                  return KeyEventResult.handled;
                }
                if (!Keys.isPress(e)) return KeyEventResult.ignored;
                if (k == LogicalKeyboardKey.arrowUp) {
                  _move(-1);
                } else if (k == LogicalKeyboardKey.arrowDown) {
                  _move(1);
                } else if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight) {
                  // nothing sideways in a list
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
                        const Text('Other apps', style: T.display),
                        const SizedBox(height: 8),
                        Text(
                          'Nixee is the frame\'s home app: it comes back when you leave the other app or restart the frame.',
                          style: T.caption,
                        ),
                        const SizedBox(height: 24),
                        if (_error != null)
                          StatusView.message('Couldn\'t list apps.\n$_error')
                        else if (apps == null)
                          const Padding(padding: EdgeInsets.only(top: 80), child: StatusView.loading())
                        else
                          for (var i = 0; i < apps.length; i++)
                            KeyedSubtree(key: _keys.putIfAbsent(i, GlobalKey.new), child: _tile(apps[i], i == _index)),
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

  Widget _tile(_App a, bool focused) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: AnimatedScale(
        scale: focused ? 1.02 : 1,
        duration: kFast,
        child: AnimatedContainer(
          duration: kFast,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          decoration: BoxDecoration(color: focused ? Colors.white : const Color(0x14FFFFFF), borderRadius: BorderRadius.circular(16)),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                height: 40,
                child: a.icon == null
                    ? const Icon(Icons.apps_rounded, color: C.muted)
                    : Image.memory(a.icon!, filterQuality: FilterQuality.medium),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Text(
                  a.label,
                  style: T.body.copyWith(color: focused ? C.bg : C.text, fontWeight: FontWeight.w500),
                ),
              ),
              Icon(Icons.open_in_new_rounded, color: focused ? const Color(0xFF3A3F52) : C.muted, size: 22),
            ],
          ),
        ),
      ),
    );
  }
}
