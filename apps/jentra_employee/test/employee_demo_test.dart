import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jentra_employee/src/data/employee_self_service.dart';
import 'package:jentra_employee/src/employee_app.dart';
import 'package:jentra_employee/src/l10n/employee_strings.dart';

import 'employee_demo_main.dart' show EmployeeDemo;
import 'support/employee_fixture.dart';
import 'support/employee_self_fixture.dart';

void main() {
  testWidgets('the standalone demo keeps its marker across screens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 920);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const EmployeeDemo());
    await tester.pumpAndSettle();
    final marker = find.text('Employee demo · Synthetic data only');
    expect(marker, findsOneWidget);
    expect(find.text('Preview employee'), findsOneWidget);
    await tester.tap(find.byKey(const Key('employee-nav-leave')));
    await tester.pumpAndSettle();
    expect(find.text('My leave requests'), findsOneWidget);
    expect(marker, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'an approved employee asks HR about the displayed pay revision and loses private routes on sign-out',
    (tester) async {
      tester.view.physicalSize = const Size(430, 920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final account = FixtureGateway();
      final service = SelfGateway();
      final controller = await fixtureController(
        gateway: account,
        selfServiceGateway: service,
      );
      addTearDown(account.close);
      addTearDown(controller.dispose);
      const strings = EmployeeStrings('en');
      const enrollment = Key('employee-phone-entry');
      await tester.pumpWidget(
        EmployeeApp(
          controller: controller,
          observeLifecycle: false,
          enrollment: const Scaffold(key: enrollment),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.identity?.employeeId, fixtureEmployee);
      expect(find.byKey(enrollment), findsNothing);

      Future<void> open(Finder target) async {
        await tester.scrollUntilVisible(
          target,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byKey(const Key('employee-nav-more')));
      await tester.pumpAndSettle();
      await open(find.byKey(const Key('employee-more-pay')));
      final net = find.text("${strings('payNet')}: LKR 90,000.00");
      expect(net, findsOneWidget);
      await open(find.byKey(const Key('employee-payslip-$selfRecordId')));
      expect(find.text(strings('payGross')), findsOneWidget);
      // The one earning in the fixture is the whole gross pay.
      expect(find.text('LKR 100,000.00'), findsNWidgets(2));
      expect(find.text(strings('payNet')), findsOneWidget);
      expect(find.text('LKR 90,000.00'), findsOneWidget);
      await open(find.text(strings('payQuestion')));
      expect(find.textContaining(selfSecondId), findsOneWidget);

      const subject = 'October payroll';
      const question = 'Please explain the deduction on my October payslip.';
      await tester.enterText(
        find.byKey(const Key('employee-case-subject')),
        subject,
      );
      await tester.enterText(
        find.byKey(const Key('employee-case-body')),
        question,
      );
      expect(service.sends, 0);
      final send = find.text(strings('requestSend'));
      await tester.ensureVisible(send);
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(service.sends, 1);
      expect(service.sentRpc, 'employee_case_command');
      expect(service.sent!['p_action'], 'create');
      final payload = selfMap(service.sent!['p_payload']);
      expect(payload['category'], 'payroll');
      expect(payload['subject'], subject);
      expect(payload['body'], question);
      expect(payload['payslip_id'], selfRecordId);
      expect(payload['payslip_revision_id'], selfSecondId);
      expect(payload.containsKey('employee_id'), isFalse);
      expect(controller.selfService.confirmed, isTrue);
      expect(controller.selfService.pending, isNull);
      // Back on the payslip. The confirmation notice can push the button below
      // the fold, so scroll to it.
      expect(find.byKey(const Key('employee-case-subject')), findsNothing);
      await tester.scrollUntilVisible(
        find.text(strings('payQuestion')),
        150,
        scrollable: find.byType(Scrollable).first,
      );

      // The actor stream changes while the private payslip is still open.
      await account.signOut();
      await tester.pumpAndSettle();
      expect(find.byKey(enrollment), findsOneWidget);
      expect(controller.identity, isNull);
      expect(controller.selfService.details, isEmpty);
      expect(controller.selfService.pages, isEmpty);
      expect(
        find.textContaining(selfSecondId, skipOffstage: false),
        findsNothing,
      );
      expect(
        find.textContaining('LKR 90,000.00', skipOffstage: false),
        findsNothing,
      );
      expect(find.text(question, skipOffstage: false), findsNothing);
      expect(service.sends, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
