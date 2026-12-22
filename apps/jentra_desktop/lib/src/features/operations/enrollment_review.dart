part of 'enrollment_management_panel.dart';

const _states = {
  'pending': 'Pending',
  'approved': 'Approved',
  'returned': 'Returned',
  'rejected': 'Rejected',
  'revoked': 'Revoked',
};
const _reasons = {
  'phone_change': 'New phone',
  'branch_change': 'Branch change',
  'exit': 'Staff departure',
  'rejection': 'Incorrect approval',
  'other': 'Other',
};
const _actions = {
  'approve': 'Approve',
  'return': 'Return for changes',
  'reject': 'Reject',
  'revoke': 'Revoke access',
};

class _Queue extends StatefulWidget {
  const _Queue(this.access, this.requestId);
  final _Access access;
  final String? requestId;

  @override
  State<_Queue> createState() => _QueueState();
}

class _QueueState extends State<_Queue> {
  String status = 'pending';
  final cursors = <EnrollmentData>[];
  late Future<List<EnrollmentData>> page = fetch();

  Future<List<EnrollmentData>> fetch() {
    final a = widget.access;
    return a.gateway.requests(
      tenantId: a.scope.tenantId,
      app: a.app,
      entityId: a.scope.legalEntityId!,
      branchId: a.scope.branchId!,
      status: status,
      requestId: widget.requestId,
      after: cursors.lastOrNull,
    );
  }

  void refresh({String? state, EnrollmentData? next, bool back = false}) {
    setState(() {
      if (state != null) {
        status = state;
        cursors.clear();
      }
      if (next != null) cursors.add(next);
      if (back) cursors.removeLast();
      page = fetch();
    });
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.access;
    return AlertDialog(
      scrollable: true,
      title: Text('${_apps[a.app]} phones'),
      content: SizedBox(
        width: 580,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.requestId == null)
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final item in _states.entries)
                    ChoiceChip(
                      label: Text(item.value),
                      selected: item.key == status,
                      onSelected: (_) => refresh(state: item.key),
                    ),
                ],
              ),
            FutureBuilder<List<EnrollmentData>>(
              future: page,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const LinearProgressIndicator();
                }
                if (snapshot.hasError) {
                  return _ErrorText(enrollmentStaffError(snapshot.error!));
                }
                final data = snapshot.requireData;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (data.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Text(
                          widget.requestId == null
                              ? 'No ${_states[status]!.toLowerCase()} phones here.'
                              : 'This request is no longer pending at the selected branch.',
                        ),
                      ),
                    for (final row in data.take(25))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(row['display_name'] as String),
                        subtitle: Text(
                          [
                            row['branch_name'],
                            row['employee_name'],
                            _when(row['submitted_at']),
                          ].nonNulls.join(' · '),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          final changed = await _open(
                            context,
                            a,
                            () => _Review(a, row),
                          );
                          if (!mounted || !changed) return;
                          if (widget.requestId != null) {
                            if (context.mounted) Navigator.pop(context, true);
                          } else {
                            refresh(state: status);
                          }
                        },
                      ),
                    Wrap(
                      spacing: 8,
                      children: [
                        if (cursors.isNotEmpty)
                          OutlinedButton(
                            onPressed: () => refresh(back: true),
                            child: const Text('Previous'),
                          ),
                        if (data.length > 25)
                          OutlinedButton(
                            onPressed: () => refresh(next: data[24]),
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
      actions: [
        TextButton(
          onPressed: () => refresh(state: status),
          child: const Text('Refresh'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _Review extends StatefulWidget {
  const _Review(this.access, this.row);
  final _Access access;
  final EnrollmentData row;

  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  late final row = widget.row;
  late final search = TextEditingController(
    text: row['employee_number'] as String? ?? row['display_name'] as String,
  );
  final note = TextEditingController();
  String? error, decision, reason;
  EnrollmentData? person;
  List<EnrollmentData>? matches;
  bool busy = false;
  NetworkImage? image;
  Timer? expiry;

  void clearImage() {
    expiry?.cancel();
    final previous = image;
    image = null;
    if (previous != null) unawaited(previous.evict());
  }

  @override
  void dispose() {
    clearImage();
    note.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } on Object catch (e) {
      if (mounted) setState(() => error = enrollmentStaffError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> photo() => run(() async {
    if (image != null) {
      setState(clearImage);
      return;
    }
    final uri = await widget.access.gateway.photo(row['request_id'] as String);
    if (!mounted) return;
    setState(() => image = NetworkImage(uri.toString()));
    expiry = Timer(const Duration(minutes: 1), () {
      if (mounted) setState(clearImage);
    });
  });

  Future<void> findPerson() => run(() async {
    if (search.text.trim().isEmpty) {
      error = 'Enter an employee code or name.';
      return;
    }
    final found = await widget.access.gateway.roster(row, search.text.trim());
    if (mounted) {
      setState(() {
        matches = found;
        person = null;
      });
    }
  });

  Future<void> save() => run(() async {
    final action = decision!;
    final text = note.text.trim();
    if ((action == 'return' || action == 'reject') && text.isEmpty) {
      error = 'Explain the decision in a note to the applicant.';
      return;
    }
    await widget.access.gateway.decide(
      row,
      action,
      employeeId: action == 'approve' ? person!['id'] as String : null,
      reason: reason,
      note: text.isEmpty ? null : text,
    );
    if (mounted) Navigator.pop(context, true);
  });

  @override
  Widget build(BuildContext context) {
    final pending = row['status'] == 'pending',
        approved = row['status'] == 'approved';
    final device = row['device_info'] as Map?;
    final canSave = switch (decision) {
      'approve' => person != null,
      'revoke' => reason != null,
      'return' || 'reject' => true,
      _ => false,
    };
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        scrollable: true,
        title: Text('${row['display_name']} · ${_states[row['status']]}'),
        content: SizedBox(
          width: 520,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                [
                  _apps[widget.access.app],
                  row['branch_name'],
                  _when(row['submitted_at']),
                ].nonNulls.join(' · '),
              ),
              Text(
                [
                  device?['model'],
                  device?['os'],
                  device?['app_version'],
                  row['mobile_number'],
                ].nonNulls.join(' · '),
              ),
              if (row['employee_number'] != null)
                Text('Submitted employee number  ${row['employee_number']}'),
              if (row['employee_name'] != null)
                Text('Linked to ${row['employee_name']}'),
              if (row['last_sign_in_at'] != null)
                Text('Last sign-in  ${_when(row['last_sign_in_at'])}'),
              if (row['revoked_reason'] != null)
                Text(
                  '${_reasons[row['revoked_reason']]} · ${_when(row['revoked_at'])}',
                ),
              if (row['review_note'] != null)
                Text('Review note  ${row['review_note']}'),
              if (row['has_photo'] == true) ...[
                OutlinedButton.icon(
                  onPressed: busy ? null : photo,
                  icon: const Icon(Icons.visibility_outlined),
                  label: Text(
                    image == null
                        ? 'View private photo for 1 minute'
                        : 'Hide photo',
                  ),
                ),
                if (image != null)
                  Image(
                    image: image!,
                    height: 180,
                    semanticLabel: 'Enrollment photo',
                    errorBuilder: (_, _, _) => const Text(
                      'Could not display the photo. Hide and reopen to retry.',
                    ),
                  ),
              ],
              if (pending || approved) ...[
                const Divider(height: 24),
                if (pending)
                  const Text(
                    'Check the photo and branch. Return incorrect details to the applicant.',
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final item in _actions.entries.where(
                      (e) => (e.key == 'revoke') == approved,
                    ))
                      ChoiceChip(
                        label: Text(item.value),
                        selected: decision == item.key,
                        onSelected: busy
                            ? null
                            : (_) => setState(() {
                                decision = item.key;
                                error = null;
                              }),
                      ),
                  ],
                ),
                if (decision == 'approve') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: search,
                    enabled: !busy,
                    maxLength: 160,
                    onSubmitted: (_) => findPerson(),
                    onChanged: (_) => setState(() {
                      matches = null;
                      person = null;
                    }),
                    decoration: InputDecoration(
                      labelText: 'Employee code or name',
                      suffixIcon: IconButton(
                        tooltip: 'Search this branch',
                        onPressed: busy ? null : findPerson,
                        icon: const Icon(Icons.search),
                      ),
                    ),
                  ),
                  if (matches?.isEmpty ?? false)
                    const Text('No current employees matched at this branch.'),
                  if (matches?.length == 20)
                    const Text(
                      'First 20 matches. Use the employee code to narrow the list.',
                    ),
                  for (final match in matches ?? const <EnrollmentData>[])
                    ListTile(
                      selected: match == person,
                      title: Text(
                        '${match['display_name']} · ${match['code']}',
                      ),
                      trailing: match == person
                          ? const Icon(Icons.check_circle)
                          : null,
                      onTap: busy ? null : () => setState(() => person = match),
                    ),
                  if (person != null)
                    Text(
                      'Link this phone to ${person!['display_name']} (${person!['code']}) at ${row['branch_name']}.',
                    ),
                  if (widget.access.app == 'sales')
                    const Text(
                      'Assign customers and pricing in Field Sales separately.',
                    ),
                ],
                if (decision == 'revoke') ...[
                  const Text(
                    'This ends active sessions and removes access for this phone. A new request will be required.',
                  ),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Reason'),
                    initialValue: reason,
                    items: [
                      for (final entry in _reasons.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (value) => setState(() => reason = value),
                  ),
                ],
                if (decision != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: TextField(
                      controller: note,
                      maxLength: 500,
                      maxLines: 2,
                      enabled: !busy,
                      decoration: InputDecoration(
                        labelText: decision == 'reject' || decision == 'return'
                            ? 'Note to applicant (required)'
                            : 'Review note (optional)',
                      ),
                    ),
                  ),
              ],
              if (busy) const LinearProgressIndicator(),
              if (error != null) _ErrorText(error!),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          if (decision != null)
            FilledButton(
              onPressed: busy || !canSave ? null : save,
              child: Text('Confirm · ${_actions[decision]}'),
            ),
        ],
      ),
    );
  }
}
