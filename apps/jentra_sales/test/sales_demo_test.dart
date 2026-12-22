import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jentra_sales/src/data/sales_store.dart';
import 'package:jentra_sales/src/field_sales_controller.dart';
import 'package:jentra_sales/src/sales_app.dart';
import 'package:jentra_sales/src/sales_controller.dart';

import 'support/field_sales_fixture.dart';

void main() {
  testWidgets(
    'a protected order survives a phone handoff and only its rep submits the reviewed request',
    (tester) async {
      tester.view.physicalSize = const Size(430, 920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemorySalesStore();
      final gateway = FakeFieldSalesGateway();
      final field = FieldSalesController(gateway: gateway, store: store);
      final sales = SalesController(store: store, field: field);
      addTearDown(sales.dispose);
      const enrollment = Key('sales-phone-entry');
      const customer = 'Assigned customer with no transactions';
      const note = 'Demo delivery at the side gate';
      await tester.pumpWidget(
        SalesApp(
          controller: sales,
          enrollment: const Scaffold(key: enrollment),
        ),
      );

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Finder input(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );

      Future<void> enter(String label, String text) async {
        final target = input(label);
        await tester.ensureVisible(target);
        await tester.enterText(target, text);
        await tester.pumpAndSettle();
      }

      Future<void> openOrder(String actor) async {
        expect(find.byKey(enrollment), findsOneWidget);
        gateway.actorId = actor;
        await sales.openEnrolled();
        await tester.pumpAndSettle();
        await tap(find.text('Prepare an order'));
        await tap(find.text(customer));
        expect(field.scope?.key, fieldScope.key);
        expect(field.actorId, actor);
      }

      Future<void> closeSession() async {
        await sales.leave();
        await tester.pumpAndSettle();
        expect(find.byKey(enrollment), findsOneWidget);
        expect(find.text(note, skipOffstage: false), findsNothing);
        expect(field.customers, isEmpty);
        expect(field.orders, isEmpty);
        expect(field.savedDraft, isNull);
      }

      await openOrder('rep');
      await tap(find.byType(DropdownButtonFormField<String>));
      await tap(find.text('Approved Warehouse').last);
      await enter('Requested delivery date', '2099-01-01');
      await enter('Customer reference', 'REF');
      await tap(find.text('Add product'));
      await enter('Quantity · Governed Product', '1.125');
      await enter('Requested discount (%)', '10');
      await enter('Discount request reason', 'Company request');
      await enter('Order notes', note);
      await tap(find.text('Save protected local draft'));
      expect(field.savedDraft, {...fieldInput, 'notes': note});
      expect(gateway.commands, isEmpty);
      await closeSession();

      // Both reps can serve this customer. Only the author can see this draft.
      await openOrder('second-rep');
      expect(field.savedDraft, isNull);
      expect(
        tester.widget<TextField>(input('Order notes')).controller!.text,
        isEmpty,
      );
      expect(find.text('Add product'), findsOneWidget);
      await closeSession();

      await openOrder('rep');
      expect(
        tester.widget<TextField>(input('Order notes')).controller!.text,
        note,
      );
      expect(find.text('Submit for company review'), findsNothing);
      await tap(find.text('Review current company terms'));
      expect(find.text('Requested total: LKR 1.270000'), findsOneWidget);
      expect(gateway.commands, isEmpty);
      await tap(find.text('Submit for company review'));
      final command = gateway.commands.single;
      expect(command.actorId, 'rep');
      expect(command.scope.key, fieldScope.key);
      expect(command.payload['input'], {...fieldInput, 'notes': note});
      expect(command.payload['source_digest'], fieldReview['source_digest']);
      expect(field.pending, isNull);
      expect(field.savedDraft, isNull);

      await tester.tap(find.text('Orders').last);
      await tester.pumpAndSettle();
      expect(find.text(customer), findsOneWidget);
      expect(find.text('Company: Awaiting company review'), findsOneWidget);
      expect(
        find.text('Customer: Awaiting a customer email link'),
        findsOneWidget,
      );
      expect(find.text('Delivery: No response requested'), findsOneWidget);
      expect(find.text('Requested total: LKR 1.270000'), findsOneWidget);
      await closeSession();
      expect(find.text(customer, skipOffstage: false), findsNothing);
      expect(gateway.commands, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
