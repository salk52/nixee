import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixee/api.dart';
import 'package:nixee/app_state.dart';
import 'package:nixee/slide_overlay.dart';
import 'package:nixee/theme.dart';
import 'package:nixee/widgets.dart';
import 'package:material_ui/material_ui.dart';

Asset photo({String? city, String? country, bool dated = true, bool favorite = false}) => Asset({
  'id': 'a',
  'isFavorite': favorite,
  if (dated) 'localDateTime': '2020-09-10T12:00:00.000Z',
  'exifInfo': {'city': city, 'country': country},
});

Future<void> show(
  WidgetTester tester,
  SlideTemplate t,
  Asset a, {
  bool clock = true,
  bool caption = true,
  bool hud = false,
  SlideFont font = SlideFont.template,
  double scale = 1,
}) => tester.pumpWidget(
  MaterialApp(
    home: Material(
      child: SlideOverlay(
        asset: a,
        template: t,
        font: font,
        scale: scale,
        showClock: clock,
        showCaption: caption,
        hud: hud,
        fade: Duration.zero,
      ),
    ),
  ),
);

void main() {
  // The placeholder test font is far wider than the app's.
  setUpAll(() async {
    final font = FontLoader(kFont);
    for (final w in ['Light', 'Regular', 'Medium']) {
      font.addFont(rootBundle.load('assets/fonts/Outfit-$w.ttf'));
    }
    await font.load();
    for (final family in SlideFont.values.map((f) => f.family).nonNulls) {
      final file = family == 'BebasNeue' || family == 'SpaceMono' ? '$family-Regular' : family;
      await (FontLoader(family)..addFont(rootBundle.load('assets/fonts/$file.ttf'))).load();
    }
  });

  final photos = {
    'full': photo(city: 'Florence', country: 'Italy', favorite: true),
    'long place': photo(city: 'Llanfairpwllgwyngyllgogerychwyrndrobwll', country: 'United Kingdom of Great Britain', favorite: true),
    'no place': photo(favorite: true),
    'no date': photo(city: 'Florence', country: 'Italy', dated: false),
    'nothing': photo(dated: false),
  };

  for (final t in SlideTemplate.values) {
    testWidgets('${t.label} lays out in both orientations with any details', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      for (final size in const [Size(800, 1280), Size(1280, 800)]) {
        tester.view.physicalSize = size;
        for (final e in photos.entries) {
          await show(tester, t, e.value);
          expect(tester.takeException(), isNull, reason: '${e.key} at $size');
          expect(find.byType(Clock), findsOneWidget);
        }
      }
    });

    testWidgets('${t.label} respects the clock and caption switches', (tester) async {
      final a = photos['full']!;
      await show(tester, t, a, clock: false);
      expect(find.byType(Clock), findsNothing);
      final city = find.textContaining(RegExp('florence', caseSensitive: false), findRichText: true);
      expect(city, findsOneWidget);
      await show(tester, t, a, caption: false);
      expect(find.byType(Clock), findsOneWidget);
      expect(city, findsNothing);
    });
  }

  testWidgets('Postcard without a place uses the date once, as its headline', (tester) async {
    await show(tester, SlideTemplate.postcard, photos['no place']!);
    expect(find.text('10 September 2020'), findsOneWidget);
  });

  testWidgets('Postcard draws its line only above something', (tester) async {
    final line = find.byWidgetPredicate((w) => w is Container && w.constraints?.maxWidth == 64);
    await show(tester, SlideTemplate.postcard, photo());
    expect(line, findsNothing);
    await show(tester, SlideTemplate.postcard, photo(city: 'Florence', dated: false));
    expect(line, findsNothing);
    await show(tester, SlideTemplate.postcard, photo(favorite: true));
    expect(line, findsOneWidget);
    await show(tester, SlideTemplate.postcard, photo(city: 'Florence'));
    expect(line, findsOneWidget);
  });

  testWidgets('Midnight: city over country and date, with stand-ins', (tester) async {
    Future<void> check(Asset a, List<String> lines) async {
      await show(tester, SlideTemplate.midnight, a, clock: false);
      expect(tester.widgetList<Text>(find.byType(Text)).map((t) => t.data), lines);
    }

    await check(photo(city: 'Famagusta', country: 'Cyprus'), ['FAMAGUSTA', 'CYPRUS / 10 SEP 2020']);
    await check(photo(country: 'Cyprus'), ['CYPRUS', '10 SEP 2020']);
    await check(photo(city: 'Famagusta', country: 'Cyprus', dated: false), ['FAMAGUSTA', 'CYPRUS']);
    await check(photo(), ['10 SEP 2020']);
  });

  testWidgets('Postcard 02: date centered below the place', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final size in const [Size(800, 1280), Size(1280, 800)]) {
      tester.view.physicalSize = size;
      await show(tester, SlideTemplate.postcard2, photo(city: 'Florence', country: 'Italy'));
      final date = tester.getRect(find.text('10 September 2020')), place = tester.getRect(find.text('Florence, Italy'));
      expect(date.top, greaterThanOrEqualTo(place.bottom));
      expect(date.center.dx, closeTo(size.width / 2, 1));
      expect(place.center.dx, closeTo(size.width / 2, 1));
    }
    await show(tester, SlideTemplate.postcard2, photo(), clock: false);
    expect(find.byType(Text), findsOneWidget);
  });

  testWidgets('a corner clock hides while the key hints are showing', (tester) async {
    double opacity() =>
        tester.widget<AnimatedOpacity>(find.ancestor(of: find.byType(Clock), matching: find.byType(AnimatedOpacity))).opacity;
    await show(tester, SlideTemplate.corner, photos['full']!, hud: true);
    expect(opacity(), 0);
    await show(tester, SlideTemplate.corner, photos['full']!);
    expect(opacity(), 1);
  });

  for (final f in SlideFont.values.skip(1)) {
    testWidgets('${f.label} is used by, and fits, every template', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      for (final size in const [Size(800, 1280), Size(1280, 800)]) {
        tester.view.physicalSize = size;
        for (final t in SlideTemplate.values) {
          for (final a in photos.values) {
            await show(tester, t, a, font: f);
            expect(tester.takeException(), isNull, reason: '${t.label} at $size');
          }
          for (final scale in const [0.7, 1.5]) {
            for (final a in photos.values) {
              await show(tester, t, a, font: f, scale: scale);
              expect(tester.takeException(), isNull, reason: '${t.label} at $size, $scale');
            }
          }
          await show(tester, t, photos['full']!, font: f);
          for (final text in tester.widgetList<RichText>(find.descendant(of: find.byType(Text), matching: find.byType(RichText)))) {
            text.text.visitChildren((span) {
              if (span is TextSpan && (span.text ?? '').isNotEmpty) expect(span.style!.fontFamily, f.family, reason: span.text);
              return true;
            });
          }
          final time = find.descendant(of: find.byType(Clock), matching: find.byType(Text)).first;
          final style = tester.widget<Text>(time).style!;
          expect(tester.getSize(time).height, lessThan(style.fontSize! * 1.9), reason: '${t.label}: time stays on one line');
        }
      }
    });
  }

  testWidgets('a favorite keeps its heart in every template, whatever details it has', (tester) async {
    for (final t in SlideTemplate.values) {
      for (final a in [
        photo(city: 'Florence', country: 'Italy', favorite: true),
        photo(favorite: true),
        if (t != SlideTemplate.classic && t != SlideTemplate.corner && t != SlideTemplate.calendar)
          photo(city: 'Florence', dated: false, favorite: true),
      ]) {
        await show(tester, t, a);
        expect(find.byIcon(Icons.favorite_rounded), findsOneWidget, reason: '${t.label}, ${a.takenAt}, ${a.place}');
      }
    }
  });

  testWidgets('text size scales the lettering', (tester) async {
    Future<double> size(double scale) async {
      await show(tester, SlideTemplate.corner, photos['full']!, scale: scale);
      return tester.widget<Text>(find.text('10 September 2020')).style!.fontSize!;
    }

    expect(await size(1), 60);
    expect(await size(1.5), 90);
    expect(await size(0.7), closeTo(42, 0.01));
  });

  test('text size is saved and kept in range', () {
    expect(Settings.fromJson(const Settings().copyWith(textSize: 130).toJson()).textSize, 130);
    expect(Settings.fromJson({}).textSize, 100);
    expect(Settings.fromJson({'textSize': 900}).textSize, Settings.maxTextSize);
  });

  test('font is saved; older or unknown settings keep the template lettering', () {
    for (final f in SlideFont.values) {
      expect(Settings.fromJson(const Settings().copyWith(font: f).toJson()).font, f);
    }
    expect(Settings.fromJson({}).font, SlideFont.template);
    expect(Settings.fromJson({'font': 'gone'}).font, SlideFont.template);
  });

  test('template is saved; older or unknown settings get Corner clock', () {
    for (final t in SlideTemplate.values) {
      expect(Settings.fromJson(const Settings().copyWith(template: t).toJson()).template, t);
    }
    expect(Settings.fromJson({}).template, SlideTemplate.corner);
    expect(Settings.fromJson({'template': 'gone'}).template, SlideTemplate.corner);
  });
}
