import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jentra_platform/jentra_platform.dart';

import '../platform_control/platform_organization_screen.dart'
    show platformOrganizationGatewayProvider;

/// Department labels for manager appointments (candidate
/// 20261202090000_department_branch_scope.sql).
const managerDepartments = {
  'hr': 'Human Resources',
  'sales': 'Sales',
  'procurement': 'Procurement',
  'finance': 'Finance',
  'inventory': 'Inventory',
  'projects': 'Projects',
  'service': 'Service',
};

typedef AppointmentRow = Map<String, Object?>;

List<AppointmentRow> _rows(Object? value) => [
  for (final row in (value as List? ?? const []).whereType<Map>())
    Map<String, Object?>.from(row),
];

/// Appointments of the organization, or null when the signed-in account is
/// not an organization administrator.
final managerAppointmentsProvider = FutureProvider.autoDispose
    .family<List<AppointmentRow>?, String>((ref, tenantId) async {
      final gateway = ref.watch(platformOrganizationGatewayProvider);
      if (gateway == null) return null;
      try {
        return _rows(
          await gateway.rpc<List<dynamic>>(
            'organization_manager_appointments',
            {'p_tenant_id': tenantId},
          ),
        );
      } on PlatformOrganizationFailure catch (error) {
        if (error.code == 'Organization administrator required.') return null;
        rethrow;
      }
    }, retry: (_, _) => null);

String appointmentScope(AppointmentRow appointment) {
  final company = appointment['company_name'] as String?;
  if (company == null) return 'All companies';
  return '$company · ${appointment['branch_name'] as String? ?? 'All branches'}';
}

String appointmentError(Object error) {
  final code = error is PlatformOrganizationFailure ? error.code : '';
  return switch (code) {
    'DUPLICATE_RECORD' || 'APPOINTMENT_EXISTS' => 'This member already manages that department. Change that appointment instead.',
    'APPOINTMENT_ACCESS_CONFLICT' => 'The member has a role that mixes this department with other work. Remove it in Company & access first.',
    'APPOINTMENT_MEMBER_INVALID' =>
      'This member cannot be appointed to that department.',
    'APPOINTMENT_SCOPE_INVALID' => 'Choose an active company and branch.',
    'APPOINTMENT_ROLE_INVALID' => 'Choose a role of this department.',
    'APPOINTMENT_UNCHANGED' => 'Nothing was changed.',
    'APPOINTMENT_VERSION_CONFLICT' ||
    'APPOINTMENT_REVOKED' ||
    'APPOINTMENT_NOT_FOUND' =>
      'This appointment changed. Reload and try again.',
    _ => 'The appointment could not be saved.',
  };
}

/// Managers by department, company, branch and role. A branch manager sees
/// and decides only that branch's work.
class ManagerAppointmentsPanel extends ConsumerWidget {
  const ManagerAppointmentsPanel({required this.tenantId, super.key});

  final String tenantId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gateway = ref.watch(platformOrganizationGatewayProvider);
    final provider = managerAppointmentsProvider(tenantId);
    final state = ref.watch(provider);
    if (gateway == null || (state.hasValue && state.value == null)) {
      return const SizedBox.shrink();
    }
    Future<void> edit([AppointmentRow? appointment]) async {
      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AppointmentDialog(
          gateway: gateway,
          tenantId: tenantId,
          appointment: appointment,
        ),
      );
      if (saved == true && context.mounted) ref.invalidate(provider);
    }

    Future<void> revoke(AppointmentRow appointment) async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Revoke appointment?'),
          content: Text(
            '${appointment['member_name']} loses ${managerDepartments[appointment['department']]} access in ${appointmentScope(appointment)}.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Revoke'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      try {
        await gateway.rpc<Object?>('organization_revoke_appointment', {
          'p_tenant_id': tenantId,
          'p_appointment_id': appointment['id'],
          'p_expected_version': appointment['version'],
        });
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(appointmentError(error))));
        }
      }
      if (context.mounted) ref.invalidate(provider);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Managers', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text(
          'Appoint department managers by company, branch and role. A branch manager sees and decides only that branch\'s work.',
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: state.isLoading ? null : () => edit(),
          icon: const Icon(Icons.manage_accounts_outlined),
          label: const Text('Appoint manager'),
        ),
        const SizedBox(height: 8),
        state.when(
          loading: () => const LinearProgressIndicator(),
          error: (_, _) => const Text('Managers could not be loaded.'),
          data: (appointments) => appointments == null || appointments.isEmpty
              ? const Text('No managers appointed yet.')
              : Column(
                  children: [
                    for (final appointment in appointments)
                      ListTile(
                        leading: Icon(
                          appointment['status'] == 'active'
                              ? Icons.badge_outlined
                              : Icons.block_outlined,
                        ),
                        title: Text(
                          '${appointment['member_name']} · ${managerDepartments[appointment['department']] ?? appointment['department']}',
                        ),
                        subtitle: Text(
                          '${appointment['role_name']} · ${appointmentScope(appointment)}'
                          '${appointment['status'] == 'active' ? '' : ' · Revoked'}',
                        ),
                        trailing: appointment['status'] != 'active'
                            ? null
                            : Wrap(
                                spacing: 4,
                                children: [
                                  IconButton(
                                    tooltip: 'Change appointment',
                                    onPressed: () => edit(appointment),
                                    icon: const Icon(Icons.edit_outlined),
                                  ),
                                  IconButton(
                                    tooltip: 'Revoke appointment',
                                    onPressed: () => revoke(appointment),
                                    icon: const Icon(
                                      Icons.person_remove_outlined,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// Appoints a manager, or changes the role and scope of [appointment].
class AppointmentDialog extends StatefulWidget {
  const AppointmentDialog({
    required this.gateway,
    required this.tenantId,
    this.appointment,
    super.key,
  });

  final PlatformOrganizationGateway gateway;
  final String tenantId;
  final AppointmentRow? appointment;

  @override
  State<AppointmentDialog> createState() => _AppointmentDialogState();
}

class _AppointmentDialogState extends State<AppointmentDialog> {
  // Empty strings stand for the department role, all companies and all branches.
  String? member, department;
  String role = '', company = '', branch = '';
  Map<String, dynamic>? options;
  String? error;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    final appointment = widget.appointment;
    if (appointment != null) {
      member = appointment['membership_id'] as String?;
      department = appointment['department'] as String?;
      role = appointment['role_id'] as String? ?? '';
      company = appointment['legal_entity_id'] as String? ?? '';
      branch = appointment['branch_id'] as String? ?? '';
    }
    widget.gateway
        .rpc<Map<String, dynamic>>('organization_appointment_options', {
          'p_tenant_id': widget.tenantId,
        })
        .then(
          (value) {
            if (mounted) setState(() => options = value);
          },
          onError: (Object _) {
            if (mounted) {
              setState(
                () => error = 'Appointment choices could not be loaded.',
              );
            }
          },
        );
  }

  Future<void> _save() async {
    setState(() {
      saving = true;
      error = null;
    });
    final scope = {
      'p_tenant_id': widget.tenantId,
      'p_role_id': role.isEmpty ? null : role,
      'p_legal_entity_id': company.isEmpty ? null : company,
      'p_branch_id': branch.isEmpty ? null : branch,
    };
    final appointment = widget.appointment;
    try {
      if (appointment == null) {
        await widget.gateway.rpc<Object?>('organization_appoint_manager', {
          ...scope,
          'p_membership_id': member,
          'p_department': department,
        });
      } else {
        await widget.gateway.rpc<Object?>('organization_change_appointment', {
          ...scope,
          'p_appointment_id': appointment['id'],
          'p_expected_version': appointment['version'],
        });
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (failure) {
      if (mounted) {
        setState(() {
          saving = false;
          error = appointmentError(failure);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final changing = widget.appointment != null;
    final members = _rows(options?['members']);
    final roles = [
      for (final row in _rows(options?['roles']))
        if (row['department'] == department) row,
    ];
    final departmentRole = roles
        .where((row) => row['code'] == 'department.$department')
        .firstOrNull?['id'];
    final companies = _rows(options?['companies']);
    // A value no longer offered falls back to the default choice.
    final roleValue = roles.any((row) => row['id'] == role)
        ? role
        : departmentRole as String? ?? '';
    final companyValue = companies.any((row) => row['id'] == company)
        ? company
        : '';
    final branches = _rows(
      companies
          .where((row) => row['id'] == companyValue)
          .firstOrNull?['branches'],
    );
    final branchValue = branches.any((row) => row['id'] == branch)
        ? branch
        : '';
    final allPermissions =
        'all ${managerDepartments[department] ?? ''} permissions';
    final chosenMember = members
        .where((row) => row['membership_id'] == member)
        .firstOrNull;
    final fixedDepartment = changing
        ? department
        : chosenMember?['department'] as String?;
    final ready =
        options != null && member != null && department != null && !saving;
    return AlertDialog(
      title: Text(changing ? 'Change appointment' : 'Appoint manager'),
      content: SizedBox(
        width: 460,
        child: options == null && error == null
            ? const LinearProgressIndicator()
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (changing)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${widget.appointment!['member_name']}'),
                      subtitle: Text(managerDepartments[department] ?? ''),
                    )
                  else ...[
                    DropdownButtonFormField<String>(
                      key: const ValueKey('appointment-member'),
                      initialValue: member,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Member'),
                      items: [
                        for (final row in members)
                          DropdownMenuItem(
                            value: row['membership_id'] as String,
                            child: Text(
                              row['username'] == null
                                  ? '${row['name']}'
                                  : '${row['name']} (${row['username']})',
                            ),
                          ),
                      ],
                      onChanged: (value) => setState(() {
                        member = value;
                        final fixed = members
                            .where((row) => row['membership_id'] == value)
                            .firstOrNull?['department'];
                        if (fixed is String) department = fixed;
                        role = '';
                      }),
                    ),
                    DropdownButtonFormField<String>(
                      key: ValueKey((
                        'appointment-department',
                        fixedDepartment,
                      )),
                      initialValue: department,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Department',
                      ),
                      items: [
                        for (final entry in managerDepartments.entries)
                          DropdownMenuItem(
                            value: entry.key,
                            child: Text(entry.value),
                          ),
                      ],
                      onChanged: fixedDepartment != null
                          ? null
                          : (value) => setState(() {
                              department = value;
                              role = '';
                            }),
                    ),
                  ],
                  DropdownButtonFormField<String>(
                    key: ValueKey(('appointment-role', department)),
                    initialValue: roleValue,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Role'),
                    items: [
                      if (departmentRole == null)
                        DropdownMenuItem(
                          value: '',
                          child: Text('Department manager ($allPermissions)'),
                        ),
                      for (final row in roles)
                        DropdownMenuItem(
                          value: row['id'] as String,
                          child: Text(
                            row['id'] == departmentRole
                                ? '${row['name']} ($allPermissions)'
                                : '${row['name']}',
                          ),
                        ),
                    ],
                    onChanged: (value) => setState(() => role = value ?? ''),
                  ),
                  DropdownButtonFormField<String>(
                    key: const ValueKey('appointment-company'),
                    initialValue: companyValue,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Company'),
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('All companies'),
                      ),
                      for (final row in companies)
                        DropdownMenuItem(
                          value: row['id'] as String,
                          child: Text('${row['name']}'),
                        ),
                    ],
                    onChanged: (value) => setState(() {
                      company = value ?? '';
                      branch = '';
                    }),
                  ),
                  DropdownButtonFormField<String>(
                    key: ValueKey(('appointment-branch', companyValue)),
                    initialValue: branchValue,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Branch'),
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('All branches'),
                      ),
                      for (final row in branches)
                        DropdownMenuItem(
                          value: row['id'] as String,
                          child: Text('${row['name']}'),
                        ),
                    ],
                    onChanged: companyValue.isEmpty
                        ? null
                        : (value) => setState(() => branch = value ?? ''),
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: ready ? _save : null,
          child: Text(changing ? 'Save change' : 'Appoint'),
        ),
      ],
    );
  }
}
