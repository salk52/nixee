import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'feed.dart';
import 'google.dart';
import 'home.dart';
import 'pairing.dart';
import 'slideshow.dart';
import 'theme.dart';
import 'widgets.dart';

final _navigator = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // The frame has ~480 MB RAM: keep decoded images on a short leash.
  PaintingBinding.instance.imageCache
    ..maximumSize = 120
    ..maximumSizeBytes = 48 << 20;

  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  await AppState.I.load();
  await GooglePhotos.I.load();

  HardwareKeyboard.instance.addHandler(_globalKeys);
  AppState.I.idleTick.addListener(_startScreensaver);
  AppState.I.startMotionSensor();
  GooglePhotos.I.lastImport.addListener(_announceImport);

  runApp(const NixeeApp());
}

final Set<PhysicalKeyboardKey> _swallow = {};

/// Runs before any widget sees the key.
bool _globalKeys(KeyEvent e) {
  final app = AppState.I;
  // The SLEEP / WAKEUP keys Nixee injects itself (see MainActivity screenOff/On)
  // come back through here: they are not the user, so they must not wake the frame.
  if (e.logicalKey == LogicalKeyboardKey.sleep || e.logicalKey == LogicalKeyboardKey.wakeUp) return true;
  app.resetIdle();
  app.noteActivity();

  // Swallow the rest of a press that woke the frame / toggled sleep.
  if (e is! KeyDownEvent && _swallow.contains(e.physicalKey)) {
    if (e is KeyUpEvent) _swallow.remove(e.physicalKey);
    return true;
  }
  if (e is! KeyDownEvent) return app.sleeping.value;

  if (app.sleeping.value) {
    _swallow.add(e.physicalKey);
    app.setSleeping(false);
    return true;
  }
  if (e.logicalKey == Keys.power) {
    _swallow.add(e.physicalKey);
    app.setSleeping(true);
    return true;
  }
  return false;
}

/// Background Google Photos download finished: say so, whatever is on screen.
void _announceImport() {
  final done = GooglePhotos.I.lastImport.value;
  final ctx = _navigator.currentState?.overlay?.context;
  if (done == null || ctx == null) return;
  final r = done.result;
  if (r == null) {
    showToast(ctx, Icons.error_outline_rounded, done.error ?? 'Google Photos download failed');
    return;
  }
  final parts = [
    r.added == 0 ? 'No new Google photos' : 'Added ${plural(r.added, 'Google photo')}',
    if (r.skippedVideos > 0) 'skipped ${plural(r.skippedVideos, 'video')}',
    if (r.failed > 0) '${r.failed} failed',
  ];
  showToast(ctx, Icons.check_rounded, parts.join(', '));
}

void _startScreensaver() {
  final nav = _navigator.currentState;
  if (nav == null || SlideshowScreen.active > 0 || AppState.I.creds.value == null) return;
  nav.push(fadeRoute(SlideshowScreen(source: BagSource.fromSetting(AppState.I.settings.value.source), screensaver: true)));
}

class NixeeApp extends StatelessWidget {
  const NixeeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Nixee',
      debugShowCheckedModeBanner: false,
      navigatorKey: _navigator,
      theme: buildTheme(),
      // Navigation is handled explicitly per screen; drop the default
      // geometric arrow-key traversal so focus never jumps somewhere odd.
      shortcuts: const <ShortcutActivator, Intent>{},
      home: AppState.I.creds.value == null ? const PairingScreen() : const HomeScreen(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
        child: Stack(
          children: [
            child!,
            // "Power" on the remote: fade to black and dim the backlight.
            ValueListenableBuilder<bool>(
              valueListenable: AppState.I.sleeping,
              builder: (_, sleeping, _) => IgnorePointer(
                ignoring: !sleeping,
                child: AnimatedOpacity(
                  opacity: sleeping ? 1 : 0,
                  duration: const Duration(milliseconds: 600),
                  child: const ColoredBox(color: Colors.black, child: SizedBox.expand()),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
