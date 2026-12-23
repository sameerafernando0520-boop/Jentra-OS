import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jentra_sales/src/data/sales_store.dart';
import 'package:jentra_sales/src/field_sales_controller.dart';
import 'package:jentra_sales/src/sales_app.dart';
import 'package:jentra_sales/src/sales_controller.dart';
import 'package:jentra_sales/src/sales_language.dart';
import 'package:jentra_sales/src/sales_translations.dart';

import 'support/field_sales_fixture.dart';

void main() {
  test('Sales labels have English, Sinhala and Tamil variants', () {
    for (final entry in salesTranslations.entries) {
      expect(salesText('en', entry.key), entry.key);
      expect(
        entry.value.$1,
        matches(RegExp('[\u0d80-\u0dff]')),
        reason: entry.key,
      );
      expect(
        entry.value.$2,
        matches(RegExp('[\u0b80-\u0bff]')),
        reason: entry.key,
      );
    }
  });

  test('every message a rep can be shown has Sinhala and Tamil wording', () {
    // Not shown to a rep: the company's rep list, and errors that the
    // controllers replace with their own message.
    const internal = {
      'Response could not be confirmed.',
      'The rep list returned an unsupported row.',
      'The rep list could not be opened.',
      'Unsupported visit command.',
    };
    final literal = RegExp(r"'([A-Z][^'\n]*\s[^'\n]*[.!?])'");
    final comment = RegExp(r'^\s*//.*$', multiLine: true);
    final missing = <String>{};
    var found = 0;
    for (final path in [
      'lib/src/field_sales_controller.dart',
      'lib/src/confirmation_controller.dart',
      'lib/src/delivery_confirmation_controller.dart',
      'lib/src/data/device_location.dart',
      'lib/src/data/sales_gateway.dart',
      '../../packages/jentra_domain/lib/jentra_field_sales.dart',
      '../../packages/jentra_platform/lib/jentra_field_sales_platform.dart',
    ]) {
      final source = File(path).readAsStringSync().replaceAll(comment, '');
      for (final match in literal.allMatches(source)) {
        final message = match[1]!.replaceAll(r'${command.commandId}', 'ref-1');
        if (internal.contains(message)) continue;
        found++;
        for (final language in ['si', 'ta']) {
          if (salesText(language, message) == message) missing.add(message);
        }
      }
    }
    expect(found, greaterThan(50));
    expect(missing, isEmpty);
  });

  test('a message keeps its saved reference in every language', () {
    const message =
        'Your company has no record of that visit update, so it was cleared. Reference visit-7.';
    expect(salesText('en', message), message);
    for (final language in ['si', 'ta']) {
      expect(salesText(language, message), endsWith(' visit-7.'));
      expect(salesText(language, message), isNot(contains('Reference')));
    }
    expect(salesText('si', 'Unknown. Reference x.'), 'Unknown. Reference x.');
  });

  testWidgets(
    'a rep can switch languages while staying in the same workspace',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = MemorySalesStore();
      final field = FieldSalesController(
        gateway: FakeFieldSalesGateway(),
        store: store,
      );
      final controller = SalesController(field: field, store: store);
      addTearDown(controller.dispose);
      await controller.openEnrolled();
      await tester.pumpWidget(SalesApp(controller: controller));
      await tester.pumpAndSettle();
      for (final (language, label) in [
        ('සිංහල', 'ඇණවුමක් සකසන්න'),
        ('தமிழ்', 'ஆர்டர் தயார் செய்'),
        ('English', 'Prepare an order'),
      ]) {
        await tester.tap(find.byIcon(Icons.language));
        await tester.pumpAndSettle();
        await tester.tap(find.text(language));
        await tester.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
        expect(field.isOpen, isTrue);
        expect(tester.takeException(), isNull);
      }
      await controller.leave();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
