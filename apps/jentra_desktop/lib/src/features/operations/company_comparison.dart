import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jentra_design_system/jentra_design_system.dart';
import 'package:jentra_platform/jentra_platform.dart';

import '../../app_providers.dart';

typedef _Row = Map<String, dynamic>;

class CompanyComparison extends ConsumerWidget {
  const CompanyComparison({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gateway = ref.watch(foundationGatewayProvider);
    final scope = ref.watch(businessScopeProvider);
    final actor = ref.watch(activeTenantContextProvider);
    final session = ref.watch(authSessionRevisionProvider);
    if (gateway == null ||
        actor == null ||
        scope.isLoading ||
        scope.hasError ||
        session.hasError ||
        session.isLoading ||
        scope.value == null) {
      return const SizedBox.shrink();
    }
    return _ComparisonForm(
      key: ValueKey((actor.actorId, scope.value, session.value)),
      gateway: gateway,
      scope: scope.requireValue,
    );
  }
}

class _ComparisonForm extends StatefulWidget {
  const _ComparisonForm({
    super.key,
    required this.gateway,
    required this.scope,
  });
  final SupabaseFoundationGateway gateway;
  final BusinessScopeState scope;
  @override
  State<_ComparisonForm> createState() => _ComparisonState();
}

class _ComparisonState extends State<_ComparisonForm> {
  late final selected = <String>{?widget.scope.legalEntityId};
  late DateTime cutoff = DateTime(DateTime.now().year, DateTime.now().month, 0);
  String get date => cutoff.toIso8601String().substring(0, 10);
  Future<List<_Row>>? request;
  Timer? expiry;

  @override
  void dispose() {
    expiry?.cancel();
    super.dispose();
  }

  void compare() {
    expiry?.cancel();
    setState(() {
      request = widget.gateway.compareCompanies(
        widget.scope.tenantId,
        date,
        selected.toList(),
      );
      // A synchronous refusal can arrive before FutureBuilder subscribes.
      // The original future still delivers the refusal to the retry view.
      request!.ignore();
    });
    // Re-read grants on an open comparison and discard old data during refresh.
    expiry = Timer(const Duration(minutes: 1), () {
      if (mounted && request != null) compare();
    });
  }

  Future<void> pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: cutoff,
      firstDate: DateTime(1900),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (mounted && picked != null) {
      setState(() {
        cutoff = picked;
        request = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final companies = widget.scope.legalEntities;
    return Padding(
      padding: const EdgeInsets.only(bottom: JentraSpacing.x4),
      child: JentraPanel(
        child: ExpansionTile(
          title: const Text('Compare company reports'),
          subtitle: const Text(
            'Saved income statements and dated balances in each currency',
          ),
          tilePadding: EdgeInsets.zero,
          expandedAlignment: Alignment.centerLeft,
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          onExpansionChanged: (open) {
            if (!open) {
              expiry?.cancel();
              setState(() => request = null);
            }
          },
          children: [
            const Text(
              'Choose up to 12 companies with full financial access. Branch access alone cannot open a company statement.',
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final company in companies)
                  FilterChip(
                    label: Text('${company.name} · ${company.code}'),
                    selected: selected.contains(company.id),
                    onSelected:
                        selected.length == 12 && !selected.contains(company.id)
                        ? null
                        : (include) => setState(() {
                            if (include) {
                              selected.add(company.id);
                            } else {
                              selected.remove(company.id);
                            }
                            request = null;
                          }),
                  ),
              ],
            ),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: pickDate,
                  icon: const Icon(Icons.date_range),
                  label: Text('As of $date'),
                ),
                FilledButton(
                  onPressed: selected.isEmpty ? null : compare,
                  child: const Text('Compare'),
                ),
              ],
            ),
            if (request != null)
              FutureBuilder<List<_Row>>(
                key: ObjectKey(request),
                future: request,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return _Retry(
                      'Check company-wide access and choose a date that has started in every selected company.',
                      compare,
                    );
                  }
                  if (!snapshot.hasData) {
                    return const LinearProgressIndicator(
                      semanticsLabel: 'Loading statements',
                    );
                  }
                  final rows = snapshot.requireData;
                  if (rows.isEmpty) {
                    return const Text('No company reports available.');
                  }
                  final periods = rows
                      .map((row) => row['statement']?['period_start'])
                      .nonNulls
                      .toSet();
                  final mismatched = periods.length > 1;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 16),
                      if (mismatched)
                        const Text(
                          'Reporting periods differ. Review each source before comparing performance.',
                        ),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final width = (constraints.maxWidth - 12) / 2;
                          final columnWidth = width.clamp(260.0, 420.0);
                          return SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final row in rows)
                                  SizedBox(
                                    width: columnWidth,
                                    child: _CompanyColumn(
                                      key: ValueKey(row['company_id']),
                                      row: row,
                                      gateway: widget.gateway,
                                      tenant: widget.scope.tenantId,
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _CompanyColumn extends StatefulWidget {
  const _CompanyColumn({
    super.key,
    required this.row,
    required this.gateway,
    required this.tenant,
  });
  final _Row row;
  final SupabaseFoundationGateway gateway;
  final String tenant;
  @override
  State<_CompanyColumn> createState() => _CompanyColumnState();
}

class _CompanyColumnState extends State<_CompanyColumn> {
  Future<_Row>? source;
  int offset = 0;
  void load(int page) {
    final row = widget.row;
    setState(() {
      offset = page;
      source = widget.gateway.comparisonSource(
        widget.tenant,
        row['company_id'] as String,
        row['branch_id'] as String,
        row['statement']['id'] as String,
        page,
      );
      source!.ignore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final report = row['statement'] as _Row?;
    final balances = (row['balances'] as List?)?.cast<_Row>();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${row['name']} · ${report?['base_currency_code'] ?? row['currency']}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text('Through ${row['as_of']}'),
            const Divider(),
            if (report == null)
              const Text('No saved statement at this cutoff.')
            else ...[
              Text('From ${report['period_start']}'),
              for (final item in const {
                'revenue': 'Revenue',
                'expenses': 'Expenses',
                'net_profit': 'Net profit',
              }.entries)
                JentraReportValue(
                  item.value,
                  report[item.key]?.toString() ?? 'Unavailable',
                ),
              Text(
                'Saved ${report['generated_at']}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const Divider(),
            const Text('Open balances after credits'),
            if (balances == null)
              const Text('Company-wide balance access required.')
            else if (balances.isEmpty)
              const Text('No open items at this cutoff.')
            else
              for (final balance in balances)
                JentraReportValue(
                  balance['kind'] == 'AR' ? 'Customers' : 'Suppliers',
                  '${balance['currency_code']} ${balance['amount']}',
                ),
            if (report != null)
              TextButton(
                onPressed: () =>
                    source == null ? load(0) : setState(() => source = null),
                child: Text(
                  source == null ? 'Open saved accounts' : 'Hide accounts',
                ),
              ),
            if (source != null)
              FutureBuilder<_Row>(
                key: ObjectKey(source),
                future: source,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return _Retry(
                      'Could not open this source. Check access.',
                      () => load(offset),
                    );
                  }
                  if (!snapshot.hasData) return const LinearProgressIndicator();
                  final page = snapshot.requireData;
                  return Column(
                    children: [
                      for (final account
                          in (page['items'] as List).cast<_Row>())
                        JentraReportValue(
                          '${account['code']}  ${account['name']}',
                          '${account['amount']}',
                        ),
                      Wrap(
                        children: [
                          if (offset > 0)
                            TextButton(
                              onPressed: () => load(offset - 50),
                              child: const Text('Previous'),
                            ),
                          if (page['next_offset'] != null)
                            TextButton(
                              onPressed: () => load(page['next_offset'] as int),
                              child: const Text('Next'),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _Retry extends StatelessWidget {
  const _Retry(this.message, this.retry);
  final String message;
  final VoidCallback retry;
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Wrap(
      children: [
        Text(message),
        TextButton(onPressed: retry, child: const Text('Retry')),
      ],
    ),
  );
}
