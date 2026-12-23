import 'package:flutter/material.dart';

import 'enrollment_api.dart';
import 'enrollment_controller.dart';

part 'enrollment_strings.dart';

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
class MobileEnrollmentScreen extends StatefulWidget {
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
  State<MobileEnrollmentScreen> createState() => _EnrollmentState();
}

class _EnrollmentState extends State<MobileEnrollmentScreen> {
  Locale? locale;
  EnrollmentController get controller => widget.controller;
  String get appName => widget.appName;
  String get departmentLabel => widget.departmentLabel;

  @override
  Widget build(BuildContext context) => Localizations.override(
    context: context,
    locale: locale,
    child: ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: Text(appName),
          actions: [
            PopupMenuButton<String>(
              icon: const Icon(Icons.language),
              tooltip: _tr(context, 'Language', 'භාෂාව', 'மொழி'),
              initialValue: Localizations.localeOf(context).languageCode,
              onSelected: (value) => setState(() => locale = Locale(value)),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'en', child: Text('English')),
                PopupMenuItem(value: 'si', child: Text('සිංහල')),
                PopupMenuItem(value: 'ta', child: Text('தமிழ்')),
              ],
            ),
          ],
        ),
        bottomNavigationBar: controller.busy
            ? const LinearProgressIndicator()
            : null,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  ...switch (controller.stage) {
                    EnrollmentStage.login => [_Login(widget)],
                    EnrollmentStage.form => [_Details(widget)],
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
                          child: Text(
                            _tr(
                              context,
                              'Try again',
                              'නැවත උත්සාහ කරන්න',
                              'மீண்டும் முயலவும்',
                            ),
                          ),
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
    ),
  );

  List<Widget> _status(BuildContext context) {
    final s = controller.status;
    final theme = Theme.of(context);
    final (title, body) = switch (s?.status) {
      'approved' when s!.signInReady => (
        _tr(context, 'Approved', 'අනුමතයි', 'அங்கீகரிக்கப்பட்டது'),
        _tr(
          context,
          'Your manager approved this phone. You can open $appName.',
          'මෙම දුරකථනය අනුමත කර ඇත. දැන් $appName විවෘත කරන්න.',
          'இந்தத் தொலைபேசிக்கு அனுமதி கிடைத்தது. $appName திறக்கலாம்.',
        ),
      ),
      'approved' => (
        _tr(context, 'Approved', 'අනුමතයි', 'அங்கீகரிக்கப்பட்டது'),
        _tr(
          context,
          'Your manager approved this phone. Access is being set up. Check again shortly.',
          'අනුමතයි. ප්‍රවේශය සකසමින් පවතී. මඳ වේලාවකින් නැවත බලන්න.',
          'அனுமதி கிடைத்தது. அணுகல் தயாராகிறது. சிறிது நேரத்தில் மீண்டும் பார்க்கவும்.',
        ),
      ),
      'returned' => (
        _tr(context, 'Changes needed', 'වෙනස්කම් අවශ්‍යයි', 'திருத்தம் தேவை'),
        _tr(
          context,
          'Your manager asked you to correct your details.',
          'ඔබේ විස්තර නිවැරදි කරන ලෙස කළමනාකරු ඉල්ලා ඇත.',
          'உங்கள் விவரங்களைத் திருத்துமாறு மேலாளர் கேட்டுள்ளார்.',
        ),
      ),
      'rejected' => (
        _tr(context, 'Not approved', 'අනුමත කර නැත', 'அங்கீகரிக்கப்படவில்லை'),
        _tr(
          context,
          'Your manager did not approve this request.',
          'කළමනාකරු මෙම ඉල්ලීම අනුමත කළේ නැත.',
          'மேலாளர் இந்தக் கோரிக்கையை அங்கீகரிக்கவில்லை.',
        ),
      ),
      _ => (
        _tr(
          context,
          'Waiting for approval',
          'අනුමැතිය බලාපොරොත්තුවෙන්',
          'அங்கீகாரத்திற்குக் காத்திருக்கிறது',
        ),
        _tr(
          context,
          'Your $departmentLabel manager will check your name, photo and this phone.',
          'ඔබේ $departmentLabel කළමනාකරු නම, ඡායාරූපය හා දුරකථනය පරීක්ෂා කරනු ඇත.',
          'உங்கள் $departmentLabel மேலாளர் பெயர், படம் மற்றும் தொலைபேசியைச் சரிபார்ப்பார்.',
        ),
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
        Text('${_tr(context, 'Name', 'නම', 'பெயர்')}: ${s.displayName}'),
        if (s.branchName != null)
          Text('${_tr(context, 'Branch', 'ශාඛාව', 'கிளை')}: ${s.branchName}'),
        if (s.note != null && s.note!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                '${_tr(context, 'Note from your manager', 'කළමනාකරුගේ සටහන', 'மேலாளர் குறிப்பு')}: ${s.note}',
              ),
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
          child: Text(
            _tr(
              context,
              'Open $appName',
              '$appName විවෘත කරන්න',
              '$appName திறக்கவும்',
            ),
          ),
        ),
      if (s?.status == 'returned')
        FilledButton(
          key: const Key('enrollment.resubmit'),
          onPressed: controller.busy ? null : controller.resubmit,
          child: Text(
            _tr(
              context,
              'Correct and send again',
              'නිවැරදි කර නැවත යවන්න',
              'திருத்தி மீண்டும் அனுப்பவும்',
            ),
          ),
        ),
      if (s?.status == 'rejected')
        FilledButton(
          key: const Key('enrollment.startOver'),
          onPressed: controller.busy ? null : controller.startOver,
          child: Text(
            _tr(
              context,
              'Start a new request',
              'නව ඉල්ලීමක් අරඹන්න',
              'புதிய கோரிக்கையைத் தொடங்கவும்',
            ),
          ),
        ),
      const SizedBox(height: 8),
      OutlinedButton(
        key: const Key('enrollment.refresh'),
        onPressed: controller.busy ? null : controller.refresh,
        child: Text(
          _tr(context, 'Check again', 'නැවත බලන්න', 'மீண்டும் பார்க்கவும்'),
        ),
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
    child: Semantics(
      liveRegion: true,
      child: Text(
        _failureText(context, failure),
        key: const Key('enrollment.failure'),
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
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
          _tr(
            context,
            'Set up this phone',
            'මෙම දුරකථනය සකසන්න',
            'இந்தத் தொலைபேசியை அமைக்கவும்',
          ),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        Text(
          _tr(
            context,
            'Enter the $dept login your manager gave you. It only lets this phone send your details for approval.',
            'කළමනාකරු ලබා දුන් $dept පිවිසුම භාවිත කරන්න. එමඟින් අනුමැතිය සඳහා ඔබේ විස්තර යැවිය හැක.',
            'மேலாளர் வழங்கிய $dept உள்நுழைவைப் பயன்படுத்தவும். இது உங்கள் விவரங்களை ஒப்புதலுக்கு அனுப்ப மட்டுமே உதவும்.',
          ),
        ),
        if (c.revoked) ...[
          const SizedBox(height: 12),
          Text(
            _tr(
              context,
              'Access for this phone was removed. Enter the department login to send a new request.',
              'මෙම දුරකථනයේ ප්‍රවේශය ඉවත් කර ඇත. නව ඉල්ලීමක් සඳහා නැවත පිවිසෙන්න.',
              'அணுகல் நீக்கப்பட்டது. புதிய கோரிக்கைக்கு மீண்டும் உள்நுழையவும்.',
            ),
            key: const Key('enrollment.revoked'),
          ),
        ],
        if (c.hasUnsentSubmission) ...[
          const SizedBox(height: 12),
          Text(
            _tr(
              context,
              'Your last request was not confirmed. Enter the login to send it again.',
              'පසුගිය ඉල්ලීම තහවුරු වී නැත. නැවත යැවීමට පිවිසෙන්න.',
              'முந்தைய கோரிக்கை உறுதியாகவில்லை. மீண்டும் அனுப்ப உள்நுழையவும்.',
            ),
          ),
        ],
        const SizedBox(height: 16),
        TextField(
          key: const Key('enrollment.username'),
          controller: _username,
          autocorrect: false,
          enabled: !c.busy,
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: _tr(
              context,
              '$dept username',
              '$dept පරිශීලක නාමය',
              '$dept பயனர் பெயர்',
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('enrollment.password'),
          controller: _password,
          obscureText: true,
          enabled: !c.busy,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: _tr(
              context,
              '$dept password',
              '$dept මුරපදය',
              '$dept கடவுச்சொல்',
            ),
          ),
          onSubmitted: (_) => _send(),
        ),
        if (c.failure != null) _Failure(c.failure!),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('enrollment.continue'),
          onPressed:
              c.busy || _username.text.trim().isEmpty || _password.text.isEmpty
              ? null
              : _send,
          child: Text(_tr(context, 'Continue', 'ඉදිරියට', 'தொடரவும்')),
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
        Text(
          _tr(context, 'Your details', 'ඔබේ විස්තර', 'உங்கள் விவரங்கள்'),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        if (ticket != null && ticket.organization.isNotEmpty)
          Text(ticket.organization),
        const SizedBox(height: 12),
        Card(
          key: const Key('enrollment.purposeNotice'),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: _notice(context, ticket?.purposeNotice ?? ''),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('enrollment.displayName'),
          controller: _name,
          maxLength: 80,
          enabled: !c.busy,
          decoration: InputDecoration(
            labelText: _tr(context, 'Your name', 'ඔබේ නම', 'உங்கள் பெயர்'),
          ),
          onChanged: (_) => setState(() {}),
        ),
        DropdownButtonFormField<String>(
          key: const Key('enrollment.branch'),
          initialValue: _branch,
          isExpanded: true,
          itemHeight: null,
          decoration: InputDecoration(
            labelText: _tr(context, 'Branch', 'ශාඛාව', 'கிளை'),
          ),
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
          onChanged: c.busy ? null : (value) => setState(() => _branch = value),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('enrollment.employeeNumber'),
          controller: _employeeNumber,
          decoration: InputDecoration(
            labelText: _tr(
              context,
              widget.screen.employeeNumberLabel,
              'සේවක අංකය (විකල්ප)',
              'பணியாளர் எண் (விருப்பம்)',
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('enrollment.mobile'),
          controller: _mobile,
          keyboardType: TextInputType.phone,
          enabled: !c.busy,
          decoration: InputDecoration(
            labelText: _tr(
              context,
              'Mobile number (optional)',
              'ජංගම අංකය (විකල්ප)',
              'கைபேசி எண் (விருப்பம்)',
            ),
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
                  c.photo == null
                      ? _tr(
                          context,
                          'Add a photo of you',
                          'ඔබේ ඡායාරූපයක් එක් කරන්න',
                          'உங்கள் படத்தைச் சேர்க்கவும்',
                        )
                      : _tr(
                          context,
                          'Change photo',
                          'ඡායාරූපය වෙනස් කරන්න',
                          'படத்தை மாற்றவும்',
                        ),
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
                ? _tr(context, 'Sending…', 'යවමින්…', 'அனுப்புகிறது…')
                : c.hasUnsentSubmission
                ? _tr(
                    context,
                    'Send again',
                    'නැවත යවන්න',
                    'மீண்டும் அனுப்பவும்',
                  )
                : _tr(
                    context,
                    'Send for approval',
                    'අනුමැතිය සඳහා යවන්න',
                    'அங்கீகாரத்திற்கு அனுப்பவும்',
                  ),
          ),
        ),
      ],
    );
  }
}
