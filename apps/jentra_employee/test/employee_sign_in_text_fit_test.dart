import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jentra_design_system/jentra_design_system.dart';
import 'package:jentra_employee/src/l10n/employee_account_strings.dart';
import 'package:jentra_employee/src/l10n/employee_strings.dart';
import 'package:jentra_employee/src/ui/sign_in_screen.dart';

/// Texts inside [area] that would need more lines than they were given.
List<String> _cutOff(WidgetTester tester, Finder area) => [
  for (final text in tester.renderObjectList<RenderParagraph>(
    find.descendant(of: area, matching: find.byType(RichText)),
  ))
    if ((TextPainter(
          text: text.text,
          textDirection: text.textDirection,
          textScaler: text.textScaler,
        )..layout(maxWidth: text.constraints.maxWidth)).height >
        text.size.height + .5)
      text.text.toPlainText(),
];

/// The size a text is drawn at, after any shrinking to fit.
double _drawnSize(WidgetTester tester, Finder text) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: text, matching: find.byType(RichText), matchRoot: true),
  );
  return paragraph.textScaler.scale(paragraph.text.style!.fontSize!) *
      paragraph.getTransformTo(null).entry(0, 0);
}

void main() {
  // The real fonts, so that line lengths are the ones people see.
  setUpAll(() async {
    for (final (family, file) in [
      ('Manrope', 'Manrope-Regular.ttf'),
      ('Noto Sans Sinhala', 'NotoSansSinhala-Regular.ttf'),
      ('Noto Sans Tamil', 'NotoSansTamil-Regular.ttf'),
    ]) {
      final font = FontLoader('packages/jentra_design_system/$family')
        ..addFont(
          rootBundle.load('packages/jentra_design_system/assets/fonts/$file'),
        );
      await font.load();
    }
  });

  for (final (language, scale) in [
    for (final language in ['en', 'si', 'ta'])
      for (final scale in [1.0, 2.0]) (language, scale),
  ]) {
    for (final recovery in [false, true]) {
      testWidgets('sign-in shows whole messages on a narrow phone in $language '
          'with text at $scale${recovery ? ' and recovery' : ''}', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(360, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(language),
            supportedLocales: const [Locale('en'), Locale('si'), Locale('ta')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: jentraBlocksTheme(Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: EmployeeSignInScreen(
              connected: true,
              busy: false,
              onSignIn: (email, password) async {},
              onRequestRecovery: recovery ? (login) async {} : null,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final form = find.byType(Form);
        expect(_cutOff(tester, form), isEmpty, reason: 'before typing');
        // The labels keep the size people choose, and still name their boxes.
        final context = tester.element(form);
        for (final (index, label) in [
          (
            0,
            recovery
                ? EmployeeAccountStrings(context).login
                : EmployeeStrings.of(context)('email'),
          ),
          (1, EmployeeStrings.of(context)('password')),
        ]) {
          expect(find.text(label), findsOneWidget);
          expect(_drawnSize(tester, find.text(label)), closeTo(15 * scale, .1));
          final box = tester.getSemantics(find.byType(EditableText).at(index));
          expect(box.flagsCollection.isTextField, isTrue);
          expect(box.label, label);
        }
        tester.state<FormState>(form).validate();
        await tester.pumpAndSettle();
        expect(_cutOff(tester, form), isEmpty, reason: 'with messages');
        await tester.ensureVisible(find.byKey(const Key('employee-email')));
        await tester.tap(find.byKey(const Key('employee-email')));
        await tester.pumpAndSettle();
        expect(_cutOff(tester, form), isEmpty, reason: 'while typing');
        expect(tester.takeException(), isNull);
      });
    }
  }
}
