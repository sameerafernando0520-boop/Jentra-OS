import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jentra_domain/jentra_field_sales.dart';
import 'package:jentra_sales/src/data/sales_store.dart';
import 'package:jentra_sales/src/field_sales_controller.dart';
import 'package:jentra_sales/src/sales_app.dart';
import 'package:jentra_sales/src/sales_controller.dart';
import 'package:jentra_sales/src/ui/field_sales_workspace.dart';

import 'support/field_sales_fixture.dart';

// Phase 4: an enrolled phone's session opens the existing Field Sales
// workspace; leaving it returns to enrollment.
void main() {
  SalesController build(FakeFieldSalesGateway gateway) {
    final store = MemorySalesStore();
    return SalesController(
      store: store,
      field: FieldSalesController(gateway: gateway, store: store),
    );
  }

  testWidgets('enrollment gates the workspace and comes back on leave', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = build(FakeFieldSalesGateway());
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      SalesApp(
        controller: controller,
        enrollment: const Scaffold(body: Text('phone enrollment')),
      ),
    );
    expect(find.text('phone enrollment'), findsOneWidget);

    await controller.openEnrolled();
    await tester.pumpAndSettle();
    expect(find.byType(FieldSalesWorkspace), findsOneWidget);

    await controller.leave();
    await tester.pumpAndSettle();
    expect(find.text('phone enrollment'), findsOneWidget);
  });

  test('a workspace that cannot open is reported and left closed', () async {
    final gateway = FakeFieldSalesGateway()
      ..failure = const FieldSalesFailure('ASSIGNMENT_REQUIRED', 'Assign');
    final controller = build(gateway);
    addTearDown(controller.dispose);
    await expectLater(
      controller.openEnrolled(),
      throwsA(isA<FieldSalesFailure>()),
    );
    expect(controller.field!.isOpen, isFalse);
  });
}
