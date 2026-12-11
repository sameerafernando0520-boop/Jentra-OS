import 'package:flutter/material.dart';

import 'enrollment_api.dart';
import 'enrollment_controller.dart';

/// Plain-language text for the codes the edge function returns.
String enrollmentMessage(EnrollmentFailure failure) {
  final until = failure.lockedUntil?.toLocal();
  return switch (failure.code) {
    'INVALID_CREDENTIALS' =>
      'That username or password is not right. Check it with your manager.',
    'ENROLLMENT_LOCKED' =>
      until == null
          ? 'Too many wrong attempts. This login is locked for 15 minutes.'
          : 'Too many wrong attempts. Try again after '
                '${until.hour.toString().padLeft(2, '0')}:'
                '${until.minute.toString().padLeft(2, '0')}.',
    'ENROLLMENT_TICKET_INVALID' =>
      'Your department login has expired. Enter it again to send your details.',
    'ENROLLMENT_PHOTO_REQUIRED' => 'Add a photo of yourself.',
    'ENROLLMENT_PHOTO_INVALID' =>
      'This photo cannot be used. Choose a clear JPG or PNG photo.',
    'ENROLLMENT_FIELDS_INVALID' =>
      'Check your name (up to 80 characters), employee number (letters and '
          'digits) and mobile number (7 to 15 digits).',
    'ENROLLMENT_BRANCH_INVALID' => 'Choose your branch again.',
    'ENROLLMENT_DEVICE_APPROVED' =>
      'This phone is already approved. Ask your manager to remove it first.',
    'ENROLLMENT_REQUEST_NOT_FOUND' =>
      'Your last request could not be read. Enter the department login and '
          'send your details again.',
    'ENROLLMENT_SIGN_IN_UNAVAILABLE' =>
      'This phone cannot open the app right now. Ask your manager to check '
          'your approval.',
    'ENROLLMENT_SIGN_IN_LIMITED' =>
      'Too many sign-in attempts. Wait two minutes.',
    'ENROLLMENT_UPLOAD_FAILED' || 'NETWORK_UNAVAILABLE' =>
      'Your details were not sent. Check your connection and try again; '
          'your request will not be duplicated.',
    'DEVICE_KEY_UNAVAILABLE' || 'DEVICE_KEY_FAILED' =>
      'This phone could not create its secure key. Restart the app and try again.',
    'WORKSPACE_UNAVAILABLE' =>
      'This phone is approved, but your workspace could not open. Ask your '
          'manager to check your assignment.',
    'PHOTO_TOO_LARGE' => 'Choose a photo smaller than 8 MB.',
    'PHOTO_PICKER_FAILED' => 'The photo could not be read. Choose another one.',
    _ => 'Enrollment is not available right now. Try again later.',
  };
}

/// Shared department login → details → own request status → sign-in.
class MobileEnrollmentScreen extends StatelessWidget {
  const MobileEnrollmentScreen({
    required this.controller,
    required this.appName,
    required this.departmentLabel,
    this.employeeNumberLabel = 'Employee number (optional)',
    super.key,
  });
  final EnrollmentController controller;
  final String appName;

  /// "HR" in Jentra Employee, "Sales" in Jentra Sales.
  final String departmentLabel;
  final String employeeNumberLabel;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => Scaffold(
      appBar: AppBar(title: Text(appName)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                ...switch (controller.stage) {
                  EnrollmentStage.login => [_Login(this)],
                  EnrollmentStage.form => [_Details(this)],
                  EnrollmentStage.status => _status(context),
                  EnrollmentStage.working || EnrollmentStage.signedIn => [
                    if (controller.failure == null)
                      const Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else ...[
                      _Failure(controller.failure!),
                      FilledButton(
                        onPressed: controller.busy ? null : controller.start,
                        child: const Text('Try again'),
                      ),
                    ],
                  ],
                },
              ],
            ),
          ),
        ),
      ),
    ),
  );

  List<Widget> _status(BuildContext context) {
    final s = controller.status;
    final theme = Theme.of(context);
    final (title, body) = switch (s?.status) {
      'approved' when s!.signInReady => (
        'Approved',
        'Your manager approved this phone. You can open $appName.',
      ),
      'approved' => (
        'Approved',
        'Your manager approved this phone. Access is still being set up; '
            'check again shortly.',
      ),
      'returned' => (
        'Changes needed',
        'Your manager asked you to correct your details.',
      ),
      'rejected' => (
        'Not approved',
        'Your manager did not approve this request.',
      ),
      _ => (
        'Waiting for approval',
        'Your $departmentLabel manager will check your name, photo and this phone.',
      ),
    };
    return [
      Text(
        title,
        key: const Key('enrollment.status.title'),
        style: theme.textTheme.headlineSmall,
      ),
      const SizedBox(height: 8),
      Text(body),
      if (s != null) ...[
        const SizedBox(height: 16),
        Text('Name: ${s.displayName}'),
        if (s.branchName != null) Text('Branch: ${s.branchName}'),
        if (s.note != null && s.note!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text('Note from your manager: ${s.note}'),
            ),
          ),
        ],
      ],
      if (controller.failure != null) _Failure(controller.failure!),
      const SizedBox(height: 20),
      if (s?.status == 'approved' && s!.signInReady)
        FilledButton(
          key: const Key('enrollment.signIn'),
          onPressed: controller.busy ? null : controller.signIn,
          child: Text('Open $appName'),
        ),
      if (s?.status == 'returned')
        FilledButton(
          key: const Key('enrollment.resubmit'),
          onPressed: controller.busy ? null : controller.resubmit,
          child: const Text('Correct and send again'),
        ),
      if (s?.status == 'rejected')
        FilledButton(
          key: const Key('enrollment.startOver'),
          onPressed: controller.busy ? null : controller.startOver,
          child: const Text('Start a new request'),
        ),
      const SizedBox(height: 8),
      OutlinedButton(
        key: const Key('enrollment.refresh'),
        onPressed: controller.busy ? null : controller.refresh,
        child: const Text('Check again'),
      ),
    ];
  }
}

class _Failure extends StatelessWidget {
  const _Failure(this.failure);
  final EnrollmentFailure failure;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Text(
      enrollmentMessage(failure),
      key: const Key('enrollment.failure'),
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
}

class _Login extends StatefulWidget {
  const _Login(this.screen);
  final MobileEnrollmentScreen screen;
  @override
  State<_Login> createState() => _LoginState();
}

class _LoginState extends State<_Login> {
  final _username = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  void _send() {
    if (_username.text.trim().isEmpty || _password.text.isEmpty) return;
    widget.screen.controller.verify(_username.text, _password.text);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.screen.controller;
    final dept = widget.screen.departmentLabel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Set up this phone',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        Text(
          'Enter the $dept login your manager gave you. It only lets this phone '
          'send your details for approval.',
        ),
        if (c.revoked) ...[
          const SizedBox(height: 12),
          const Text(
            'Access for this phone was removed. Enter the department login to '
            'send a new request.',
            key: Key('enrollment.revoked'),
          ),
        ],
        if (c.hasUnsentSubmission) ...[
          const SizedBox(height: 12),
          const Text(
            'Your last request was not confirmed. Enter the login to send it again.',
          ),
        ],
        const SizedBox(height: 16),
        TextField(
          key: const Key('enrollment.username'),
          controller: _username,
          autocorrect: false,
          decoration: InputDecoration(labelText: '$dept username'),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('enrollment.password'),
          controller: _password,
          obscureText: true,
          decoration: InputDecoration(labelText: '$dept password'),
          onSubmitted: (_) => _send(),
        ),
        if (c.failure != null) _Failure(c.failure!),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('enrollment.continue'),
          onPressed: c.busy ? null : _send,
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

class _Details extends StatefulWidget {
  const _Details(this.screen);
  final MobileEnrollmentScreen screen;
  @override
  State<_Details> createState() => _DetailsState();
}

class _DetailsState extends State<_Details> {
  late final _name = TextEditingController(
    text: widget.screen.controller.draftName ?? '',
  );
  final _employeeNumber = TextEditingController();
  final _mobile = TextEditingController();
  String? _branch;

  @override
  void initState() {
    super.initState();
    final branches = widget.screen.controller.ticket?.branches ?? const [];
    if (branches.length == 1) _branch = branches.single.id;
  }

  @override
  void dispose() {
    _name.dispose();
    _employeeNumber.dispose();
    _mobile.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.screen.controller;
    final ticket = c.ticket;
    final ready =
        _name.text.trim().isNotEmpty && _branch != null && c.photo != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Your details', style: Theme.of(context).textTheme.headlineSmall),
        if (ticket != null && ticket.organization.isNotEmpty)
          Text(ticket.organization),
        const SizedBox(height: 12),
        Card(
          key: const Key('enrollment.purposeNotice'),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(ticket?.purposeNotice ?? ''),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('enrollment.displayName'),
          controller: _name,
          maxLength: 80,
          decoration: const InputDecoration(labelText: 'Your name'),
          onChanged: (_) => setState(() {}),
        ),
        DropdownButtonFormField<String>(
          key: const Key('enrollment.branch'),
          initialValue: _branch,
          decoration: const InputDecoration(labelText: 'Branch'),
          items: [
            for (final b in ticket?.branches ?? const <EnrollmentBranch>[])
              DropdownMenuItem(
                value: b.id,
                child: Text(
                  b.companyName.isEmpty
                      ? b.name
                      : '${b.name} · ${b.companyName}',
                ),
              ),
          ],
          onChanged: (value) => setState(() => _branch = value),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('enrollment.employeeNumber'),
          controller: _employeeNumber,
          decoration: InputDecoration(
            labelText: widget.screen.employeeNumberLabel,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('enrollment.mobile'),
          controller: _mobile,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'Mobile number (optional)',
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            if (c.photo != null)
              ClipOval(
                child: Image.memory(
                  c.photo!,
                  width: 64,
                  height: 64,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) =>
                      const Icon(Icons.person_outline, size: 64),
                ),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('enrollment.photo'),
                onPressed: c.busy ? null : c.choosePhoto,
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(
                  c.photo == null ? 'Add a photo of you' : 'Change photo',
                ),
              ),
            ),
          ],
        ),
        if (c.failure != null) _Failure(c.failure!),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('enrollment.submit'),
          onPressed: c.busy || !ready
              ? null
              : () => c.submit(
                  displayName: _name.text,
                  branchId: _branch!,
                  employeeNumber: _employeeNumber.text,
                  mobileNumber: _mobile.text,
                ),
          child: Text(
            c.busy
                ? 'Sending…'
                : c.hasUnsentSubmission
                ? 'Send again'
                : 'Send for approval',
          ),
        ),
      ],
    );
  }
}
