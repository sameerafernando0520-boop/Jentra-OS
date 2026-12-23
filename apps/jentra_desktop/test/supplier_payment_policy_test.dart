import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jentra_desktop/src/features/procurement/supplier_payment_controller.dart';
import 'package:jentra_desktop/src/features/procurement/supplier_payment_screen.dart';
import 'package:jentra_domain/jentra_procurement.dart';
import 'package:jentra_platform/jentra_procurement_platform.dart';

import 'supplier_payment_workspace_test.dart' show PaymentGateway;
import 'support/procurement_fakes.dart' show Keys;

const _proposal = <String, Object?>{
  'id': 'payment-a',
  'document_date': '2026-08-31',
  'document_number': 'PP-12',
  'status': 'approved',
  'version': 9,
  'created_by': 'preparer',
  'currency_code': 'USD',
  'total': '20',
  'base_total': '20',
  'base_currency_code': 'USD',
  'payment_policy': {
    'company': 'Demo Services',
    'branch': 'Branch A',
    'supplier': 'Example supplier',
    'stage': 'head_office',
    'can_review': true,
    'required': true,
    'limit': '6000',
    'currency': 'LKR',
    'amount': '6200',
    'rate': '310',
    'rate_date': '2026-08-31',
    'rate_version': 3,
    'version': 6,
    'revision': 1,
  },
};

class _Policy extends PaymentGateway implements SupplierPaymentPolicyGateway {
  @override
  Future<Map<String, Object?>> previewPaymentLimit(
    TenantContext scope, {
    required String action,
    required String currency,
    required String maximum,
    required int version,
  }) async {
    expect((action, currency, maximum, version), ('company', 'LKR', '4000', 6));
    return {
      'version': version,
      'reviewers': 1,
      'companies': [
        {
          'name': 'Demo Services',
          'outstanding': 4,
          'needs_review': 2,
          'missing_rate': 1,
          'sent': 1,
          'reconcile': 1,
        },
      ],
    };
  }

  @override
  Future<Map<String, Object?>?> proposalById(
    TenantContext scope,
    String id,
  ) async => id == _proposal['id'] ? _proposal : null;
  @override
  Future<Map<String, Object?>> paymentPolicy(TenantContext scope) async => {
    'id': 'e',
    'company': 'Demo Services',
    'currency': 'LKR',
    'maximum': '6000',
    'limit': '5000',
    'version': 6,
    'can_company': true,
    'can_group': false,
    'business_date': '2026-08-31',
    'currencies': ['LKR', 'USD'],
  };
  @override
  Future<Map<String, Object?>> paymentPolicyCommand(
    CommandEnvelope<Map<String, Object?>> command,
  ) async {
    await source(command);
    return command.payload['policy_action'] == 'company'
        ? paymentPolicy(command.context)
        : {'id': command.payload['document_id'], 'version': 9};
  }
}

void main() {
  late _Policy gateway;
  late JentraLocalDatabase db;
  late SupplierPaymentController controller;
  setUp(() {
    gateway = _Policy();
    db = JentraLocalDatabase(NativeDatabase.memory());
    controller = SupplierPaymentController(
      scope: const TenantContext(
        tenantId: 't',
        actorId: 'reviewer',
        legalEntityId: 'e',
        branchId: 'b',
      ),
      gateway: gateway,
      references: gateway,
      drafts: QuotationDraftStore.procurement(
        EncryptedDraftRepository(db, DraftCipher(keyStore: Keys())),
      ),
      online: true,
      canManage: false,
      canReview: true,
      canConfigure: true,
    );
  });
  tearDown(() async {
    controller.dispose();
    await db.close();
  });

  test('an independent reviewer can decide only the assigned proposal and retry the same decision', () async {
    await controller.openProposal('payment-a');
    expect(controller.canDecide, isTrue);
    expect(controller.canRecord, isFalse);
    await controller.action('post', reference: 'cannot-post');
    expect(gateway.commands, isEmpty);
    await controller.action(
      'hq_approve',
      reason: 'Checked the supplier credits',
    );
    final original = gateway.commands.single;
    expect(original.expectedEntityVersion, 9);
    expect(original.payload, {
      'document_id': 'payment-a',
      'policy_action': 'approve',
      'policy_version': 6,
      'review_revision': 1,
      'reason': 'Checked the supplier credits',
    });
    gateway.uncertain = false;
    await controller.saveServer();
    expect(gateway.commands.last.commandId, original.commandId);
    expect(controller.selected, isNull);
    expect(controller.local, isNull);
    expect(controller.message, 'Head-office decision recorded.');
  });

  test('the preparer and an out-of-date reviewer cannot approve', () async {
    controller.select({..._proposal, 'submitted_by': 'reviewer'});
    expect(controller.canDecide, isFalse);
    await controller.action('hq_approve', reason: 'Not allowed');
    controller.select({
      ..._proposal,
      'payment_policy': {'stage': 'head_office', 'can_review': false},
    });
    await controller.action('hq_reject', reason: 'Not allowed');
    expect(gateway.commands, isEmpty);
    await controller.openProposal('revoked');
    expect(controller.selected, isNull);
  });

  testWidgets(
    'a queue link shows the group amount and decision controls without bank posting',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplierPaymentWorkspace(
              controller: controller,
              proposalId: 'payment-a',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Demo Services · Branch A'), findsOneWidget);
      expect(find.textContaining('LKR 6200'), findsOneWidget);
      expect(find.textContaining('LKR 6000'), findsOneWidget);
      expect(find.text('Approve for head office'), findsOneWidget);
      expect(find.text('Record payment'), findsNothing);
      expect(find.text('New payment proposal'), findsNothing);
      expect(find.text('Recorded payments'), findsNothing);
      controller.setOnline(false);
      await tester.pumpAndSettle();
      expect(find.text('Approve for head office'), findsNothing);
    },
  );

  testWidgets(
    'company settings block a higher amount and do not expose group controls',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplierPaymentWorkspace(controller: controller),
          ),
        ),
      );
      await tester.tap(find.text('Approval settings'));
      await tester.pumpAndSettle();
      expect(find.text('Company limit'), findsOneWidget);
      expect(find.text('Group rate'), findsNothing);
      await tester.enterText(find.byType(TextFormField).first, '6000.01');
      await tester.enterText(find.byType(TextFormField).last, 'Company rule');
      await tester.tap(find.text('Apply limit'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Use the group maximum'), findsOneWidget);
      expect(gateway.commands, isEmpty);
      await tester.enterText(find.byType(TextFormField).first, '4000');
      await tester.tap(find.text('Apply limit'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2 need head-office review'), findsOneWidget);
      expect(find.textContaining('Do not transfer again'), findsOneWidget);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(gateway.commands, isEmpty);
      gateway.uncertain = false;
      await tester.tap(find.text('Apply limit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm limit'));
      await tester.pumpAndSettle();
      expect(gateway.commands.single.payload['maximum'], '4000');
    },
  );
}
