import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jentra_design_system/jentra_design_system.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

void main() {
  for (final brightness in Brightness.values) {
    test('every text colour of the mobile look is readable in $brightness', () {
      final theme = jentraBlocksTheme(brightness);
      final blocks = theme.extension<JentraBlockColors>()!;
      final colors = theme.extension<JentraSemanticColors>()!;
      final pairs = {
        for (final block in JentraBlock.values)
          'on ${block.name}': (JentraBlockColors.on(block), blocks.fill(block)),
        'text on canvas': (colors.textPrimary, theme.scaffoldBackgroundColor),
        'quiet on canvas': (
          colors.textSecondary,
          theme.scaffoldBackgroundColor,
        ),
        'quiet on a row': (colors.textSecondary, colors.panel),
        'quiet in a field': (colors.textSecondary, colors.neutralSurface),
        'link on a row': (colors.action, colors.panel),
        'success on a row': (colors.success, colors.panel),
        'warning on a row': (colors.warning, colors.panel),
        'warning notice': (colors.warning, colors.warningSurface),
        'information notice': (colors.info, colors.infoSurface),
        'navigation': (Colors.white, colors.navigation),
        // The line has a track of its own, so it also shows on a block.
        'loading line': (
          theme.progressIndicatorTheme.color!,
          theme.progressIndicatorTheme.linearTrackColor!,
        ),
      };
      for (final MapEntry(:key, value: (ink, fill)) in pairs.entries) {
        expect(_contrast(ink, fill), greaterThanOrEqualTo(4.5), reason: key);
      }
    });
  }

  Widget bar(List<String> names, [ValueChanged<int>? onSelected]) =>
      MaterialApp(
        theme: jentraBlocksTheme(Brightness.light),
        home: Scaffold(
          bottomNavigationBar: JentraBlockNavigationBar(
            selected: 0,
            onSelected: onSelected ?? (_) {},
            destinations: [
              for (final name in names)
                JentraBlockDestination(
                  icon: Icons.circle_outlined,
                  label: name,
                ),
            ],
          ),
        ),
      );

  testWidgets('the navigation bar keeps every name and a full touch target', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(bar(['A', 'B', 'C']));
    for (final name in ['A', 'B', 'C']) {
      expect(find.text(name), findsOneWidget);
    }

    final long = [for (var i = 0; i < 5; i++) 'Long page name $i'];
    await tester.pumpWidget(bar(long));
    expect(tester.takeException(), isNull);
    expect(find.text(long.first), findsOneWidget);
    expect(find.text(long.last), findsNothing);
    for (final name in long) {
      expect(find.bySemanticsLabel(name), findsOneWidget);
    }
    for (final item in find.byType(InkWell).evaluate()) {
      expect(item.size!.width, greaterThanOrEqualTo(48));
      expect(item.size!.height, greaterThanOrEqualTo(48));
    }
    semantics.dispose();
  });

  testWidgets('a tight navigation bar never makes an item too narrow', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var named = 0;
    for (var width = 290.0; width <= 430; width += 7) {
      tester.view.physicalSize = Size(width, 640);
      await tester.pumpWidget(bar(['A', 'Customer', 'B', 'C', 'D']));
      await tester.pumpAndSettle();
      if (find.text('Customer').evaluate().isNotEmpty) named++;
      for (final item in find.byType(InkWell).evaluate()) {
        expect(item.size!.width, greaterThanOrEqualTo(48), reason: '$width');
      }
    }
    // Both layouts were seen: with every name, and with the current one only.
    expect(named, inExclusiveRange(0, 21));
  });

  testWidgets('a split-screen window keeps every item at a full size', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final inset in [0.0, 40.0]) {
      tester.view.padding = FakeViewPadding(left: inset);
      for (final names in [
        ['A', 'B', 'C', 'D', 'E'],
        ['Today', 'Customers', 'Orders', 'Visits', 'More'],
      ]) {
        for (var width = 200.0; width <= 340; width += 7) {
          final reason = '$names, $width wide, $inset inset';
          tester.view.physicalSize = Size(width, 640);
          final taps = <int>[];
          await tester.pumpWidget(bar(names, taps.add));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: reason);
          final items = find.byType(InkWell);
          expect(items, findsNWidgets(5), reason: reason);
          for (var i = 0; i < 5; i++) {
            final box = tester.getRect(items.at(i));
            expect(box.width, greaterThanOrEqualTo(48), reason: reason);
            expect(box.height, greaterThanOrEqualTo(48), reason: reason);
            expect(box.left, greaterThanOrEqualTo(inset), reason: reason);
            expect(box.right, lessThanOrEqualTo(width), reason: reason);
            await tester.tap(items.at(i));
          }
          expect(taps, [0, 1, 2, 3, 4], reason: reason);
        }
      }
    }
  });

  testWidgets('a heading gets smaller before it breaks a long word', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: jentraBlocksTheme(Brightness.light),
        home: const Center(
          child: SizedBox(
            width: 240,
            child: JentraBlockHeading(
              'A longerword',
              style: TextStyle(fontSize: 30),
            ),
          ),
        ),
      ),
    );
    final text = tester.widget<Text>(find.text('A longerword'));
    expect(text.style!.fontSize, inInclusiveRange(18, 24));
  });
}
