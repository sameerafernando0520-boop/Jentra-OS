import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jentra_design_system/jentra_design_system.dart';
import 'package:jentra_desktop/src/app_providers.dart';
import 'package:jentra_desktop/src/features/operations/enrollment_management_panel.dart';
import 'package:jentra_domain/jentra_domain.dart';
import 'package:jentra_platform/jentra_platform.dart' show MfaAssurance;

class _Phones extends Fake implements EnrollmentManagement {
  @override
  Future<List<EnrollmentData>> requests({
    required String tenantId,
    required String app,
    required String entityId,
    required String branchId,
    required String status,
    String? requestId,
    EnrollmentData? after,
  }) async {
    expect(
      (tenantId, entityId, branchId, app, status),
      ('demo', 'services', 'a', 'employee', 'pending'),
    );
    return [
      {
        'request_id': 'request',
        'display_name': 'Demo employee',
        'status': 'pending',
        'branch_name': 'Branch A',
        'version': 1,
        'has_photo': true,
      },
    ];
  }

  @override
  Future<List<EnrollmentData>> roster(
    EnrollmentData request,
    String search,
  ) async {
    expect(request['request_id'], 'request');
    expect(search, 'D001');
    return [
      {'display_name': 'Roster match', 'code': 'D001', 'id': 'person'},
    ];
  }
}

void main() {
  testWidgets(
    'a branch manager can match a phone and loses the private dialog on disconnection',
    (tester) async {
      final connection = StreamController<ConnectivityState>();
      addTearDown(connection.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            enrollmentManagementProvider.overrideWithValue(_Phones()),
            activeTenantContextProvider.overrideWithValue(
              const TenantContext(
                tenantId: 'demo',
                legalEntityId: 'services',
                branchId: 'a',
                actorId: 'manager',
              ),
            ),
            authSessionRevisionProvider.overrideWith((ref) => Stream.value(1)),
            businessCapabilitiesProvider.overrideWith(
              (ref) async => {'people.enrollment.review'},
            ),
            sessionAssuranceProvider.overrideWithValue(MfaAssurance.aal2),
            connectivityStateProvider.overrideWith((ref) => connection.stream),
          ],
          child: MaterialApp(
            theme: JentraTheme.light(),
            home: const Scaffold(
              body: SingleChildScrollView(
                child: EnrollmentManagementPanel(tenantId: 'demo'),
              ),
            ),
          ),
        ),
      );
      connection.add(ConnectivityState.online);
      await tester.pumpAndSettle();
      expect(find.text('Set up Employee login'), findsNothing);
      expect(find.text('Review Sales phones'), findsNothing);
      await tester.tap(find.text('Review Employee phones'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Demo employee'));
      await tester.pumpAndSettle();
      expect(find.text('View private photo for 1 minute'), findsOneWidget);
      await tester.tap(find.text('Approve').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'D001');
      await tester.ensureVisible(find.byTooltip('Search this branch'));
      await tester.tap(find.byTooltip('Search this branch'));
      await tester.pumpAndSettle();
      expect(find.text('Roster match · D001'), findsOneWidget);
      connection.add(ConnectivityState.offline);
      await tester.pumpAndSettle();
      expect(find.text('Workspace changed'), findsOneWidget);
      expect(find.text('Roster match · D001'), findsNothing);
      expect(find.text('View private photo for 1 minute'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
