import 'package:flutter/material.dart';
import 'package:jentra_design_system/jentra_design_system.dart';
// ignore: implementation_imports
import 'package:jentra_platform/src/supabase_foundation_gateway.dart';

import '../l10n/employee_strings.dart';
import '../l10n/employee_account_strings.dart';
import 'employee_components.dart';
import 'employee_help_screen.dart';
import 'employee_password_screens.dart';
import 'employee_surfaces.dart';

class EmployeeSignInScreen extends StatefulWidget {
  const EmployeeSignInScreen({
    required this.connected,
    required this.busy,
    required this.onSignIn,
    this.error,
    this.notice,
    this.onGoogle,
    this.onResendConfirmation,
    this.onRequestRecovery,
    this.onResetPassword,
    this.onSettings,
    super.key,
  });

  final bool connected;
  final bool busy;
  final String? error;
  final String? notice;
  final Future<void> Function()? onGoogle;
  final Future<void> Function(String email)? onResendConfirmation;
  final Future<void> Function(String email, String password) onSignIn;
  final Future<void> Function(String login)? onRequestRecovery;
  final Future<void> Function(String login, String code, String password)?
  onResetPassword;
  final VoidCallback? onSettings;

  @override
  State<EmployeeSignInScreen> createState() => _EmployeeSignInScreenState();
}

class _EmployeeSignInScreenState extends State<EmployeeSignInScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _email.dispose();
    _password.clear();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!widget.connected || widget.busy || !_form.currentState!.validate()) {
      return;
    }
    final login = _email.text.trim();
    final password = _password.text;
    FocusScope.of(context).unfocus();
    await widget.onSignIn(login, password);
    if (mounted) _password.clear();
  }

  Future<void> _recover() async {
    _password.clear();
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => EmployeeUsernameRecoveryDialog(
        initialLogin: _email.text,
        onRequest: widget.onRequestRecovery!,
        onReset: widget.onResetPassword!,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = EmployeeStrings.of(context);
    final account = EmployeeAccountStrings(context);
    // On a tablet or a phone on its side, the form stands beside the welcome,
    // so the sign-in button stays in view.
    final wide =
        MediaQuery.sizeOf(context).width >= 720 && !context.jentraLargeText;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: wide ? 960 : 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
              child: Form(
                key: _form,
                child: Flex(
                  direction: wide ? Axis.horizontal : Axis.vertical,
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: wide
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    Expanded(
                      flex: wide ? 1 : 0,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 8,
                        children: [
                          _Welcome(onSettings: widget.onSettings),
                          const _ServiceStrip(),
                        ],
                      ),
                    ),
                    Expanded(
                      flex: wide ? 1 : 0,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!widget.connected && widget.error == null) ...[
                            EmployeeMessage(
                              title: s('connectionNotReady'),
                              message: s('connectionCopy'),
                            ),
                            const SizedBox(height: 8),
                          ],
                          if (widget.notice != null) ...[
                            EmployeeMessage(title: widget.notice!),
                            const SizedBox(height: 8),
                          ],
                          EmployeeSurface(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                JentraBlockField(
                                  label: widget.onRequestRecovery == null
                                      ? s('email')
                                      : account.login,
                                  child: TextFormField(
                                    key: const Key('employee-email'),
                                    controller: _email,
                                    enabled: widget.connected && !widget.busy,
                                    keyboardType:
                                        widget.onRequestRecovery == null
                                        ? TextInputType.emailAddress
                                        : TextInputType.text,
                                    textInputAction: TextInputAction.next,
                                    autofillHints: const [
                                      AutofillHints.username,
                                    ],
                                    autocorrect: false,
                                    textCapitalization: TextCapitalization.none,
                                    decoration: InputDecoration(
                                      prefixIcon: const Icon(
                                        Icons.alternate_email_rounded,
                                        size: 20,
                                      ),
                                    ),
                                    validator: (value) {
                                      if (widget.onRequestRecovery != null) {
                                        return isAccountLogin(value ?? '')
                                            ? null
                                            : account.loginError;
                                      }
                                      return RegExp(
                                            r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                                          ).hasMatch((value ?? '').trim())
                                          ? null
                                          : s('emailError');
                                    },
                                  ),
                                ),
                                const SizedBox(height: 14),
                                JentraBlockField(
                                  label: s('password'),
                                  child: TextFormField(
                                    key: const Key('employee-password'),
                                    controller: _password,
                                    enabled: widget.connected && !widget.busy,
                                    obscureText: _obscure,
                                    enableSuggestions: false,
                                    autocorrect: false,
                                    keyboardType: TextInputType.visiblePassword,
                                    textInputAction: TextInputAction.done,
                                    autofillHints: const [
                                      AutofillHints.password,
                                    ],
                                    onFieldSubmitted: (_) => _submit(),
                                    decoration: InputDecoration(
                                      prefixIcon: const Icon(
                                        Icons.lock_outline_rounded,
                                        size: 20,
                                      ),
                                      suffixIcon: IconButton(
                                        tooltip: s(
                                          _obscure
                                              ? 'showPassword'
                                              : 'hidePassword',
                                        ),
                                        onPressed: widget.busy
                                            ? null
                                            : () => setState(
                                                () => _obscure = !_obscure,
                                              ),
                                        icon: Icon(
                                          _obscure
                                              ? Icons.visibility_outlined
                                              : Icons.visibility_off_outlined,
                                        ),
                                      ),
                                    ),
                                    validator: (value) =>
                                        value == null || value.isEmpty
                                        ? s('passwordError')
                                        : null,
                                  ),
                                ),
                                if (widget.error != null) ...[
                                  const SizedBox(height: 20),
                                  EmployeeMessage(
                                    title: widget.error!,
                                    error: true,
                                    icon: Icons.error_outline,
                                  ),
                                ],
                                const SizedBox(height: 14),
                                SizedBox(
                                  width: double.infinity,
                                  child: FilledButton(
                                    key: const Key('employee-sign-in'),
                                    onPressed: !widget.connected || widget.busy
                                        ? null
                                        : _submit,
                                    child: widget.busy
                                        ? const SizedBox.square(
                                            dimension: 22,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  s('signIn'),
                                                  textAlign: TextAlign.center,
                                                ),
                                              ),
                                              const SizedBox(width: 12),
                                              const Icon(
                                                Icons.arrow_forward_rounded,
                                                size: 20,
                                              ),
                                            ],
                                          ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (widget.onRequestRecovery != null &&
                              widget.onResetPassword != null)
                            TextButton(
                              onPressed: !widget.connected || widget.busy
                                  ? null
                                  : _recover,
                              child: Text(account.resetUsernamePassword),
                            ),
                          if (widget.onGoogle != null) ...[
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                key: const Key('employee-google-sign-in'),
                                onPressed: !widget.connected || widget.busy
                                    ? null
                                    : () async {
                                        _password.clear();
                                        await widget.onGoogle!();
                                      },
                                icon: const Icon(Icons.public),
                                label: Text(
                                  EmployeeAccountStrings(context).google,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          if (widget.onResendConfirmation != null)
                            Center(
                              child: TextButton(
                                key: const Key('employee-resend-confirmation'),
                                onPressed: !widget.connected || widget.busy
                                    ? null
                                    : () async {
                                        _password.clear();
                                        await widget.onResendConfirmation!(
                                          _email.text,
                                        );
                                      },
                                child: Text(
                                  EmployeeAccountStrings(context).resend,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                          Center(
                            child: TextButton(
                              key: const Key('employee-account-help'),
                              onPressed: widget.busy
                                  ? null
                                  : () => Navigator.push(
                                      context,
                                      MaterialPageRoute<void>(
                                        builder: (_) =>
                                            const EmployeeHelpScreen(),
                                      ),
                                    ),
                              child: Text(
                                s('accountHelp'),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          EmployeeInset(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.lock_outline,
                                  color: context.jentraColors.textSecondary,
                                  size: 20,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    '${s('accountCopy')}\n${s('hrAccessCopy')}',
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: context
                                              .jentraColors
                                              .textSecondary,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onSettings});
  final VoidCallback? onSettings;
  @override
  Widget build(BuildContext context) {
    final s = EmployeeStrings.of(context);
    return JentraBlockTile(
      block: JentraBlock.blue,
      padding: const EdgeInsets.fromLTRB(22, 14, 12, 24),
      child: Builder(
        builder: (context) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  const Expanded(
                    child: JentraBlockLogo(block: JentraBlock.blue, size: 32),
                  ),
                  if (onSettings != null)
                    IconButton(
                      tooltip: s('settings'),
                      onPressed: onSettings,
                      icon: const Icon(Icons.tune),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 40),
            Text(s('employee'), style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 4),
            JentraBlockHeading(
              s('welcome'),
              style: Theme.of(context).textTheme.headlineLarge
                  ?.copyWith(fontSize: 42, letterSpacing: -1.6),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Text(
                s('welcomeCopy'),
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The colours of the services inside the app. Decoration only.
class _ServiceStrip extends StatelessWidget {
  const _ServiceStrip();
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Row(
      spacing: 8,
      children: [
        for (final (block, icon) in const [
          (JentraBlock.teal, Icons.event_available_outlined),
          (JentraBlock.navy, Icons.receipt_long_outlined),
          (JentraBlock.lime, Icons.rate_review_outlined),
        ])
          Expanded(
            child: Container(
              height: 64,
              decoration: BoxDecoration(
                color: context.jentraBlocks.fill(block),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Icon(icon, size: 30, color: JentraBlockColors.on(block)),
            ),
          ),
      ],
    ),
  );
}
