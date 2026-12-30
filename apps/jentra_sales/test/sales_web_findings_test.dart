import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jentra_sales/src/sales_app.dart';
import 'package:jentra_sales/src/data/sales_store.dart';
import 'package:jentra_sales/src/field_sales_controller.dart';
import 'package:jentra_sales/src/sales_controller.dart';
import 'package:jentra_sales/src/sales_language.dart';
import 'package:jentra_sales/src/ui/components.dart';
import 'package:jentra_sales/src/ui/customers.dart';
import 'package:jentra_sales/src/ui/field_sales_workspace.dart';
import 'package:jentra_sales/src/ui/login.dart';
import 'package:jentra_sales/src/ui/order_editor.dart';

import 'support/field_sales_fixture.dart';

const _upright = Size(390, 844);
const _sideways = Size(844, 390);

void _resize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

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

  testWidgets('turning the phone keeps a typed preview order', (tester) async {
    _resize(tester, _upright);
    final c = SalesController(store: MemorySalesStore());
    addTearDown(c.dispose);
    await c.enterPreview();
    await tester.pumpWidget(SalesApp(controller: c));
    await tester.pumpAndSettle();
    openOrderEditor(
      tester.element(find.text('New order').first),
      c,
      customer: c.customers.first,
      product: c.products.first,
    );
    await tester.pumpAndSettle();
    final quantity = find.widgetWithText(TextFormField, 'Quantity · piece');
    await tester.ensureVisible(quantity);
    await tester.enterText(quantity, '12.5');
    for (final size in [_sideways, _upright]) {
      _resize(tester, size);
      await tester.pumpAndSettle();
      expect(quantity, findsOneWidget, reason: '$size');
      expect(
        tester.widget<TextFormField>(quantity).controller!.text,
        '12.5',
        reason: '$size',
      );
    }

    // A product chosen in a second sheet still reaches the turned form.
    final add = find.text('Add product');
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    _resize(tester, _sideways);
    await tester.pumpAndSettle();
    final other = find.text(c.products[1].name).hitTestable();
    await tester.tap(other.first);
    await tester.pumpAndSettle();
    expect(
      find.byType(TextFormField, skipOffstage: false),
      findsAtLeastNWidgets(2),
    );
    expect(find.text(c.products[1].name), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('turning the phone keeps a typed company order', (tester) async {
    _resize(tester, _upright);
    final c = FieldSalesController(
      gateway: FakeFieldSalesGateway(),
      store: MemorySalesStore(),
    );
    addTearDown(c.dispose);
    await c.open();
    await c.selectCustomer('customer');
    await tester.pumpWidget(
      MaterialApp(
        theme: salesTheme(Brightness.light),
        home: FieldSalesWorkspace(c, onLeave: () async {}),
      ),
    );
    await tester.tap(find.text('Customers').last);
    await tester.pumpAndSettle();
    final notes = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == 'Order notes',
    );
    await tester.ensureVisible(notes);
    await tester.enterText(notes, 'Call first');
    for (final size in [_sideways, _upright]) {
      _resize(tester, size);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(notes).controller!.text,
        'Call first',
        reason: '$size',
      );
    }
    await tester.pumpWidget(const SizedBox.shrink());
    c.clear();
  });

  testWidgets('the More page shows the version of this app', (tester) async {
    _resize(tester, _upright);
    final version = RegExp(
      r'^version: (\S+)',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync())![1];
    final c = SalesController(store: MemorySalesStore());
    addTearDown(c.dispose);
    await c.enterPreview();
    await tester.pumpWidget(SalesApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More').last);
    await tester.pumpAndSettle();
    expect(find.text('Jentra Sales · $version'), findsOneWidget);
  });

  testWidgets('customer contact details are read out as text', (tester) async {
    _resize(tester, _upright);
    final semantics = tester.ensureSemantics();
    final c = SalesController(store: MemorySalesStore());
    addTearDown(c.dispose);
    await c.enterPreview();
    await tester.pumpWidget(SalesApp(controller: c));
    await tester.pumpAndSettle();
    final customer = c.customers.first;
    openCustomer(tester.element(find.text('New order').first), c, customer);
    await tester.pumpAndSettle();
    for (final value in [
      customer.contact,
      customer.email,
      customer.address,
      customer.terms,
    ]) {
      await tester.ensureVisible(find.text(value).last);
      await tester.pumpAndSettle();
      final node = tester.getSemantics(find.text(value).last);
      expect(node.label, contains(value));
      expect(node.flagsCollection.isTextField, isFalse, reason: value);
    }
    semantics.dispose();
  });

  for (final (language, scale) in [
    for (final language in ['en', 'si', 'ta'])
      for (final scale in [1.0, 2.0]) (language, scale),
  ]) {
    testWidgets('sign-in shows whole messages on a narrow phone in $language '
        'with text at $scale', (tester) async {
      _resize(tester, const Size(360, 900));
      final c = SalesController(store: MemorySalesStore());
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(language),
          supportedLocales: const [Locale('en'), Locale('si'), Locale('ta')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: salesTheme(Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: SalesLogin(c),
        ),
      );
      await tester.pumpAndSettle();
      final form = find.byType(Form);
      expect(_cutOff(tester, form), isEmpty, reason: 'before typing');
      // The labels also keep that size, and still name their boxes.
      for (final (index, label) in [
        (0, 'Username or work email'),
        (1, 'Password'),
      ]) {
        final text = salesText(language, label);
        expect(find.text(text), findsOneWidget);
        expect(_drawnSize(tester, find.text(text)), closeTo(15 * scale, .1));
        final box = tester.getSemantics(find.byType(EditableText).at(index));
        expect(box.flagsCollection.isTextField, isTrue);
        expect(box.label, startsWith(text));
      }
      tester.state<FormState>(form).validate();
      await tester.pumpAndSettle();
      expect(_cutOff(tester, form), isEmpty, reason: 'with messages');
      await tester.ensureVisible(find.byType(TextFormField).first);
      await tester.tap(find.byType(TextFormField).first);
      await tester.pumpAndSettle();
      expect(_cutOff(tester, form), isEmpty, reason: 'while typing');
      // The example keeps the size the person asked for.
      final example = find.text('company_sales');
      expect(_drawnSize(tester, example), closeTo(15 * scale, .1));
      expect(tester.takeException(), isNull);
    });
  }
}
