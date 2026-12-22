import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jentra_desktop/src/app_providers.dart';
import 'package:jentra_desktop/src/features/operations/company_comparison.dart';
import 'package:jentra_design_system/jentra_design_system.dart';
import 'package:jentra_platform/jentra_platform.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  var denied = false;
  late SupabaseClient client;
  setUp(() {
    client = SupabaseClient(
      'https://example.invalid',
      'synthetic-test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        final data = jsonDecode(request.body) as Map;
        expect(data['p_tenant_id'], 'g');
        if (request.url.path.endsWith('/financial_statement_page')) {
          expect(data['p_report_id'], 'report');
          return http.Response(
            jsonEncode({
              'items': [
                {'code': '400', 'name': 'Revenue account', 'amount': '50.00'},
              ],
            }),
            200,
            request: request,
          );
        }
        expect(request.url.path, endsWith('/compare_company_reports'));
        expect(data['p_company_ids'], ['Trading', 'Services']);
        if (denied) {
          return http.Response(
            '{"message":"Denied","code":"42501"}',
            403,
            request: request,
          );
        }
        return http.Response(
          jsonEncode([
            {
              'company_id': 'Trading',
              'name': 'Trading',
              'currency': 'USD',
              'as_of': data['p_as_of'],
              'balances': null,
            },
            {
              'company_id': 'Services',
              'name': 'Services',
              'currency': 'LKR',
              'as_of': data['p_as_of'],
              'branch_id': 'b',
              'statement': {
                'id': 'report',
                'period_start': '2026-08-01',
                'generated_at': '2026-09-03',
                'revenue': '50.00',
                'expenses': '20.00',
                'net_profit': '30.00',
                'base_currency_code': 'LKR',
              },
              'balances': [
                {'kind': 'AP', 'currency_code': 'USD', 'amount': '25.04'},
              ],
            },
          ]),
          200,
          request: request,
        );
      }),
    );
  });
  tearDown(() async => client.dispose());
  testWidgets(
    'comparison keeps companies separate and clears data on denied refresh',
    (tester) async {
      final scope = BusinessScopeState(
        tenants: const [
          TenantSummary(
            id: 'g',
            name: 'Demo',
            slug: 'demo',
            status: 'active',
            membershipStatus: 'active',
          ),
        ],
        legalEntities: [
          for (final name in ['Trading', 'Services'])
            LegalEntitySummary(
              id: name,
              tenantId: 'g',
              name: name,
              code: name[0],
              currencyCode: name == 'Trading' ? 'USD' : 'LKR',
              timezone: 'Asia/Colombo',
              status: 'active',
            ),
        ],
        branches: const [],
        tenantId: 'g',
        legalEntityId: 'Trading',
        branchId: 'branch',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            foundationGatewayProvider.overrideWithValue(
              SupabaseFoundationGateway(client, useWorkspaceScope: true),
            ),
            activeTenantContextProvider.overrideWithValue(
              scope.toContext('reviewer'),
            ),
            authSessionRevisionProvider.overrideWith((_) => Stream.value(1)),
            businessScopeProvider.overrideWithBuild(
              (ref, notifier) async => scope,
            ),
          ],
          child: MaterialApp(
            theme: JentraTheme.light(),
            home: const Scaffold(
              body: SingleChildScrollView(child: CompanyComparison()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compare company reports'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Services · S'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compare'));
      await tester.pumpAndSettle();
      expect(find.text('No saved statement at this cutoff.'), findsOneWidget);
      expect(
        find.text('Company-wide balance access required.'),
        findsOneWidget,
      );
      expect(find.text('30.00'), findsOneWidget);
      expect(find.text('USD 25.04'), findsOneWidget);
      await tester.ensureVisible(find.text('Open saved accounts'));
      await tester.tap(find.text('Open saved accounts'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Revenue account'), findsOneWidget);
      denied = true;
      await tester.ensureVisible(find.text('Compare'));
      await tester.tap(find.text('Compare'));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('30.00'), findsNothing);
      expect(find.textContaining('Revenue account'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
