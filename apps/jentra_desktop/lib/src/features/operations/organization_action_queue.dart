import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:jentra_platform/jentra_platform.dart';

import '../../app_providers.dart';
import '../platform_control/platform_organization_screen.dart'
    show platformOrganizationGatewayProvider;
import '../tenant/manager_appointments_panel.dart' show managerDepartments;
import 'enrollment_management_panel.dart';
import 'operational_link.dart';

typedef ActionQueueRow = Map<String, Object?>;
typedef _Scope = ({String tenantId, String? company, String? branch});
typedef _Filters = ({bool currentBranch, String? kind, String? department});
typedef _Page = ({List<ActionQueueRow> items, ActionQueueRow? next});

Future<_Page> _readPage(
  PlatformOrganizationGateway gateway,
  _Scope scope, {
  ActionQueueRow? cursor,
  ActionQueueRow? source,
  _Filters? filters,
}) async {
  final page = await gateway.rpc<Map<String, dynamic>>(
    'organization_action_queue_page',
    {
      'p_tenant_id': scope.tenantId,
      'p_legal_entity_id': scope.company,
      'p_branch_id': scope.branch,
      'p_after': cursor,
      if (filters != null) ...{
        'p_current_branch': filters.currentBranch,
        'p_kind': filters.kind,
        'p_department': filters.department,
      },
      if (source != null) ...{
        'p_source': source['source'],
        'p_item_id': source['id'],
      },
    },
  );
  return (
    items: [
      for (final row in (page['items'] as List).whereType<Map>())
        Map<String, Object?>.from(row),
    ],
    next: page['next_cursor'] as ActionQueueRow?,
  );
}

final _queueProvider = FutureProvider.autoDispose
    .family<_Page, (_Scope, ActionQueueRow?, _Filters)>((ref, query) async {
      ref.watch(authSessionRevisionProvider);
      final gateway = ref.watch(platformOrganizationGatewayProvider);
      if (gateway == null) return (items: <ActionQueueRow>[], next: null);
      return _readPage(gateway, query.$1, cursor: query.$2, filters: query.$3);
    }, retry: (_, _) => null);

String actionQueueDetail(ActionQueueRow item) {
  final due = DateTime.tryParse('${item['due_at']}');
  return [
    managerDepartments[item['department']] ?? 'Other',
    if (item['company_name'] != null) item['company_name'],
    if (item['branch_name'] != null)
      item['branch_name']
    else if (item['company_name'] != null)
      'All branches',
    if (due != null)
      'Due ${DateFormat('d MMM yyyy, HH:mm').format(due.toLocal())}',
    if (item['assignee_name'] != null) 'Assigned to ${item['assignee_name']}',
    if (item['decide_in'] == 'source' && _destination(item) == null)
      'Decide in its workspace',
  ].join(' · ');
}

// Source data may identify a document, never a client-supplied URL.
(String, String)? _destination(ActionQueueRow item) {
  if (item['decide_in'] != 'source' ||
      item['source_id'] == null ||
      item['legal_entity_id'] == null ||
      item['branch_id'] == null) {
    return null;
  }
  if (item['source'] == 'mobile_enrollment') {
    return const ('Review phone', 'enrollment');
  }
  return switch (item['source_type']) {
    'people.enrollment_request' ||
    'sales.enrollment_request' => const ('Review phone', 'enrollment'),
    'people.leave_request' => const ('Open leave', '/people/workforce'),
    'purchase_order' => const ('Open orders', '/procurement/orders'),
    'purchase_requisition' => const ('Open requests', '/procurement'),
    'payment_proposal' => (
      'Open payment',
      Uri(
        path: '/procurement/payments',
        queryParameters: {'proposal': item['source_id'] as String},
      ).toString(),
    ),
    'manual_journal' => const ('Open journals', '/finance/journals'),
    'sales_quotation' => const ('Open quotations', '/sales'),
    'crm_lead' || 'crm_opportunity' => const ('Open CRM', '/crm'),
    'stock_count' => const ('Open counts', '/inventory/counts'),
    'inventory_disposition' => const (
      'Open dispositions',
      '/inventory/dispositions',
    ),
    'stock_opening' => const ('Open inventory', '/inventory'),
    _ => null,
  };
}

String? _documentLink(_Scope scope, ActionQueueRow item) {
  if (item['source'] != 'workflow_approval') return null;
  final kind = switch (item['source_type']) {
    'sales_quotation' => 'quotation',
    'crm_lead' => 'lead',
    'crm_opportunity' => 'opportunity',
    _ => item['source_type'],
  };
  return parseOperationalDocumentLocation(
    Uri(
      path: '/operations/documents',
      queryParameters: {
        'tenant': scope.tenantId,
        'entity': item['legal_entity_id'],
        'branch': item['branch_id'],
        'kind': kind,
        'id': item['source_id'],
      },
    ).toString(),
  );
}

/// Tasks and decisions across permitted locations. Mobile enrollment reviews
/// also require the active branch and a live, verified staff session.
class OrganizationActionQueuePanel extends ConsumerWidget {
  const OrganizationActionQueuePanel({
    required this.tenantId,
    this.legalEntityId,
    this.branchId,
    super.key,
  });

  final String tenantId;
  final String? legalEntityId, branchId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gateway = ref.watch(platformOrganizationGatewayProvider);
    final revision = ref.watch(authSessionRevisionProvider);
    if (gateway == null || !revision.hasValue || revision.hasError) {
      return const SizedBox.shrink();
    }
    final scope = (
      tenantId: tenantId,
      company: legalEntityId,
      branch: branchId,
    );
    return _Queue(
      key: ValueKey((scope, revision.value, gateway)),
      gateway: gateway,
      scope: scope,
    );
  }
}

class _Queue extends ConsumerStatefulWidget {
  const _Queue({required this.scope, required this.gateway, super.key});
  final _Scope scope;
  final PlatformOrganizationGateway gateway;

  @override
  ConsumerState<_Queue> createState() => _QueueState();
}

class _QueueState extends ConsumerState<_Queue> {
  // Retain cursors only. Previously viewed pages must be read again after
  // permission changes, including when going back.
  final pages = <ActionQueueRow?>[null];
  bool currentBranch = false;
  String? kind, department;
  _Filters get filters =>
      (currentBranch: currentBranch, kind: kind, department: department);
  void _filter(VoidCallback change) => setState(() {
    change();
    pages.removeRange(1, pages.length);
  });
  bool busy = false;
  late final AppLifecycleListener lifecycle;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: _refresh);
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!busy) _refresh();
    });
  }

  @override
  void dispose() {
    lifecycle.dispose();
    _timer.cancel();
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    ref.invalidate(_queueProvider((widget.scope, pages.last, filters)));
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _act(ActionQueueRow item, {String? document}) async {
    if (busy) return;
    setState(() => busy = true);
    final scope = widget.scope;
    final gateway = widget.gateway;
    final task = item['decide_in'] == 'queue';
    try {
      if (task) {
        await gateway.rpc<Object?>('organization_decide_work_item', {
          'p_tenant_id': scope.tenantId,
          'p_item_id': item['id'],
          'p_expected_version': item['version'],
          'p_status': 'done',
          'p_note': null,
        });
        return;
      }
      final destination = _destination(item);
      if (destination == null) return;
      final company = item['legal_entity_id'] as String;
      final branch = item['branch_id'] as String;
      final switchScope = scope.company != company || scope.branch != branch;
      if (switchScope) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Switch workspace?'),
            content: Text(
              'Open ${item['title']} in ${item['company_name']} · ${item['branch_name']}?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Switch and open'),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
      }
      final fresh = (await _readPage(
        gateway,
        scope,
        source: item,
      )).items.singleOrNull;
      if (!mounted) return;
      if (fresh == null ||
          fresh['id'] != item['id'] ||
          fresh['source'] != item['source'] ||
          fresh['source_type'] != item['source_type'] ||
          fresh['source_id'] != item['source_id'] ||
          fresh['legal_entity_id'] != company ||
          fresh['branch_id'] != branch ||
          fresh['version'] != item['version']) {
        _message(
          'This work changed or is no longer available. The list is refreshed.',
        );
        return;
      }
      final allowed = await ref
          .read(businessScopeProvider.notifier)
          .selectPermittedContext(
            tenantId: scope.tenantId,
            legalEntityId: company,
            branchId: branch,
            isCurrent: () => mounted,
          );
      if (!mounted) return;
      if (!allowed) {
        _message('This workspace is no longer available.');
        return;
      }
      if (destination.$2 == 'enrollment') {
        final app =
            item['source_type'] == 'sales' || item['department'] == 'sales'
            ? 'sales'
            : 'employee';
        await showEnrollmentReview(
          context,
          tenantId: scope.tenantId,
          app: app,
          requestId: item['source_id'] as String,
        );
      } else {
        await context.push<void>(document ?? destination.$2);
      }
    } catch (error) {
      final code = error is PlatformOrganizationFailure ? error.code : null;
      _message(switch (code) {
        'WORK_ITEM_VERSION_CONFLICT' ||
        'WORK_ITEM_CLOSED' ||
        'WORK_ITEM_ACCESS_DENIED' =>
          'This work changed or is no longer available. The list is refreshed.',
        _ =>
          task
              ? 'The work could not be closed.'
              : 'The workspace could not be opened.',
      });
    } finally {
      if (mounted) {
        setState(() => busy = false);
        _refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(
      _queueProvider((widget.scope, pages.last, filters)),
    );
    if (!state.isLoading &&
        !state.hasError &&
        state.value?.items.isEmpty == true &&
        pages.length == 1 &&
        !currentBranch &&
        department == null &&
        kind == null) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Assigned work',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton(
              tooltip: 'Refresh assigned work',
              icon: const Icon(Icons.refresh),
              onPressed: busy || state.isLoading
                  ? null
                  : () {
                      setState(() => pages.removeRange(1, pages.length));
                      _refresh();
                    },
            ),
          ],
        ),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (widget.scope.branch != null)
              FilterChip(
                label: const Text('Current branch only'),
                selected: currentBranch,
                onSelected: busy
                    ? null
                    : (selected) => _filter(() => currentBranch = selected),
              ),
            DropdownButton<String>(
              value: department,
              hint: const Text('All departments'),
              items: [
                const DropdownMenuItem<String>(child: Text('All departments')),
                for (final entry in managerDepartments.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: busy
                  ? null
                  : (value) => _filter(() => department = value),
            ),
            DropdownButton<String>(
              value: kind,
              hint: const Text('All work'),
              items: const [
                DropdownMenuItem<String>(child: Text('All work')),
                DropdownMenuItem(value: 'task', child: Text('Tasks')),
                DropdownMenuItem(value: 'approval', child: Text('Approvals')),
                DropdownMenuItem(
                  value: 'profile_review',
                  child: Text('Phone reviews'),
                ),
              ],
              onChanged: busy ? null : (value) => _filter(() => kind = value),
            ),
          ],
        ),
        state.when(
          skipLoadingOnRefresh: false,
          loading: () => const LinearProgressIndicator(),
          error: (_, _) => const Text(
            'Assigned work could not be loaded. Refresh to try again.',
          ),
          data: (page) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final item in page.items) _row(context, item),
              if (page.items.isEmpty) const Text('No more work on this page.'),
              if (page.next != null || pages.length > 1)
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  children: [
                    TextButton(
                      onPressed: busy || pages.length == 1
                          ? null
                          : () => setState(pages.removeLast),
                      child: const Text('Previous'),
                    ),
                    Text('Page ${pages.length}'),
                    TextButton(
                      onPressed: busy || page.next == null
                          ? null
                          : () => setState(() => pages.add(page.next)),
                      child: const Text('Next'),
                    ),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _row(BuildContext context, ActionQueueRow item) {
    final destination = _destination(item);
    final document = _documentLink(widget.scope, item);
    final overdue = item['overdue'] == true;
    final action = item['decide_in'] == 'queue' ? 'Mark done' : destination?.$1;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        overdue
            ? Icons.warning_amber_outlined
            : item['kind'] == 'task'
            ? Icons.task_alt_outlined
            : Icons.fact_check_outlined,
        color: overdue ? Theme.of(context).colorScheme.error : null,
      ),
      title: Text('${item['title']}${overdue ? ' (overdue)' : ''}'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(actionQueueDetail(item)),
          if (action != null || document != null)
            Wrap(
              children: [
                if (action != null)
                  TextButton(
                    onPressed: busy ? null : () => _act(item),
                    child: Text(action),
                  ),
                if (document != null)
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => _act(item, document: document),
                    child: const Text('View document'),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
