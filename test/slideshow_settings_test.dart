import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixee/api.dart';
import 'package:nixee/app_state.dart';
import 'package:nixee/feed.dart';
import 'package:nixee/settings.dart';
import 'package:nixee/slideshow.dart';
import 'package:nixee/style_preview.dart';
import 'package:nixee/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Empty extends SlideSource {
  @override
  Future<List<Asset>> nextBatch() async => const [];
}

void main() {
  // The placeholder test font is far wider than the app's.
  setUpAll(() async {
    final font = FontLoader(kFont)..addFont(rootBundle.load('assets/fonts/Outfit-Medium.ttf'));
    await font.load();
  });

  Future<void> start(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'settings': '{"screensaverMinutes":0}'});
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('lumen/frame'), (_) async => null);
    await AppState.I.load();
    await AppState.I.saveCreds(const Credentials(server: 'http://localhost', apiKey: 'k'));
    await tester.pumpWidget(MaterialApp(home: SlideshowScreen(source: _Empty())));
    await tester.pump(const Duration(seconds: 4));
  }

  testWidgets('settings button opens Settings over the slideshow, and closes it again', (tester) async {
    await start(tester);
    await tester.sendKeyEvent(Keys.menu);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SettingsScreen), findsOneWidget);

    await tester.sendKeyEvent(Keys.menu);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SettingsScreen), findsNothing);
    expect(find.byType(SlideshowScreen), findsOneWidget);

    // The slideshow has the remote again.
    await tester.sendKeyEvent(Keys.menu);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SettingsScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Settings left open returns to the slideshow when idle', (tester) async {
    await start(tester);
    await tester.sendKeyEvent(Keys.menu);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SettingsScreen), findsOneWidget);
    AppState.I.idleTick.value++;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SettingsScreen), findsNothing);
    expect(find.byType(SlideshowScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('OK on Font previews it: left/right font, up/down size, OK returns', (tester) async {
    await start(tester);
    Future<void> press(LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    Settings s() => AppState.I.settings.value;
    await press(Keys.menu);
    while (tester.widgetList<Icon>(find.byIcon(Icons.text_fields_rounded)).single.color != C.bg) {
      await press(LogicalKeyboardKey.arrowDown);
    }
    await press(LogicalKeyboardKey.enter);
    expect(find.byType(StylePreviewScreen), findsOneWidget);

    await press(LogicalKeyboardKey.arrowRight);
    expect(s().font, SlideFont.values[1]);
    await press(LogicalKeyboardKey.arrowLeft);
    await press(LogicalKeyboardKey.arrowLeft);
    expect(s().font, SlideFont.values.last);
    expect(find.text(SlideFont.values.last.label), findsOneWidget);

    await press(LogicalKeyboardKey.arrowUp);
    expect(s().textSize, 110);
    for (var i = 0; i < 10; i++) {
      await press(LogicalKeyboardKey.arrowDown);
    }
    expect(s().textSize, Settings.minTextSize);

    await press(LogicalKeyboardKey.enter);
    expect(find.byType(StylePreviewScreen), findsNothing);
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.text('${SlideFont.values.last.label}  ·  70%'), findsOneWidget);

    // Settings has the remote again, still on Font; Template previews too.
    await press(LogicalKeyboardKey.arrowUp);
    await press(LogicalKeyboardKey.enter);
    final before = s().template;
    await press(LogicalKeyboardKey.arrowRight);
    expect(s().template, isNot(before));
    await tester.pumpWidget(const SizedBox());
  });
}
