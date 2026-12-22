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
