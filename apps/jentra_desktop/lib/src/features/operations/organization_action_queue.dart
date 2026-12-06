import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:jentra_platform/jentra_platform.dart';

import '../platform_control/platform_organization_screen.dart'
    show platformOrganizationGatewayProvider;
import '../tenant/manager_appointments_panel.dart' show managerDepartments;

typedef ActionQueueRow = Map<String, Object?>;

/// Work items, submitted leave and workflow approvals the signed-in member
/// can act on (candidate 20261202090000_department_branch_scope.sql).
final organizationActionQueueProvider = FutureProvider.autoDispose
    .family<List<ActionQueueRow>, String>((ref, tenantId) async {
      final gateway = ref.watch(platformOrganizationGatewayProvider);
      if (gateway == null) return const [];
      final queue = await gateway.rpc<Map<String, dynamic>>(
        'organization_action_queue',
        {'p_tenant_id': tenantId},
      );
      return [
        for (final row
            in (queue['items'] as List? ?? const []).whereType<Map>())
          Map<String, Object?>.from(row),
      ];
    }, retry: (_, _) => null);

String actionQueueDetail(ActionQueueRow item) {
  final due = DateTime.tryParse('${item['due_at']}');
  return [
    managerDepartments[item['department']] ?? 'Other',
    if (item['branch_name'] != null) item['branch_name'],
    if (due != null)
      'Due ${DateFormat('d MMM yyyy, HH:mm').format(due.toLocal())}',
    if (item['assignee_name'] != null) 'Assigned to ${item['assignee_name']}',
    if (item['decide_in'] == 'source') 'Decide in its workspace',
  ].join(' · ');
}

/// Assigned work in one place, overdue first. Tasks are closed here;
/// profile reviews and approvals are decided in their own workspaces.
class OrganizationActionQueuePanel extends ConsumerWidget {
  const OrganizationActionQueuePanel({required this.tenantId, super.key});

  final String tenantId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gateway = ref.watch(platformOrganizationGatewayProvider);
    final provider = organizationActionQueueProvider(tenantId);
    final state = ref.watch(provider);
    if (gateway == null || (state.hasValue && state.value!.isEmpty)) {
      return const SizedBox.shrink();
    }

    Future<void> markDone(ActionQueueRow item) async {
      try {
        await gateway.rpc<Object?>('organization_decide_work_item', {
          'p_tenant_id': tenantId,
          'p_item_id': item['id'],
          'p_expected_version': item['version'],
          'p_status': 'done',
          'p_note': null,
        });
      } on PlatformOrganizationFailure catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                error.code == 'WORK_ITEM_VERSION_CONFLICT' ||
                        error.code == 'WORK_ITEM_CLOSED'
                    ? 'This work changed. The list is refreshed.'
                    : 'The work could not be closed.',
              ),
            ),
          );
        }
      }
      if (context.mounted) ref.invalidate(provider);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Assigned work', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        state.when(
          loading: () => const LinearProgressIndicator(),
          error: (_, _) => const Text('Assigned work could not be loaded.'),
          data: (items) => Column(
            children: [
              for (final item in items)
                ListTile(
                  leading: Icon(
                    item['overdue'] == true
                        ? Icons.warning_amber_outlined
                        : item['kind'] == 'task'
                        ? Icons.task_alt_outlined
                        : Icons.fact_check_outlined,
                    color: item['overdue'] == true
                        ? Theme.of(context).colorScheme.error
                        : null,
                  ),
                  title: Text(
                    item['overdue'] == true
                        ? '${item['title']} (overdue)'
                        : '${item['title']}',
                  ),
                  subtitle: Text(actionQueueDetail(item)),
                  trailing: item['decide_in'] == 'queue'
                      ? TextButton(
                          onPressed: () => markDone(item),
                          child: const Text('Mark done'),
                        )
                      : null,
                ),
            ],
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}
