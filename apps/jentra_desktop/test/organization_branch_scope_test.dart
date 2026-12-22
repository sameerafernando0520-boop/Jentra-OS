import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jentra_desktop/src/features/operations/organization_action_queue.dart';
import 'package:jentra_desktop/src/features/platform_control/platform_organization_screen.dart';
import 'package:jentra_desktop/src/features/tenant/manager_appointments_panel.dart';
import 'package:jentra_platform/jentra_platform.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// The SDK otherwise decodes responses on a separate isolate.
// ignore: depend_on_referenced_packages
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';

// Phase 2 candidate screens (20261202090000_department_branch_scope.sql)
// against a synthetic API. No hosted project or account is used.
void main() {
  testWidgets('administrator appoints a branch manager and revokes one', (
    tester,
  ) async {
    final calls = <String, Map<String, Object?>>{};
    await _open(
      tester,
      calls,
      const ManagerAppointmentsPanel(tenantId: 'tenant-1'),
      {
        'organization_manager_appointments': [_appointment],
        'organization_appointment_options': _options,
        'organization_appoint_manager': {'id': 'appointment-2'},
        'organization_revoke_appointment': {'status': 'revoked'},
      },
    );
    expect(find.text('Managers'), findsOneWidget);
    expect(find.text('HR Branch A · Human Resources'), findsOneWidget);
    expect(
      find.text('HR manager · Branch Scope Company · Branch A'),
      findsOneWidget,
    );

    await tester.tap(find.text('Appoint manager'));
    await tester.pumpAndSettle();
    await _choose(tester, const ValueKey('appointment-member'), 'HR Branch B');
    await _choose(
      tester,
      const ValueKey<(String, String?)>(('appointment-department', null)),
      'Human Resources',
    );
    expect(
      find.text('HR manager (all Human Resources permissions)'),
      findsOneWidget,
    );
    await _choose(
      tester,
      const ValueKey('appointment-company'),
      'Branch Scope Company',
    );
    await _choose(
      tester,
      const ValueKey(('appointment-branch', 'entity-1')),
      'Branch B',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Appoint'));
    await tester.pumpAndSettle();
    expect(calls['organization_appoint_manager'], {
      'p_tenant_id': 'tenant-1',
      'p_role_id': null,
      'p_legal_entity_id': 'entity-1',
      'p_branch_id': 'branch-b',
      'p_membership_id': 'membership-b',
      'p_department': 'hr',
    });
    expect(find.text('Appoint'), findsNothing);

    await tester.tap(find.byTooltip('Revoke appointment'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'HR Branch A loses Human Resources access in Branch Scope Company · Branch A.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Revoke'));
    await tester.pumpAndSettle();
    expect(calls['organization_revoke_appointment'], {
      'p_tenant_id': 'tenant-1',
      'p_appointment_id': 'appointment-1',
      'p_expected_version': 1,
    });
  });

  testWidgets(
    'a manager can cover selected branches and cannot overlap a company grant',
    (tester) async {
      final calls = <String, Map<String, Object?>>{};
      await _open(
        tester,
        calls,
        const ManagerAppointmentsPanel(tenantId: 'tenant-1'),
        {
          'organization_manager_appointments': [_appointment],
          'organization_appointment_options': _options,
          'organization_save_manager_locations': {'id': 'appointment-2'},
        },
      );
      await tester.tap(find.text('Appoint manager'));
      await tester.pumpAndSettle();
      await _choose(
        tester,
        const ValueKey('appointment-member'),
        'HR Branch B',
      );
      await _choose(
        tester,
        const ValueKey<(String, String?)>(('appointment-department', null)),
        'Human Resources',
      );
      await _choose(
        tester,
        const ValueKey('appointment-company'),
        'Branch Scope Company',
      );
      await _choose(
        tester,
        const ValueKey(('appointment-branch', 'entity-1')),
        'Branch A',
      );
      await tester.tap(find.text('Add another location'));
      await tester.pumpAndSettle();
      await _choose(
        tester,
        const ValueKey('appointment-company-1'),
        'Branch Scope Company',
      );
      await _choose(
        tester,
        const ValueKey(('appointment-branch-1', 'entity-1')),
        'All branches',
      );
      expect(find.textContaining('These locations overlap'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Appoint'))
            .onPressed,
        isNull,
      );
      await _choose(
        tester,
        const ValueKey(('appointment-branch-1', 'entity-1')),
        'Branch B',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Appoint'));
      await tester.pumpAndSettle();
      expect(calls['organization_save_manager_locations']?['p_locations'], [
        {'legal_entity_id': 'entity-1', 'branch_id': 'branch-a'},
        {'legal_entity_id': 'entity-1', 'branch_id': 'branch-b'},
      ]);
    },
  );

  testWidgets('the Managers section stays hidden from other members', (
    tester,
  ) async {
    await _open(
      tester,
      {},
      const ManagerAppointmentsPanel(tenantId: 'tenant-1'),
      {'organization_manager_appointments': _adminRequired},
    );
    expect(find.text('Managers'), findsNothing);
    expect(find.text('Appoint manager'), findsNothing);
  });

  testWidgets('assigned work lists overdue items first and closes tasks', (
    tester,
  ) async {
    final calls = <String, Map<String, Object?>>{};
    final queue = [
      {
        'id': 'task-1',
        'kind': 'task',
        'department': 'hr',
        'title': 'Check branch A rosters',
        'branch_name': 'Branch A',
        'due_at': '2026-12-01T03:30:00Z',
        'assignee_name': 'HR Branch A',
        'status': 'open',
        'overdue': true,
        'version': 2,
        'decide_in': 'queue',
      },
      {
        'id': 'leave-1',
        'kind': 'approval',
        'department': 'hr',
        'title': 'Leave request',
        'branch_name': 'Branch A',
        'status': 'submitted',
        'overdue': false,
        'version': 1,
        'decide_in': 'source',
      },
    ];
    await _open(
      tester,
      calls,
      const OrganizationActionQueuePanel(tenantId: 'tenant-1'),
      {
        'organization_action_queue_page': () => {
          'items': calls.containsKey('organization_decide_work_item')
              ? queue.sublist(1)
              : queue,
        },
        'organization_decide_work_item': {'status': 'done'},
      },
    );
    expect(find.text('Assigned work'), findsOneWidget);
    expect(find.text('Check branch A rosters (overdue)'), findsOneWidget);
    expect(
      find.text('Human Resources · Branch A · Decide in its workspace'),
      findsOneWidget,
    );
    expect(find.text('Mark done'), findsOneWidget);

    await tester.tap(find.text('Mark done'));
    await tester.pumpAndSettle();
    expect(calls['organization_decide_work_item'], {
      'p_tenant_id': 'tenant-1',
      'p_item_id': 'task-1',
      'p_expected_version': 2,
      'p_status': 'done',
      'p_note': null,
    });
    expect(find.text('Check branch A rosters (overdue)'), findsNothing);
    expect(find.text('Leave request'), findsOneWidget);
  });

  testWidgets(
    'queue distinguishes repeated branch names and resets cursors on filter',
    (tester) async {
      final calls = <String, Map<String, Object?>>{};
      const api = 'organization_action_queue_page';
      const item = {
        'id': 'sample',
        'kind': 'task',
        'department': 'hr',
        'title': 'Review roster',
        'branch_name': 'Branch A',
        'status': 'open',
        'version': 1,
        'decide_in': 'queue',
      };
      await _open(
        tester,
        calls,
        const OrganizationActionQueuePanel(
          tenantId: 'tenant-1',
          legalEntityId: 'entity-1',
          branchId: 'branch-a',
        ),
        {
          api: () {
            final second = calls[api]?['p_after'] != null;
            return {
              'items': [
                {
                  ...item,
                  'company_name': second ? 'Demo Services' : 'Demo Trading',
                },
              ],
              if (!second) 'next_cursor': {'id': 'sample'},
            };
          },
        },
      );
      expect(find.textContaining('Demo Trading · Branch A'), findsOneWidget);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Demo Services · Branch A'), findsOneWidget);
      expect(calls[api]?['p_after'], {'id': 'sample'});
      await tester.tap(find.text('Current branch only'));
      await tester.pumpAndSettle();
      expect(calls[api]?['p_after'], isNull);
      expect(calls[api]?['p_current_branch'], isTrue);
      expect(find.textContaining('Demo Trading · Branch A'), findsOneWidget);
    },
  );

  testWidgets('assigned work is hidden when there is none', (tester) async {
    await _open(
      tester,
      {},
      const OrganizationActionQueuePanel(tenantId: 'tenant-1'),
      {
        'organization_action_queue_page': {'items': <Object?>[]},
      },
    );
    expect(find.text('Assigned work'), findsNothing);
  });
}

const _appointment = {
  'id': 'appointment-1',
  'membership_id': 'membership-a',
  'member_name': 'HR Branch A',
  'department': 'hr',
  'role_id': 'role-hr',
  'role_name': 'HR manager',
  'legal_entity_id': 'entity-1',
  'company_name': 'Branch Scope Company',
  'branch_id': 'branch-a',
  'branch_name': 'Branch A',
  'status': 'active',
  'version': 1,
  'history': <Object?>[],
};

const _options = {
  'members': [
    {
      'membership_id': 'membership-b',
      'name': 'HR Branch B',
      'username': null,
      'department': null,
    },
  ],
  'roles': [
    {
      'id': 'role-hr',
      'code': 'department.hr',
      'name': 'HR manager',
      'department': 'hr',
    },
  ],
  'companies': [
    {
      'id': 'entity-1',
      'name': 'Branch Scope Company',
      'branches': [
        {'id': 'branch-a', 'name': 'Branch A'},
        {'id': 'branch-b', 'name': 'Branch B'},
      ],
    },
  ],
};

// Marks a response the synthetic API refuses like a non-administrator call.
const _adminRequired = Object();

Future<void> _choose(WidgetTester tester, Key field, String option) async {
  await tester.tap(find.byKey(field));
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

Future<void> _open(
  WidgetTester tester,
  Map<String, Map<String, Object?>> calls,
  Widget panel,
  Map<String, Object?> responses,
) async {
  tester.view.physicalSize = const Size(1400, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final client = SupabaseClient(
    'https://example.test',
    'synthetic-public-key',
    isolate: _TestJsonCodec(),
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      final function = request.url.pathSegments.last;
      calls[function] = Map<String, Object?>.from(
        jsonDecode(request.body.isEmpty ? '{}' : request.body) as Map,
      );
      if (!responses.containsKey(function)) {
        throw StateError('Unexpected test request $function');
      }
      final response = responses[function];
      if (identical(response, _adminRequired)) {
        return http.Response(
          jsonEncode({
            'code': '42501',
            'message': 'Organization administrator required.',
          }),
          403,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response(
        jsonEncode(response is Object? Function() ? response() : response),
        200,
        request: request,
        headers: {'content-type': 'application/json'},
      );
    }),
  );
  addTearDown(client.dispose);
  await tester.runAsync(() async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          platformOrganizationGatewayProvider.overrideWithValue(
            PlatformOrganizationGateway(client),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(body: ListView(children: [panel])),
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
  });
  await tester.pumpAndSettle();
}

final class _TestJsonCodec extends Fake implements YAJsonIsolate {
  @override
  Future<dynamic> decode(String json) async => jsonDecode(json);

  @override
  Future<String> encode(Object? json) async => jsonEncode(json);
}
