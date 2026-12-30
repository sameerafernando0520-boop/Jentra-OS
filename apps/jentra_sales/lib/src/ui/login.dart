import 'package:flutter/material.dart';
import 'package:jentra_design_system/jentra_design_system.dart';
import 'package:jentra_platform/jentra_platform.dart' show isAccountLogin;

import '../sales_controller.dart';
import '../sales_language.dart';
import 'components.dart';

class SalesLogin extends StatefulWidget {
  const SalesLogin(this.controller, {super.key});
  final SalesController controller;
  @override
  State<SalesLogin> createState() => _SalesLoginState();
}

class _SalesLoginState extends State<SalesLogin> with WidgetsBindingObserver {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController(), _password = TextEditingController();
  bool _visible = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _password.clear();
      setState(() => _visible = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    final password = _password.text;
    _password.clear();
    await widget.controller.signIn(_email.text.trim(), password);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: LayoutBuilder(
      builder: (context, box) {
        final textScale = MediaQuery.textScalerOf(context)
            .scale(1)
            .clamp(1.0, double.infinity);
        final wide =
            Localizations.localeOf(context).languageCode == 'en' &&
            box.maxWidth >= 1050 * textScale &&
            box.maxHeight >= 800 * textScale &&
            textScale < 1.5;
        final form = Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: AutofillGroup(
                child: Form(
                  key: _form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      _Welcome(logo: !wide),
                      SalesPanel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _Labelled(
                              label: context.sales('Username or work email'),
                              child: TextFormField(
                                controller: _email,
                                keyboardType: TextInputType.text,
                                autocorrect: false,
                                enableSuggestions: false,
                                textCapitalization: TextCapitalization.none,
                                autofillHints: const [AutofillHints.username],
                                textInputAction: TextInputAction.next,
                                decoration: InputDecoration(
                                  // Short, so that it also fits large text.
                                  hintText: 'company_sales',
                                  hintMaxLines: 2,
                                  prefixIcon: Icon(Icons.alternate_email),
                                ),
                                validator: (value) {
                                  final login = value?.trim() ?? '';
                                  final valid = login.contains('@')
                                      ? RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                                            .hasMatch(login)
                                      : isAccountLogin(login);
                                  return valid
                                      ? null
                                      : context.sales(
                                          'Enter your username or work email.',
                                        );
                                },
                              ),
                            ),
                            const SizedBox(height: 14),
                            _Labelled(
                              label: context.sales('Password'),
                              child: TextFormField(
                                controller: _password,
                                obscureText: !_visible,
                                autofillHints: const [AutofillHints.password],
                                enableSuggestions: false,
                                autocorrect: false,
                                textInputAction: TextInputAction.done,
                                onFieldSubmitted: (_) {
                                  if (!widget.controller.busy) _submit();
                                },
                                decoration: InputDecoration(
                                  prefixIcon: const Icon(Icons.lock_outline),
                                  suffixIcon: IconButton(
                                    tooltip: _visible
                                        ? context.sales('Hide password')
                                        : context.sales('Show password'),
                                    onPressed: () =>
                                        setState(() => _visible = !_visible),
                                    icon: Icon(
                                      _visible
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                    ),
                                  ),
                                ),
                                validator: (v) => v == null || v.isEmpty
                                    ? context.sales('Enter your password.')
                                    : null,
                              ),
                            ),
                            const SizedBox(height: 14),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton(
                                onPressed: widget.controller.busy
                                    ? null
                                    : _submit,
                                child: Text(
                                  widget.controller.busy
                                      ? context.sales('Please wait…')
                                      : context.sales(
                                          'Sign in to your company',
                                        ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (widget.controller.notice != null)
                        SalesNotice(context.sales(widget.controller.notice!)),
                      const SizedBox(height: 8),
                      Text(
                        context.sales('NEW TO JENTRA SALES?'),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      OutlinedButton.icon(
                        onPressed: widget.controller.busy
                            ? null
                            : widget.controller.enterPreview,
                        icon: const Icon(Icons.play_circle_outline, size: 22),
                        label: Text(context.sales('Explore the preview')),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          context.sales(
                            'Try the complete interface with sample data. Preview changes never create real orders.',
                          ),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        return SafeArea(
          child: Row(
            children: [
              if (wide)
                const Expanded(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(12, 12, 0, 12),
                    child: _WelcomePanel(),
                  ),
                ),
              Expanded(child: form),
            ],
          ),
        );
      },
    ),
  );
}

/// What the app is for, on the lime of a next step.
class _Welcome extends StatelessWidget {
  const _Welcome({required this.logo});
  final bool logo;
  @override
  Widget build(BuildContext context) {
    final page = Theme.of(context);
    return JentraBlockTile(
      block: JentraBlock.lime,
      padding: const EdgeInsets.fromLTRB(22, 14, 12, 24),
      child: Builder(
        builder: (context) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (logo)
                    const Expanded(
                      child: JentraBlockLogo(block: JentraBlock.lime, size: 32),
                    ),
                  // The menu opens over the page, so it keeps the page's colours.
                  Theme(
                    data: page,
                    child: const SalesLanguageMenu(
                      color: JentraBlockColors.ink,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 36),
            Text(
              'JENTRA SALES',
              style: Theme.of(context).textTheme.labelLarge
                  ?.copyWith(color: JentraBlockColors.ink, letterSpacing: 1.2),
            ),
            const SizedBox(height: 4),
            JentraBlockHeading(
              context.sales('Your next great\nsale starts here.'),
              style: Theme.of(context).textTheme.headlineLarge
                  ?.copyWith(fontSize: 40, letterSpacing: -1.5),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Text(
                context.sales(
                  'Use your Jentra OS work account. Your company controls access to customers and orders.',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WelcomePanel extends StatelessWidget {
  const _WelcomePanel();
  @override
  Widget build(BuildContext context) => Material(
    color: context.jentraBlocks.fill(JentraBlock.navy),
    borderRadius: BorderRadius.circular(28),
    child: JentraBlockScope(
      block: JentraBlock.navy,
      child: Padding(
        padding: const EdgeInsets.all(48),
        child: Builder(
          builder: (context) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const JentraBlockLogo(block: JentraBlock.navy, size: 40),
              const Spacer(),
              Text(
                'Less admin.\nMore connections.',
                style: Theme.of(context).textTheme.displayLarge
                    ?.copyWith(fontSize: 52, letterSpacing: -2),
              ),
              const SizedBox(height: 20),
              Text(
                'From the first conversation to the final delivery,\nkeep every next step in view.',
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              const SizedBox(height: 40),
              const Column(
                spacing: 20,
                children: [
                  _WelcomeStep(
                    JentraBlock.lime,
                    Icons.people_outline,
                    'Know your customers',
                    'Your assigned portfolio, always in focus.',
                  ),
                  _WelcomeStep(
                    JentraBlock.blue,
                    Icons.receipt_long_outlined,
                    'Build better orders',
                    'Clear prices, careful review, fewer loose ends.',
                  ),
                  _WelcomeStep(
                    JentraBlock.teal,
                    Icons.local_shipping_outlined,
                    'Follow through',
                    'Customer response, company review and delivery.',
                  ),
                ],
              ),
              const Spacer(),
            ],
          ),
        ),
      ),
    ),
  );
}

class _WelcomeStep extends StatelessWidget {
  const _WelcomeStep(this.block, this.icon, this.title, this.description);
  final JentraBlock block;
  final IconData icon;
  final String title, description;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: context.jentraBlocks.fill(block),
          borderRadius: BorderRadius.circular(17),
        ),
        child: Icon(icon, color: JentraBlockColors.on(block), size: 26),
      ),
      const SizedBox(width: 16),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            Text(description, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    ],
  );
}

/// A box with its label above it, where the label can wrap. A label inside the
/// box has one line only, so large text would have to shrink or be cut off.
class _Labelled extends StatelessWidget {
  const _Labelled({required this.label, required this.child});
  final String label;
  final Widget child;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // Screen readers get the label with the box instead.
      ExcludeSemantics(
        child: Text(
          label,
          style: Theme.of(context).inputDecorationTheme.labelStyle,
        ),
      ),
      const SizedBox(height: 6),
      Semantics(label: label, child: child),
    ],
  );
}
