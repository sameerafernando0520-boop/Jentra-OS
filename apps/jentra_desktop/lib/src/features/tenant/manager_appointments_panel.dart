import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jentra_platform/jentra_platform.dart';

import '../platform_control/platform_organization_screen.dart'
    show platformOrganizationGatewayProvider;

/// Department labels shared by manager appointments and assigned work.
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

List<AppointmentRow> _locations(AppointmentRow appointment) {
  final locations = _rows(appointment['locations']);
  if (locations.isNotEmpty) return locations;
  if (appointment['status'] == 'revoked') {
    final before = _rows(appointment['history']).lastOrNull?['before'];
    if (before is Map) {
      final revoked = _rows(before['locations']);
      if (revoked.isNotEmpty) return revoked;
    }
  }
  return [appointment];
}

String appointmentScope(AppointmentRow appointment) =>
    _locations(appointment).map(_locationLabel).join('\n');

String _locationLabel(AppointmentRow appointment) {
  final company = appointment['company_name'] as String?;
  if (appointment['legal_entity_id'] == null && company == null) {
    return 'All companies';
  }
  final branch = appointment['branch_id'] == null
      ? 'All branches'
      : 'Unavailable branch';
  return '${company ?? 'Unavailable company'} · ${appointment['branch_name'] ?? branch}';
}

String appointmentError(Object error) {
  final code = error is PlatformOrganizationFailure ? error.code : '';
  return switch (code) {
    'DUPLICATE_RECORD' || 'APPOINTMENT_EXISTS' => 'This member already manages that department. Change that appointment instead.',
    'APPOINTMENT_ACCESS_CONFLICT' => 'The member has a role that mixes this department with other work. Remove it in Company & access first.',
    'APPOINTMENT_MEMBER_INVALID' =>
      'This member cannot be appointed to that department.',
    'STAFF_ROLE_SCOPE_DENIED' => 'Managed HR logins use their approved companies. Choose a department account for individual branches.',
    'APPOINTMENT_SCOPE_INVALID' => 'Choose an active company and branch.',
    'APPOINTMENT_SCOPE_OVERLAP' =>
      'Remove duplicate locations or overlapping access.',
    'APPOINTMENT_MULTIPLE_LOCATIONS' =>
      'Reload to review every location before saving.',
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
      await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AppointmentDialog(
          gateway: gateway,
          tenantId: tenantId,
          appointment: appointment,
        ),
      );
      if (context.mounted) ref.invalidate(provider);
    }

    Future<void> revoke(AppointmentRow appointment) async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Revoke appointment?'),
          scrollable: true,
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
        final multiple = _locations(appointment).length > 1;
        await gateway.rpc<Object?>(
          multiple
              ? 'organization_save_manager_locations'
              : 'organization_revoke_appointment',
          {
            'p_tenant_id': tenantId,
            'p_appointment_id': appointment['id'],
            'p_expected_version': appointment['version'],
            if (multiple) ...{
              'p_membership_id': appointment['membership_id'],
              'p_department': appointment['department'],
              'p_revoke': true,
              'p_locations': <Object?>[],
            },
          },
        );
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
          'Give a manager one department role across selected companies and branches. Change an appointment to remove a single location.',
        ),
        const Text(
          'Managed HR logins have company-wide access and cannot be assigned here. Use a department account for branch-only work.',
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
          error: (_, _) => TextButton.icon(
            onPressed: () => ref.invalidate(provider),
            icon: const Icon(Icons.refresh),
            label: const Text('Retry loading managers'),
          ),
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

// Null means unselected. An empty string is an explicit "All" choice.
class _LocationChoice {
  _LocationChoice();

  _LocationChoice.existing(AppointmentRow row)
    : company = row['legal_entity_id'] as String? ?? '',
      branch = row['branch_id'] as String? ?? '';

  String? company, branch;

  bool isValid(List<AppointmentRow> companies) {
    if (company == null || branch == null) return false;
    if (company == '') return branch == '';
    final match = companies.where((row) => row['id'] == company).firstOrNull;
    return match != null &&
        (branch == '' ||
            _rows(match['branches']).any((row) => row['id'] == branch));
  }

  bool overlaps(_LocationChoice other) =>
      company == '' ||
      other.company == '' ||
      company != null &&
          company == other.company &&
          (branch == '' ||
              other.branch == '' ||
              branch != null && branch == other.branch);

  AppointmentRow toJson() => {
    'legal_entity_id': company == '' ? null : company,
    'branch_id': branch == '' ? null : branch,
  };
}

class _AppointmentDialogState extends State<AppointmentDialog> {
  String? member, department;
  String role = '';
  final locations = <_LocationChoice>[];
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
      locations.addAll(_locations(appointment).map(_LocationChoice.existing));
    } else {
      locations.add(_LocationChoice());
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
    final multiple =
        locations.length > 1 ||
        (widget.appointment != null &&
            _locations(widget.appointment!).length > 1);
    final scope = {
      'p_tenant_id': widget.tenantId,
      'p_role_id': role.isEmpty ? null : role,
      if (multiple)
        'p_locations': [for (final location in locations) location.toJson()]
      else ...{
        'p_legal_entity_id': locations.single.toJson()['legal_entity_id'],
        'p_branch_id': locations.single.toJson()['branch_id'],
      },
    };
    final appointment = widget.appointment;
    try {
      final command = multiple
          ? 'organization_save_manager_locations'
          : appointment == null
          ? 'organization_appoint_manager'
          : 'organization_change_appointment';
      await widget.gateway.rpc<Object?>(command, {
        ...scope,
        if (multiple || appointment == null) ...{
          'p_membership_id': member,
          'p_department': department,
        },
        if (appointment != null) ...{
          'p_appointment_id': appointment['id'],
          'p_expected_version': appointment['version'],
        },
      });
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

  Widget _locationFields(int index, List<AppointmentRow> companies) {
    final location = locations[index];
    final selected = companies
        .where((row) => row['id'] == location.company)
        .firstOrNull;
    final branches = _rows(selected?['branches']);
    final company = selected == null && location.company != ''
        ? null
        : location.company;
    final branch =
        branches.any((row) => row['id'] == location.branch) ||
            location.branch == ''
        ? location.branch
        : null;
    final unavailable =
        location.company != company || location.branch != branch;
    return Column(
      key: ObjectKey(location),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (locations.length > 1)
          Row(
            children: [
              Expanded(
                child: Text(
                  'Location ${index + 1}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              IconButton(
                tooltip: 'Remove location ${index + 1}',
                onPressed: saving
                    ? null
                    : () => setState(() => locations.removeAt(index)),
                icon: const Icon(Icons.remove_circle_outline),
              ),
            ],
          ),
        DropdownButtonFormField<String>(
          key: ValueKey(
            index == 0 ? 'appointment-company' : 'appointment-company-$index',
          ),
          initialValue: company,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Company'),
          items: [
            if (locations.length == 1 || company == '')
              const DropdownMenuItem(value: '', child: Text('All companies')),
            for (final row in companies)
              DropdownMenuItem(
                value: row['id'] as String,
                child: Text('${row['name']}'),
              ),
          ],
          onChanged: saving
              ? null
              : (value) => setState(() {
                  if (location.company != value) {
                    location.company = value;
                    location.branch = value == '' ? '' : null;
                  }
                }),
        ),
        if (company != null && company.isNotEmpty)
          DropdownButtonFormField<String>(
            key: ValueKey((
              index == 0 ? 'appointment-branch' : 'appointment-branch-$index',
              company,
            )),
            initialValue: branch,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Branch'),
            items: [
              const DropdownMenuItem(value: '', child: Text('All branches')),
              for (final row in branches)
                DropdownMenuItem(
                  value: row['id'] as String,
                  child: Text('${row['name']}'),
                ),
            ],
            onChanged: saving
                ? null
                : (value) => setState(() => location.branch = value),
          ),
        if (unavailable)
          const Text(
            'This location is no longer available. Choose a replacement or remove it.',
          ),
      ],
    );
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
    final roleValue = role.isEmpty
        ? (departmentRole as String? ?? '')
        : roles.any((row) => row['id'] == role)
        ? role
        : null;
    final overlap = locations.indexed.any(
      (entry) => locations.take(entry.$1).any(entry.$2.overlaps),
    );
    final valid =
        !overlap && locations.every((location) => location.isValid(companies));
    final allPermissions =
        'all ${managerDepartments[department] ?? ''} permissions';
    final chosenMember = members
        .where((row) => row['membership_id'] == member)
        .firstOrNull;
    final fixedDepartment = changing
        ? department
        : chosenMember?['department'] as String?;
    final ready =
        options != null &&
        member != null &&
        department != null &&
        roleValue != null &&
        valid &&
        !saving;
    return AlertDialog(
      title: Text(changing ? 'Change appointment' : 'Appoint manager'),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: options == null && error == null
            ? const LinearProgressIndicator()
            : AbsorbPointer(
                absorbing: saving,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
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
                    if (roleValue == null)
                      const Text(
                        'This role is unavailable. Choose a replacement.',
                      ),
                    const SizedBox(height: 12),
                    for (var index = 0; index < locations.length; index++)
                      _locationFields(index, companies),
                    if (overlap)
                      Text(
                        'These locations overlap. Choose different branches or remove a location.',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    if (locations.first.company == '')
                      const Text(
                        'This role will apply to every company and branch.',
                      )
                    else
                      TextButton.icon(
                        onPressed: !saving && valid
                            ? () => setState(
                                () => locations.add(_LocationChoice()),
                              )
                            : null,
                        icon: const Icon(Icons.add_location_alt_outlined),
                        label: const Text('Add another location'),
                      ),
                    if (saving) const LinearProgressIndicator(),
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
