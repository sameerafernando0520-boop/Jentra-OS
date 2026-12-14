import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jentra_employee/src/employee_app.dart';
import 'package:jentra_employee/src/data/employee_gateway.dart';
import 'package:jentra_employee/src/ui/sign_in_screen.dart';

import 'support/employee_fixture.dart';

// Phase 4: with the enrollment candidate on, a signed-out phone sees
// enrollment instead of the password sign-in; the app itself is unchanged.
void main() {
  testWidgets('enrollment replaces password sign-in only when given', (
    tester,
  ) async {
    final gateway = FixtureGateway();
    final controller = await fixtureController(gateway: gateway);
    addTearDown(controller.dispose);
    addTearDown(gateway.close);
    await controller.signOut();
    expect(controller.phase, EmployeePhase.signedOut);

    await tester.pumpWidget(
      EmployeeApp(controller: controller, observeLifecycle: false),
    );
    await tester.pumpAndSettle();
    expect(find.byType(EmployeeSignInScreen), findsOneWidget);

    await tester.pumpWidget(
      EmployeeApp(
        key: const Key('enrolled'),
        controller: controller,
        observeLifecycle: false,
        enrollment: const Scaffold(body: Text('phone enrollment')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('phone enrollment'), findsOneWidget);
    expect(find.byType(EmployeeSignInScreen), findsNothing);
  });
}
