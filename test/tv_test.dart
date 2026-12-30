import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixee/tv.dart';

void main() {
  for (final grid in [false, true]) {
    testWidgets('${grid ? 'Grid' : 'Row'} rebuilds only changed highlights', (tester) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      final builds = <int>[];
      Widget tile(BuildContext context, int i, bool focused) {
        builds.add(i);
        return Text(focused ? 'selected $i' : '$i');
      }

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: grid
              ? TvGrid(focusNode: node, itemCount: 4, columns: 4, aspect: 1, itemBuilder: tile)
              : TvRow(focusNode: node, itemCount: 4, itemWidth: 100, itemHeight: 100, itemBuilder: tile),
        ),
      );
      node.requestFocus();
      await tester.pumpAndSettle();
      expect(find.text('selected 0'), findsOneWidget);
      builds.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(builds, unorderedEquals([0, 1]));
      expect(find.text('selected 1'), findsOneWidget);
      expect(find.text('0'), findsOneWidget);
      node.unfocus();
      await tester.pumpAndSettle();
      expect(find.text('selected 1'), findsNothing);
    });
  }
}
