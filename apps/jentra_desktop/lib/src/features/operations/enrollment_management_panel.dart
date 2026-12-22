import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:jentra_design_system/jentra_design_system.dart';
import 'package:jentra_domain/jentra_domain.dart';
import 'package:jentra_platform/jentra_platform.dart' show MfaAssurance;

import '../../app_providers.dart';
import 'enrollment_management.dart';

export 'enrollment_management.dart';

part 'enrollment_review.dart';

const _apps = {'employee': 'Employee', 'sales': 'Sales'};
typedef _Access = ({
  TenantContext scope,
  int revision,
  String app,
  bool review,
  bool manage,
  EnrollmentManagement gateway,
});

final _access = Provider.autoDispose.family<_Access?, String>((ref, app) {
  final gateway = ref.watch(enrollmentManagementProvider);
  final scope = ref.watch(activeTenantContextProvider);
  final caps = ref.watch(businessCapabilitiesProvider);
  final revision = ref.watch(authSessionRevisionProvider);
  final connection = ref.watch(connectivityStateProvider);
  if (!_apps.containsKey(app) ||
      gateway == null ||
      scope == null ||
      caps.isLoading ||
      caps.hasError ||
      revision.isLoading ||
      revision.hasError ||
      connection.isLoading ||
      connection.hasError ||
      connection.value != ConnectivityState.online ||
      ref.watch(sessionAssuranceProvider) != MfaAssurance.aal2) {
    return null;
  }
  final prefix = app == 'employee'
      ? 'people.enrollment'
      : 'sales.field.enrollment';
  final review =
      scope.hasOperationalScope && caps.requireValue.contains('$prefix.review');
  final manage = caps.requireValue.contains('$prefix.manage');
  if (!review && !manage) return null;
  return (
    scope: scope,
    revision: revision.requireValue,
    app: app,
    review: review,
    manage: manage,
    gateway: gateway,
  );
});

final _login = FutureProvider.autoDispose.family<EnrollmentData?, _Access>(
  (ref, a) => a.gateway.loginStatus(a.scope.tenantId, a.app),
  retry: (_, _) => null,
);

String _when(Object? value) {
  final time = DateTime.tryParse('$value');
  return time == null
      ? '—'
      : DateFormat('d MMM y, HH:mm').format(time.toLocal());
}

class EnrollmentManagementPanel extends ConsumerWidget {
  const EnrollmentManagementPanel({required this.tenantId, super.key});
  final String tenantId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final apps = [
      for (final app in _apps.keys)
        if (ref.watch(_access(app)) case final a?
            when a.scope.tenantId == tenantId)
          a,
    ];
    if (apps.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: JentraPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const JentraSectionHeader(
              title: 'Phone access',
              description: 'Review phones at this branch. Shared logins start requests across the organization.',
            ),
            for (final a in apps) ...[
              const Divider(height: 24),
              Text(
                'Jentra ${_apps[a.app]}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (a.review)
                    OutlinedButton.icon(
                      onPressed: () => showEnrollmentReview(
                        context,
                        tenantId: tenantId,
                        app: a.app,
                      ),
                      icon: const Icon(Icons.phonelink_lock),
                      label: Text('Review ${_apps[a.app]} phones'),
                    ),
                  if (a.manage)
                    ref
                        .watch(_login(a))
                        .when(
                          skipLoadingOnRefresh: false,
                          loading: () => const Text('Checking login…'),
                          error: (_, _) => TextButton(
                            onPressed: () => ref.invalidate(_login(a)),
                            child: const Text('Retry login status'),
                          ),
                          data: (login) => login == null
                              ? const SizedBox.shrink()
                              : TextButton.icon(
                                  icon: const Icon(Icons.key),
                                  onPressed: () async {
                                    final changed = await _open(
                                      context,
                                      a,
                                      () => _LoginEditor(a, login),
                                    );
                                    if (changed && context.mounted) {
                                      ref.invalidate(_login(a));
                                    }
                                  },
                                  label: Text(
                                    login['configured'] == true
                                        ? 'Rotate login · ${login['username']}'
                                        : 'Set up ${_apps[a.app]} login',
                                  ),
                                ),
                        ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<void> showEnrollmentReview(
  BuildContext context, {
  required String tenantId,
  required String app,
  String? requestId,
}) async {
  final access = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(_access(app));
  if (access == null || !access.review || access.scope.tenantId != tenantId) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Connect, verify your account and select an assigned branch to review phones.',
        ),
      ),
    );
    return;
  }
  await _open(context, access, () => _Queue(access, requestId));
}

// Dialog routes can outlive the dashboard. Remove their entire state (including
// any signed image and password fields) as soon as the authority changes.
Future<bool> _open(
  BuildContext context,
  _Access access,
  Widget Function() body,
) async {
  var ended = false;
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => Consumer(
          builder: (context, ref, _) {
            if (ref.watch(_access(access.app)) != access) ended = true;
            if (ended) {
              // The queue is still mounted beneath a review. Clear its data
              // immediately and show a single notice on the active route.
              if (ModalRoute.isCurrentOf(context) == false) {
                return const SizedBox.shrink();
              }
              return AlertDialog(
                title: const Text('Workspace changed'),
                content: const Text(
                  'Reopen phone access from the current workspace.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                ],
              );
            }
            return body();
          },
        ),
      ) ??
      false;
}

class _LoginEditor extends StatefulWidget {
  const _LoginEditor(this.access, this.login);
  final _Access access;
  final EnrollmentData login;
  @override
  State<_LoginEditor> createState() => _LoginEditorState();
}

class _LoginEditorState extends State<_LoginEditor> {
  late final username = TextEditingController(
    text: widget.login['username'] as String?,
  );
  final password = TextEditingController();
  final confirmation = TextEditingController();
  String? error;
  bool saving = false;

  @override
  void dispose() {
    username.dispose();
    password.dispose();
    confirmation.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    final user = username.text.trim().toLowerCase(), secret = password.text;
    if (!RegExp(r'^[a-z0-9][a-z0-9._-]{3,47}$').hasMatch(user)) {
      setState(
        () => error = 'Use 4–48 letters, numbers, dots, hyphens or underscores. Start with a letter or number.',
      );
    } else if (secret.runes.length < 10 ||
        utf8.encode(secret).length > 72 ||
        secret.toLowerCase().contains(user) ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(secret)) {
      setState(
        () => error = 'Use at least 10 characters, up to 72 bytes. Leave out the username and control characters.',
      );
    } else if (secret != confirmation.text) {
      setState(() => error = 'The passwords do not match.');
    } else {
      setState(() {
        saving = true;
        error = null;
      });
      final a = widget.access;
      try {
        await a.gateway.setLogin(a.scope.tenantId, a.app, user, secret);
        if (mounted) Navigator.pop(context, true);
      } on Object catch (e) {
        if (mounted) {
          setState(() {
            error = enrollmentStaffError(e);
            saving = false;
          });
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final login = widget.login;
    final rotate = login['configured'] == true;
    return PopScope(
      canPop: !saving,
      child: AlertDialog(
        scrollable: true,
        title: Text('${_apps[widget.access.app]} enrollment login'),
        content: SizedBox(
          width: 460,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Only share this login with staff setting up a phone. It works across all companies and branches in this organization.',
              ),
              if (rotate) ...[
                Text('Last changed ${_when(login['rotated_at'])}'),
                if (login['locked_until'] != null)
                  Text('Locked until ${_when(login['locked_until'])}'),
                const Text(
                  'Rotating closes unfinished login attempts. Approved phones keep their access.',
                ),
              ],
              const SizedBox(height: 16),
              TextField(
                controller: username,
                enabled: !saving,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'Shared username'),
              ),
              for (final field in [password, confirmation])
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: TextField(
                    controller: field,
                    enabled: !saving,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: field == password
                          ? 'New password'
                          : 'Confirm password',
                    ),
                  ),
                ),
              if (error != null) _ErrorText(error!),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: saving ? null : save,
            child: Text(rotate ? 'Rotate login' : 'Create login'),
          ),
        ],
      ),
    );
  }
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.message);
  final String message;
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        message,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    ),
  );
}
