import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../confirmation_controller.dart';
import '../sales_language.dart';
import 'components.dart';

class CustomerConfirmationApp extends StatelessWidget {
  const CustomerConfirmationApp(this.controller, {super.key});
  final ConfirmationController controller;
  @override
  Widget build(BuildContext context) => SalesLocalizedApp(
    title: 'Jentra · Order response',
    darkTheme: salesTheme(Brightness.dark),
    theme: salesTheme(Brightness.light),
    home: CustomerConfirmationPage(controller),
  );
}

class CustomerConfirmationPage extends StatefulWidget {
  const CustomerConfirmationPage(this.controller, {super.key});
  final ConfirmationController controller;
  @override
  State<CustomerConfirmationPage> createState() =>
      _CustomerConfirmationPageState();
}

class _CustomerConfirmationPageState extends State<CustomerConfirmationPage>
    with WidgetsBindingObserver {
  final _code = TextEditingController(), _reason = TextEditingController();
  bool _authorized = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_clearPrivateInputs);
  }

  void _clearPrivateInputs() {
    if (widget.controller.stage == ConfirmationStage.unavailable ||
        widget.controller.stage == ConfirmationStage.complete) {
      _code.clear();
      _reason.clear();
      _authorized = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _code.clear();
      // Reading the separately delivered code requires switching to email.
      // Once verified terms are visible, backgrounding clears the whole review.
      if (widget.controller.stage == ConfirmationStage.review ||
          widget.controller.stage == ConfirmationStage.code &&
              widget.controller.busy) {
        widget.controller.lock();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_clearPrivateInputs);
    _code.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      return Scaffold(
        appBar: AppBar(
          actions: const [SalesLanguageMenu()],
          title: Text(context.sales('Jentra · Order response')),
        ),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (c.busy) const LinearProgressIndicator(),
                const SizedBox(height: 16),
                if (c.error != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      context.sales(c.error!),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ...switch (c.stage) {
                  ConfirmationStage.start => [
                    Text(
                      context.sales('Verify your email'),
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      context.sales(
                        'Request a separate code at the email address authorized by the company. Opening this link does not accept an order.',
                      ),
                    ),
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: c.busy ? null : c.requestCode,
                      child: Text(context.sales('Send email code')),
                    ),
                  ],
                  ConfirmationStage.code => [
                    Text(
                      context.sales('Check your email'),
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      context.sales(
                        'Enter the six-digit code sent separately to the authorized email address. If it does not arrive, contact the company.',
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _code,
                      enabled: !c.busy,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ],
                      autofillHints: const [AutofillHints.oneTimeCode],
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: context.sales('Email verification code'),
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: c.busy
                          ? null
                          : () async {
                              final code = _code.text;
                              _code.clear();
                              await c.verify(code);
                            },
                      child: Text(context.sales('Verify email code')),
                    ),
                  ],
                  ConfirmationStage.review => _review(c),
                  ConfirmationStage.complete => [
                    Text(
                      c.recordedResponse == 'already recorded'
                          ? context.sales('Response already recorded')
                          : context.sales('Response recorded'),
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 16),
                    Text(switch (c.recordedResponse) {
                      'accepted' => context.sales(
                        'You accepted the reviewed terms.',
                      ),
                      'rejected' => context.sales(
                        'You rejected the reviewed terms.',
                      ),
                      _ => context.sales(
                        'A response has already been recorded for this request. Contact the company to confirm the details.',
                      ),
                    }),
                    const SizedBox(height: 16),
                    Text(
                      context.sales(
                        'The company will follow up about your order. Delivery acknowledgement remains separate.',
                      ),
                    ),
                  ],
                  ConfirmationStage.unavailable => [
                    Text(
                      context.sales('Response unavailable'),
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      context.sales(
                        'This link cannot be used here. It may have expired, changed, or be awaiting the company’s email service. Contact the company for a current request.',
                      ),
                    ),
                  ],
                },
              ],
            ),
          ),
        ),
      );
    },
  );
  List<Widget> _review(ConfirmationController c) {
    final offer = c.offer!, currency = offer['currency_code'];
    final terms = offer['terms'] as Map, totals = offer['totals'] as Map;
    final address = _addressLines(terms['ship_to']).join('\n');
    return [
      Text(
        context.sales('Review the order terms'),
        style: Theme.of(context).textTheme.headlineMedium,
      ),
      const SizedBox(height: 16),
      Text('${offer['company']} · ${offer['customer']}'),
      if ((offer['reference'] as String? ?? '').isNotEmpty)
        Text('${context.sales('Reference')}: ${offer['reference']}'),
      Text('${context.sales('Ship to')}: $address'),
      Text(
        '${context.sales('Requested delivery')}: ${terms['requested_date']}',
      ),
      Text(
        '${context.sales('Payment terms')}: ${terms['payment_terms_days']} ${context.sales('days')}',
      ),
      Text('${context.sales('Delivery terms')}: ${terms['delivery_terms']}'),
      Text('${context.sales('Offer valid until')}: ${offer['valid_until']}'),
      Text('${context.sales('Order discount')}: ${offer['discount_percent']}%'),
      const SizedBox(height: 16),
      for (final line in offer['lines'] as List)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${line['description']}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  '${line['quantity']} ${line['unit']} × $currency ${line['unit_price']}',
                ),
                if (line['line_discount_amount'] != null)
                  Text(
                    '${context.sales('Line discount')}: $currency ${line['line_discount_amount']}',
                  ),
                if (line['header_discount_amount'] != null)
                  Text(
                    '${context.sales('Allocated order discount')}: $currency ${line['header_discount_amount']}',
                  ),
                Text(
                  '${context.sales('Tax')}: $currency ${line['tax_amount']}',
                ),
                Text(
                  '${context.sales('Line total')}: $currency ${line['line_total']}',
                ),
                Text(
                  '${line['tax_name'] ?? context.sales('Tax')}: ${line['tax_rate']}% · ${line['tax_inclusive'] == true ? context.sales('included in unit price') : context.sales('added to taxable amount')}',
                ),
              ],
            ),
          ),
        ),
      for (final entry in {
        'subtotal': context.sales('Subtotal'),
        'discount_total': context.sales('Discount'),
        'tax_total': context.sales('Tax'),
        'grand_total': context.sales('Total'),
      }.entries)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text('${entry.value}: $currency ${totals[entry.key]}'),
        ),
      const SizedBox(height: 16),
      Text(
        context.sales(
          'Respond only if your company has authorized you to do so. This email check confirms access to the authorized address.',
        ),
      ),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        value: _authorized,
        title: Text(
          '${context.sales('I am authorized to respond for')} ${offer['customer']}',
        ),
        onChanged: c.busy || c.hasPending
            ? null
            : (value) => setState(() => _authorized = value ?? false),
      ),
      TextField(
        controller: _reason,
        enabled: !c.busy && !c.hasPending,
        maxLength: 500,
        minLines: 2,
        maxLines: 4,
        decoration: InputDecoration(
          labelText: context.sales('Response note (optional)'),
        ),
      ),
      const SizedBox(height: 16),
      if (c.hasPending)
        FilledButton(
          onPressed: c.busy ? null : c.retryOriginal,
          child: Text(context.sales('Retry original response')),
        )
      else
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            FilledButton(
              onPressed: !_authorized || c.busy
                  ? null
                  : () => c.respond('accept', _reason.text, _authorized),
              child: Text(context.sales('Accept these terms')),
            ),
            OutlinedButton(
              onPressed: !_authorized || c.busy
                  ? null
                  : () => c.respond('reject', _reason.text, _authorized),
              child: Text(context.sales('Reject these terms')),
            ),
          ],
        ),
      const SizedBox(height: 24),
    ];
  }

  List<String> _addressLines(Object? value, [String label = '']) {
    if (value is Map) {
      return [
        for (final entry in value.entries)
          ..._addressLines(
            entry.value,
            [
              label,
              '${entry.key}'.replaceAll('_', ' '),
            ].where((s) => s.isNotEmpty).join(' · '),
          ),
      ];
    }
    if (value is List) {
      return [
        for (var i = 0; i < value.length; i++)
          ..._addressLines(value[i], '$label ${i + 1}'),
      ];
    }
    return ['$label: ${value ?? '—'}'];
  }
}
