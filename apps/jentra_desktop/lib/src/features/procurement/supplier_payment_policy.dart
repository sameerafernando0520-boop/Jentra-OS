import 'package:flutter/material.dart';
import 'package:jentra_domain/jentra_procurement.dart';
import 'package:uuid/uuid.dart';

import '../operations/operational_read_access.dart';
import 'supplier_payment_controller.dart';

String paymentStatus(Map<String, Object?> row) {
  final policy = row['payment_policy'] as Map?;
  if (row['status'] == 'posted') return 'posted';
  return switch (policy?['stage']) {
    'head_office' =>
      policy?['sent_reference'] == null
          ? 'Awaiting head office'
          : 'Sent · reconciliation required',
    'rejected' => 'Rejected by head office',
    'rate_required' => 'Waiting for a group rate',
    'ready' =>
      policy?['sent_reference'] == null
          ? 'Ready to record'
          : 'Sent · ready to reconcile',
    'local' when row['status'] == 'pending_approval' =>
      'Awaiting local approval',
    _ => "${row['status']}",
  };
}

class PaymentPolicySummary extends StatelessWidget {
  const PaymentPolicySummary({
    super.key,
    required this.row,
    required this.policy,
  });
  final Map<String, Object?> row;
  final Map<String, Object?> policy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stage = policy['stage'];
    final sent = policy['sent_reference'];
    final currency = policy['currency'];
    final posted = row['status'] == 'posted';
    final next = posted
        ? 'Recorded'
        : switch (stage) {
            'rate_required' => 'Head office needs to approve a rate effective on or before the payment date.',
            'head_office' when sent != null => 'Head office must review the bank transfer before Finance can record it.',
            'head_office' => 'Local approval complete. An independent head-office reviewer must decide.',
            'rejected' =>
              'Recall this proposal to make changes and submit it again.',
            'local' when policy['required'] == true =>
              'Head office will review this payment after local approval.',
            'local' => 'Local approval is sufficient at the current limit.',
            _ => 'Finance can record the payment using the bank reference.',
          };
    return Card(
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "${policy['company']} · ${policy['branch']}",
              style: theme.textTheme.labelLarge,
            ),
            Text("${policy['supplier']}", style: theme.textTheme.titleMedium),
            const SizedBox(height: 10),
            if (currency != null) ...[
              Wrap(
                spacing: 18,
                runSpacing: 8,
                children: [
                  Text(
                    "After credits   ${row['currency_code']} ${row['total']}",
                  ),
                  if (policy['amount'] != null)
                    Text(
                      "Group amount   $currency ${policy['amount']}",
                      style: theme.textTheme.titleSmall,
                    ),
                  Text("Approval limit   $currency ${policy['limit']}"),
                ],
              ),
              if (policy['rate_version'] != null)
                Text(
                  "1 ${row['currency_code']} = ${policy['rate']} $currency · ${policy['rate_date']} · rate v${policy['rate_version']}",
                ),
              if (policy['company_limit'] != null)
                Text(
                  "Group maximum ${policy['maximum']} · Company limit ${policy['company_limit']}",
                ),
              if (policy['decision'] != null)
                Text(
                  "Head office ${policy['decision']} · policy v${policy['decision_version']}",
                ),
              if (policy['note'] != null) Text("${policy['note']}"),
            ],
            if (sent != null)
              Text(
                'Already sent · $sent. Do not transfer the money again.',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            const SizedBox(height: 8),
            Text(
              next,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showPaymentPolicy(
  BuildContext context,
  SupplierPaymentController controller,
) async {
  await showOperationalReadDialog<void>(
    context,
    controller,
    (_) => _PolicyDialog(controller: controller),
  );
  if (context.mounted && controller.online) await controller.refresh();
}

class _PolicyDialog extends StatefulWidget {
  const _PolicyDialog({required this.controller});
  final SupplierPaymentController controller;

  @override
  State<_PolicyDialog> createState() => _PolicyDialogState();
}

class _PolicyDialogState extends State<_PolicyDialog> {
  final amount = TextEditingController();
  final date = TextEditingController();
  final reason = TextEditingController();
  Map<String, Object?>? settings;
  String? currency, error, saved;
  String action = 'group';
  bool busy = true;
  CommandEnvelope<Map<String, Object?>>? pending;
  SupplierPaymentController get controller => widget.controller;
  bool get locked => busy || pending != null;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    amount.dispose();
    date.dispose();
    reason.dispose();
    super.dispose();
  }

  void selectMode(String mode) {
    final data = settings!;
    action = mode;
    error = saved = null;
    currency = mode == 'rate' ? null : data['currency'] as String?;
    amount.text = switch (mode) {
      'group' => data['maximum'] as String? ?? '',
      'company' => data['limit'] as String? ?? '',
      _ => '',
    };
    date.text = data['business_date'] as String? ?? '';
    reason.clear();
  }

  Future<void> load({bool save = false}) async {
    final epoch = controller.readAccessEpoch;
    if (!controller.currentRead(epoch)) return;
    setState(() {
      error = saved = null;
      busy = true;
    });
    try {
      final gateway = controller.policyGateway!;
      final result = save
          ? await gateway.paymentPolicyCommand(pending!)
          : await gateway.paymentPolicy(controller.scope);
      if (!mounted || !controller.currentRead(epoch)) return;
      pending = null;
      settings = result;
      selectMode(result['can_group'] == true ? 'group' : 'company');
      if (save) {
        saved = 'Saved. All outstanding payments use the current limit.';
      }
    } catch (failure) {
      if (!mounted || !controller.currentRead(epoch)) return;
      if (failure is DomainError) {
        if (failure.code == 'PERMISSION_DENIED' ||
            failure.code == 'ACCESS_DENIED') {
          controller.denyReadAccess();
          return;
        }
        if (failure.code != 'UNCERTAIN_RESULT') pending = null;
        error = failure.message;
      } else {
        error = save
            ? 'The result is uncertain. Retry to check the original change.'
            : 'Approval settings are unavailable. Check the connection and retry.';
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> confirmLimit() async {
    final epoch = controller.readAccessEpoch;
    if (!controller.currentRead(epoch) || currency == null) return false;
    setState(() {
      busy = true;
      error = saved = null;
    });
    try {
      final result = await controller.policyGateway!.previewPaymentLimit(
        controller.scope,
        action: action,
        currency: currency!,
        maximum: amount.text.trim(),
        version: settings!['version'] as int,
      );
      if (!mounted || !controller.currentRead(epoch)) return false;
      final companies = (result['companies'] as List).cast<Map>();
      // The modal handles input now. Stop the progress animation and avoid
      // announcing a pending network request while reviewing the result.
      setState(() => busy = false);
      final confirmed = await showOperationalReadDialog<bool>(
        context,
        controller,
        (dialog) => AlertDialog(
          title: const Text('Review outstanding payments'),
          scrollable: true,
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "${action == 'group' ? 'Group maximum' : settings!['company']} · $currency ${amount.text.trim()}",
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                Text("Eligible head-office reviewers · ${result['reviewers']}"),
                if (result['reviewers'] == 0)
                  const Text(
                    'Payments requiring review will be held until an independent reviewer is assigned.',
                  ),
                if (companies.isEmpty) const Text('No outstanding payments.'),
                for (final company in companies) ...[
                  const Divider(),
                  Text(
                    "${company['name']} · ${company['outstanding']} outstanding",
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(
                    "${company['needs_review']} need head-office review · ${company['missing_rate']} need a rate",
                  ),
                  if (company['sent'] != 0)
                    Text(
                      "${company['sent']} already sent · ${company['reconcile']} require reconciliation. Do not transfer again.",
                    ),
                ],
                const SizedBox(height: 12),
                const Text(
                  'The server rechecks outstanding payments when you confirm. Recorded payments stay unchanged.',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Back'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Confirm limit'),
            ),
          ],
        ),
      );
      return confirmed == true && mounted && controller.currentRead(epoch);
    } catch (failure) {
      if (!mounted || !controller.currentRead(epoch)) return false;
      if (failure is DomainError &&
          ['PERMISSION_DENIED', 'ACCESS_DENIED'].contains(failure.code)) {
        controller.denyReadAccess();
      } else {
        error = 'Could not verify outstanding payments. Reload the current settings and retry.';
      }
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> submit() async {
    if (pending != null) return load(save: true);
    if (form.currentState?.validate() != true) return;
    if (action != 'rate' && !await confirmLimit()) return;
    pending = CommandEnvelope(
      context: controller.scope,
      commandId: const Uuid().v4(),
      idempotencyKey: const Uuid().v4(),
      expectedEntityVersion: settings!['version'] as int,
      payload: {
        'id': controller.scope.legalEntityId,
        'policy_action': action,
        if (action != 'company') 'currency': currency,
        if (action == 'rate') ...{
          'rate': amount.text.trim(),
          'date': date.text.trim(),
        } else
          'maximum': amount.text.trim(),
        'reason': reason.text.trim(),
      },
    );
    await load(save: true);
  }

  final form = GlobalKey<FormState>();

  @override
  Widget build(BuildContext context) {
    final data = settings;
    final active = data?['currency'] != null;
    final group = data?['can_group'] == true;
    final rate = action == 'rate';
    final editable =
        data != null && (group || active && data['can_company'] == true);
    return AlertDialog(
      title: const Text('Supplier payment limits'),
      scrollable: true,
      content: SizedBox(
        width: 540,
        child: Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (busy) const LinearProgressIndicator(),
              if (data != null) ...[
                Text(
                  "${data['company']} · ${active ? "effective limit ${data['currency']} ${data['limit']}" : "no group maximum yet"}",
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (active)
                  Text(
                    "Group maximum ${data['maximum']} · Company limit ${data['company_limit'] ?? 'inherited'} · v${data['version']}",
                  ),
                const SizedBox(height: 12),
                if (!editable)
                  const Text('Head office must set the group maximum first.'),
                if (editable) ...[
                  const Text(
                    'Only the amount paid after supplier credits counts. Payments above the lower limit need head-office approval. Changes apply to all outstanding payments.',
                  ),
                  const SizedBox(height: 12),
                  if (active && group)
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final option in {
                          'group': 'Group maximum',
                          if (data['can_company'] == true)
                            'company': 'Company limit',
                          'rate': 'Group rate',
                        }.entries)
                          ChoiceChip(
                            label: Text(option.value),
                            selected: action == option.key,
                            onSelected: locked
                                ? null
                                : (_) => setState(() => selectMode(option.key)),
                          ),
                      ],
                    ),
                  if (!active || rate) ...[
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      key: ValueKey(action),
                      initialValue: currency,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: rate ? 'Payment currency' : 'Group currency',
                      ),
                      items: [
                        for (final code
                            in (data['currencies'] as List).cast<String>())
                          if (code != data['currency'])
                            DropdownMenuItem(value: code, child: Text(code)),
                      ],
                      onChanged: locked
                          ? null
                          : (value) => setState(() => currency = value),
                      validator: (v) => v == null ? 'Choose a currency.' : null,
                    ),
                    if (!active)
                      const Text(
                        'The group currency is fixed once you set the first maximum.',
                      ),
                  ],
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: amount,
                    enabled: !locked,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: rate
                          ? "${data['currency']} for 1 ${currency ?? 'payment currency unit'}"
                          : action == 'group'
                          ? 'Group maximum'
                          : 'Company limit',
                      suffixText: rate ? null : currency,
                    ),
                    validator: (v) {
                      final text = v?.trim() ?? '';
                      final pattern = rate
                          ? RegExp(r'^\d{1,10}(\.\d{1,10})?$')
                          : RegExp(r'^\d{1,14}(\.\d{1,6})?$');
                      if (!pattern.hasMatch(text) ||
                          rate && !RegExp('[1-9]').hasMatch(text)) {
                        return rate
                            ? 'Enter a positive rate with up to 10 decimal places.'
                            : 'Enter a non-negative amount with up to 6 decimal places.';
                      }
                      if (action == 'company' &&
                          ExactDecimal.parse(text, scale: 6).compareTo(
                                ExactDecimal.parse(
                                  data['maximum'] as String,
                                  scale: 6,
                                ),
                              ) >
                              0) {
                        return 'Use the group maximum or a lower amount.';
                      }
                      return null;
                    },
                  ),
                  if (rate) ...[
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: date,
                      enabled: !locked,
                      decoration: const InputDecoration(
                        labelText: 'Effective date (YYYY-MM-DD)',
                      ),
                      validator: (v) {
                        final text = v?.trim() ?? '';
                        if (DateTime.tryParse(text)
                                    ?.toIso8601String()
                                    .substring(0, 10) !=
                                text ||
                            text.compareTo(data['business_date'] as String) >
                                0) {
                          return 'Choose a valid date up to the company business date.';
                        }
                        return null;
                      },
                    ),
                    const Text(
                      'Existing submissions keep their approved rate. An unpriced submission takes its first eligible rate.',
                    ),
                    for (final row
                        in (data['rates'] as List? ?? []).cast<Map>().take(4))
                      Text(
                        "${row['date']} · 1 ${row['currency']} = ${row['rate']} ${data['currency']} · v${row['version']}",
                      ),
                  ],
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: reason,
                    enabled: !locked,
                    maxLength: 1000,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Reason for change',
                    ),
                    validator: (v) => v == null || v.trim().isEmpty
                        ? 'Enter a reason for the audit record.'
                        : null,
                  ),
                ],
              ],
              if (saved != null)
                Semantics(liveRegion: true, child: Text(saved!)),
              if (error != null)
                Semantics(
                  liveRegion: true,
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
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (error != null && pending == null)
          TextButton(
            onPressed: busy ? null : load,
            child: const Text('Reload'),
          ),
        if (editable)
          FilledButton(
            onPressed: busy ? null : submit,
            child: Text(
              pending != null
                  ? 'Retry saved change'
                  : rate
                  ? 'Approve rate'
                  : 'Apply limit',
            ),
          ),
      ],
    );
  }
}
