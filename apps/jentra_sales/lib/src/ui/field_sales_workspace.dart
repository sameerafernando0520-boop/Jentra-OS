import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:jentra_domain/jentra_field_sales.dart';

import '../field_sales_controller.dart';
import '../field_sales_stock.dart';
import '../models.dart';
import '../sales_language.dart';
import 'components.dart';
import 'field_visits.dart';

class FieldSalesWorkspace extends StatefulWidget {
  const FieldSalesWorkspace(
    this.controller, {
    required this.onLeave,
    super.key,
  });
  final FieldSalesController controller;
  final Future<void> Function() onLeave;
  @override
  State<FieldSalesWorkspace> createState() => _FieldSalesWorkspaceState();
}

class _FieldSalesWorkspaceState extends State<FieldSalesWorkspace>
    with WidgetsBindingObserver {
  int _page = 0;
  String _query = '';
  bool _guarding = false;
  var _composerKey = GlobalKey<_FieldOrderComposerState>();
  Future<bool> _confirmLeave() async {
    final composer = _composerKey.currentState;
    if (composer == null || !composer.dirty) return true;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.sales('Keep your order changes?')),
        content: Text(
          context.sales(
            'Save a protected local draft, keep editing, or discard these changes.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'keep'),
            child: Text(context.sales('Keep editing')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'discard'),
            child: Text(context.sales('Discard changes')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'save'),
            child: Text(context.sales('Save local draft')),
          ),
        ],
      ),
    );
    if (choice == 'save') return composer.saveLocal();
    return choice == 'discard';
  }

  Future<void> _guarded(Future<void> Function() work) async {
    if (_guarding) return;
    _guarding = true;
    try {
      if (!await _confirmLeave() || !mounted) return;
      widget.controller.invalidateReview();
      setState(() => _composerKey = GlobalKey<_FieldOrderComposerState>());
      await work();
    } finally {
      _guarding = false;
    }
  }

  Future<void> _navigate(int page) async {
    if (page == _page) return;
    await _guarded(() async {
      if (mounted) setState(() => _page = page);
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      widget.onLeave();
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      return LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 700;
          final labels = [
            context.sales('Today'),
            context.sales('Customers'),
            context.sales('Orders'),
            context.sales('Visits'),
            context.sales('More'),
          ];
          final icons = [
            Icons.space_dashboard_outlined,
            Icons.people_outline,
            Icons.receipt_long_outlined,
            Icons.event_note_outlined,
            Icons.more_horiz,
          ];
          return PopScope<Object?>(
            canPop: false,
            onPopInvokedWithResult: (didPop, result) {
              if (!didPop) _guarded(widget.onLeave);
            },
            child: Scaffold(
              appBar: AppBar(
                title: const Text('Jentra Sales'),
                actions: [
                  const SalesLanguageMenu(),
                  IconButton(
                    tooltip: context.sales('Refresh portfolio'),
                    onPressed: c.busy || c.scope == null
                        ? null
                        : () => _guarded(() => c.selectScope(c.scope!)),
                    icon: const Icon(Icons.refresh),
                  ),
                  IconButton(
                    tooltip: context.sales('Sign out of Sales'),
                    onPressed: () => _guarded(widget.onLeave),
                    icon: const Icon(Icons.logout),
                  ),
                ],
              ),
              body: SafeArea(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (wide)
                      NavigationRail(
                        scrollable: true,
                        extended:
                            box.maxWidth >= 1180 &&
                            MediaQuery.textScalerOf(context).scale(1) < 1.6,
                        selectedIndex: _page,
                        onDestinationSelected: _navigate,
                        labelType:
                            box.maxWidth < 1180 ||
                                MediaQuery.textScalerOf(context).scale(1) >= 1.6
                            ? NavigationRailLabelType.all
                            : null,
                        destinations: [
                          for (var i = 0; i < labels.length; i++)
                            NavigationRailDestination(
                              icon: Icon(icons[i]),
                              label: Text(labels[i]),
                            ),
                        ],
                      ),
                    Expanded(
                      child: ListView(
                        padding: EdgeInsets.all(wide ? 32 : 16),
                        children: [
                          Text(
                            labels[_page],
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                          const SizedBox(height: 16),
                          if (c.busy)
                            LinearProgressIndicator(
                              semanticsLabel: context.sales(
                                'Checking current Sales authority',
                              ),
                            ),
                          if (c.error != null)
                            SalesNotice(context.sales(c.error!)),
                          if (c.scopes.length > 1)
                            DropdownButton<String>(
                              value: c.scope?.key,
                              isExpanded: true,
                              hint: Text(context.sales('Company and branch')),
                              items: [
                                for (final s in c.scopes)
                                  DropdownMenuItem(
                                    value: FieldSalesScope.fromJson(s).key,
                                    child: Text(
                                      '${s['company_name']} · ${s['branch_name']}',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: c.busy
                                  ? null
                                  : (key) {
                                      final row = c.scopes.firstWhere(
                                        (s) =>
                                            FieldSalesScope.fromJson(s).key ==
                                            key,
                                      );
                                      _guarded(
                                        () => c.selectScope(
                                          FieldSalesScope.fromJson(row),
                                        ),
                                      );
                                    },
                            ),
                          if (c.pending != null) ...[
                            const SizedBox(height: 16),
                            SalesPanel(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SectionTitle(
                                    context.sales(
                                      'Check your original submission',
                                    ),
                                  ),
                                  Text(
                                    context.sales(
                                      'Its outcome is still unconfirmed. Check the saved command before retrying; a new order will not be created automatically.',
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 12,
                                    children: [
                                      FilledButton(
                                        onPressed: c.busy
                                            ? null
                                            : () => c.reconcile(),
                                        child: Text(
                                          context.sales('Check submission'),
                                        ),
                                      ),
                                      OutlinedButton(
                                        onPressed: c.busy
                                            ? null
                                            : () => c.reconcile(retry: true),
                                        child: Text(
                                          context.sales(
                                            'Retry original request',
                                          ),
                                        ),
                                      ),
                                      if (c.canDiscardPending)
                                        TextButton(
                                          onPressed: c.busy
                                              ? null
                                              : () => c.discardExpired(),
                                          child: Text(
                                            context.sales(
                                              'Clear if not received',
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 20),
                          if (c.scope == null)
                            SalesEmpty(
                              context.sales('Choose your company'),
                              context.sales(
                                'Select a company and branch to open your current customer portfolio.',
                              ),
                            )
                          else if (_page == 0) ...[
                            SalesPanel(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SectionTitle(
                                    context.sales('Your assigned portfolio'),
                                  ),
                                  Text(
                                    '${c.customers.length} ${context.sales('assigned customers')} · ${c.orders.where((r) => r['company_state'] == 'submitted').length} ${context.sales('requests awaiting company review')}',
                                  ),
                                  const SizedBox(height: 16),
                                  FilledButton.icon(
                                    onPressed: () => _navigate(1),
                                    icon: const Icon(Icons.add),
                                    label: Text(
                                      context.sales('Prepare an order'),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 20),
                            SalesNotice(
                              context.sales(
                                'Customer email acceptance, company approval and delivery acknowledgement are separate.',
                              ),
                            ),
                          ] else if (_page == 1) ...[
                            TextField(
                              decoration: InputDecoration(
                                labelText: context.sales(
                                  'Search assigned customers',
                                ),
                                prefixIcon: Icon(Icons.search),
                              ),
                              onChanged: (q) => setState(() => _query = q),
                            ),
                            const SizedBox(height: 16),
                            for (final row in c.customers.where(
                              (r) => (r['name'] as String)
                                  .toLowerCase()
                                  .contains(_query.toLowerCase()),
                            ))
                              Card(
                                child: ListTile(
                                  title: Text(row['name'] as String),
                                  subtitle: Text(
                                    '${context.sales('Payment terms')}: ${row['payment_terms_days']} ${context.sales('days')} · ${row['delivery_terms']}',
                                  ),
                                  selected: c.selectedCustomer == row['id'],
                                  onTap: c.busy || c.pending != null
                                      ? null
                                      : () => _guarded(
                                          () => c.selectCustomer(
                                            row['id'] as String,
                                          ),
                                        ),
                                ),
                              ),
                            if (c.customers.isEmpty)
                              SalesEmpty(
                                context.sales('No assigned customers'),
                                context.sales(
                                  'Ask your company to review your dated customer assignments.',
                                ),
                              ),
                            if (c.selectedCustomer != null &&
                                c.catalogueReady &&
                                c.pending == null) ...[
                              const SizedBox(height: 24),
                              FieldOrderComposer(c, key: _composerKey),
                            ],
                          ] else if (_page == 2) ...[
                            if (c.orders.isEmpty)
                              SalesEmpty(
                                context.sales('No submitted requests'),
                                context.sales(
                                  'Prepare an order from your assigned customers.',
                                ),
                              ),
                            for (final order in c.orders)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 16),
                                child: SalesPanel(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        c.customers
                                                    .where(
                                                      (r) =>
                                                          r['id'] ==
                                                          order['customer_id'],
                                                    )
                                                    .firstOrNull?['name']
                                                as String? ??
                                            context.sales('Assigned customer'),
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge,
                                      ),
                                      const SizedBox(height: 12),
                                      Text(
                                        '${context.sales('Company')}: ${context.salesState(order['company_state'])}',
                                      ),
                                      Text(
                                        '${context.sales('Customer')}: ${context.salesState(order['customer_state'] ?? 'email_link_pending')}',
                                      ),
                                      Text(
                                        '${context.sales('Delivery')}: ${context.salesState(order['delivery_state'] ?? 'not_requested')}',
                                      ),
                                      if (order['canonical_order_id'] != null)
                                        Text(
                                          '${context.sales('Company order')}: ${context.salesState(order['canonical_state'] ?? 'draft')}',
                                        ),
                                      const SizedBox(height: 12),
                                      Text(
                                        '${context.sales('Requested total')}: ${order['preview']['currency_code']} ${order['preview']['pricing']['grand_total']}',
                                      ),
                                      if (order['decision_reason'] != null)
                                        Text(
                                          '${context.sales('Company reason')}: ${order['decision_reason']}',
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                          ] else if (_page == 3) ...[
                            FieldVisitsPage(c),
                          ] else ...[
                            SalesNotice(
                              context.sales(
                                'Online review is required for each submission. Backgrounding or signing out locks this Sales workspace. Recovery retains the original protected command.',
                              ),
                            ),
                            const SizedBox(height: 16),
                            OutlinedButton(
                              onPressed: () => _guarded(widget.onLeave),
                              child: Text(context.sales('Sign out of Sales')),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              bottomNavigationBar: wide
                  ? null
                  : NavigationBar(
                      labelBehavior:
                          MediaQuery.textScalerOf(context).scale(1) > 1.3 ||
                              box.maxWidth < 420
                          ? NavigationDestinationLabelBehavior.onlyShowSelected
                          : NavigationDestinationLabelBehavior.alwaysShow,
                      selectedIndex: _page,
                      onDestinationSelected: _navigate,
                      destinations: [
                        for (var i = 0; i < labels.length; i++)
                          NavigationDestination(
                            icon: Icon(icons[i]),
                            label: labels[i],
                          ),
                      ],
                    ),
            ),
          );
        },
      );
    },
  );
}

class FieldOrderComposer extends StatefulWidget {
  const FieldOrderComposer(this.c, {super.key});
  final FieldSalesController c;
  @override
  State<FieldOrderComposer> createState() => _FieldOrderComposerState();
}

class _FieldOrderComposerState extends State<FieldOrderComposer> {
  final _form = GlobalKey<FormState>();
  final _date = TextEditingController(),
      _discount = TextEditingController(text: '0'),
      _reason = TextEditingController(),
      _reference = TextEditingController(),
      _notes = TextEditingController();
  final _quantities = <String, TextEditingController>{};
  String? _warehouse;
  String? _error;
  late String _savedSignature;
  String get _signature => jsonEncode(_input());
  bool get dirty => _signature != _savedSignature;
  @override
  void initState() {
    super.initState();
    final draft = widget.c.savedDraft;
    if (draft != null && draft['customer_id'] == widget.c.selectedCustomer) {
      _warehouse = draft['warehouse_id'] as String?;
      _date.text = draft['requested_date'] as String? ?? '';
      _discount.text = draft['discount_percent'] as String? ?? '0';
      _reason.text = draft['discount_reason'] as String? ?? '';
      _reference.text = draft['reference'] as String? ?? '';
      _notes.text = draft['notes'] as String? ?? '';
      for (final raw in draft['lines'] as List? ?? []) {
        final line = fieldSalesObject(raw);
        if (widget.c.products.any((p) => p['policy_id'] == line['policy_id'])) {
          _quantities[line['policy_id'] as String] = TextEditingController(
            text: line['quantity'] as String,
          );
        }
      }
    }
    _savedSignature = _signature;
    // Lets the controller keep this order as a draft if access expires.
    widget.c.unsavedOrder = _unsaved;
  }

  FieldSalesJson? _unsaved() => mounted && dirty ? _input() : null;

  Future<bool> saveLocal() async {
    final signature = _signature;
    final saved = await widget.c.saveDraft(_input());
    if (mounted) {
      setState(() {
        if (saved) _savedSignature = signature;
        _error = saved
            ? 'Local draft saved for up to 24 hours. Review current company terms before submitting.'
            : 'The protected draft could not be saved. Keep editing and try again.';
      });
    }
    return saved;
  }

  @override
  void dispose() {
    if (widget.c.unsavedOrder == _unsaved) widget.c.unsavedOrder = null;
    for (final c in [
      _date,
      _discount,
      _reason,
      _reference,
      _notes,
      ..._quantities.values,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _quantity(String? v) {
    try {
      parseQuantity(v ?? '');
      return null;
    } on Object {
      return context.sales('Use a positive quantity with up to 3 decimals.');
    }
  }

  FieldSalesJson _input() => {
    'customer_id': widget.c.selectedCustomer,
    'warehouse_id': _warehouse,
    'requested_date': _date.text,
    'reference': _reference.text.trim(),
    'notes': _notes.text.trim(),
    'discount_percent': _discount.text,
    'discount_reason': _reason.text.trim(),
    'lines': [
      for (final p in widget.c.products)
        if (_quantities.containsKey(p['policy_id']))
          {
            'policy_id': p['policy_id'],
            'policy_version': p['policy_version'],
            'quantity': _quantities[p['policy_id']]!.text,
          },
    ],
  };
  Future<void> _review() async {
    if (!_form.currentState!.validate()) return;
    if (_quantities.isEmpty) {
      setState(() => _error = 'Add at least one product.');
      return;
    }
    setState(() => _error = null);
    await widget.c.preview(_input());
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final scope = c.scopes
        .where((s) => FieldSalesScope.fromJson(s).key == c.scope!.key)
        .first;
    final warehouses = (scope['warehouses'] as List)
        .map(fieldSalesObject)
        .toList();
    final customer = c.customers
        .where((row) => row['id'] == c.selectedCustomer)
        .first;
    final address = customer['ship_to'] is Map
        ? (customer['ship_to'] as Map).values
              .whereType<String>()
              .where((v) => v.isNotEmpty)
              .join(', ')
        : '';
    return SalesPanel(
      child: Form(
        key: _form,
        onChanged: c.invalidateReview,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionTitle(context.sales('Prepare a governed order')),
            Text(
              '${context.sales('Delivery address')}: ${address.isEmpty ? context.sales('Ask your company to provide an approved address') : address}',
            ),
            Text(
              '${context.sales('Payment terms')}: ${customer['payment_terms_days']} ${context.sales('days')} · ${customer['delivery_terms']}',
            ),
            Text(
              '${context.sales('Prices and discount ceilings come from your company.')} ${fieldStockNote(c.products, text: context.sales)}',
            ),
            const SizedBox(height: 20),
            DropdownButtonFormField<String>(
              initialValue: _warehouse,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.sales('Fulfilment warehouse'),
              ),
              items: [
                for (final w in warehouses)
                  DropdownMenuItem(
                    value: w['id'] as String,
                    child: Text(w['name'] as String),
                  ),
              ],
              onChanged: c.busy
                  ? null
                  : (v) {
                      setState(() => _warehouse = v);
                      c.invalidateReview();
                    },
              validator: (v) =>
                  v == null ? context.sales('Choose a warehouse.') : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _date,
              enabled: !c.busy,
              decoration: InputDecoration(
                labelText: context.sales('Requested delivery date'),
                hintText: 'YYYY-MM-DD',
              ),
              validator: (v) {
                final date = v == null ? null : DateTime.tryParse(v);
                return v != null &&
                        RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v) &&
                        date != null &&
                        date.year > 0 &&
                        date.toIso8601String().substring(0, 10) == v
                    ? null
                    : context.sales('Use a valid date in YYYY-MM-DD.');
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _reference,
              enabled: !c.busy,
              maxLength: 120,
              decoration: InputDecoration(
                labelText: context.sales('Customer reference'),
              ),
            ),
            for (final p in c.products) ...[
              const SizedBox(height: 12),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 12,
                children: [
                  Text(
                    '${p['name']} · ${p['currency_code']} ${p['unit_price']} / ${p['unit']}',
                  ),
                  Text(
                    context.sales(
                      fieldStockLabel(fieldStockState(p, _warehouse)),
                    ),
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  if (!_quantities.containsKey(p['policy_id']))
                    OutlinedButton(
                      onPressed: c.busy || _quantities.length >= 100
                          ? null
                          : () {
                              setState(
                                () => _quantities[p['policy_id'] as String] =
                                    TextEditingController(text: '1'),
                              );
                              c.invalidateReview();
                            },
                      child: Text(context.sales('Add product')),
                    ),
                ],
              ),
              if (_quantities.containsKey(p['policy_id']))
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _quantities[p['policy_id']],
                        enabled: !c.busy,
                        validator: _quantity,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText:
                              '${context.sales('Quantity')} · ${p['name']}',
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '${context.sales('Remove')} ${p['name']}',
                      onPressed: c.busy
                          ? null
                          : () {
                              final removed = _quantities.remove(
                                p['policy_id'],
                              );
                              setState(() {});
                              removed?.dispose();
                              c.invalidateReview();
                            },
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                  ],
                ),
              if (_quantities.containsKey(p['policy_id']) &&
                  _warehouse != null &&
                  fieldStockState(p, _warehouse) == FieldStockState.outOfStock)
                Text(
                  context.sales(
                    'Out of stock in this warehouse. Your company may not be able to supply this line on time.',
                  ),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
            if (c.products.isEmpty && !c.busy)
              Text(
                context.sales(
                  'No current governed prices are available for this customer.',
                ),
              ),
            const SizedBox(height: 20),
            TextFormField(
              controller: _discount,
              enabled: !c.busy,
              decoration: InputDecoration(
                labelText: context.sales('Requested discount (%)'),
              ),
              validator: (v) {
                try {
                  parseDiscount(v ?? '');
                  return null;
                } on Object {
                  return context.sales('Use 0 to 100 with up to 2 decimals.');
                }
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _reason,
              enabled: !c.busy,
              maxLength: 500,
              decoration: InputDecoration(
                labelText: context.sales('Discount request reason'),
              ),
              validator: (v) {
                try {
                  return parseDiscount(_discount.text).isPositive &&
                          (v ?? '').trim().isEmpty
                      ? context.sales('Add a reason for the company review.')
                      : null;
                } on Object {
                  return null;
                }
              },
            ),
            TextFormField(
              controller: _notes,
              enabled: !c.busy,
              maxLength: 2000,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: context.sales('Order notes'),
              ),
            ),
            if (_error != null) SalesNotice(context.sales(_error!)),
            OutlinedButton.icon(
              onPressed: c.busy ? null : saveLocal,
              icon: const Icon(Icons.save_outlined),
              label: Text(context.sales('Save protected local draft')),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: c.busy ? null : _review,
              icon: const Icon(Icons.fact_check_outlined),
              label: Text(context.sales('Review current company terms')),
            ),
            if (c.review != null) ...[
              const SizedBox(height: 20),
              SectionTitle(context.sales('Online commercial review')),
              Text(
                '${context.sales('Reviewed delivery address')}: ${(c.review!['terms']['ship_to'] as Map).values.whereType<String>().join(', ')}',
              ),
              Text(
                '${context.sales('Reviewed payment terms')}: ${c.review!['terms']['payment_terms_days']} ${context.sales('days')} · ${c.review!['terms']['delivery_terms']}',
              ),
              Text(
                '${context.sales('Requested subtotal')}: ${c.review!['currency_code']} ${c.review!['pricing']['subtotal']}',
              ),
              Text(
                '${context.sales('Requested discount')}: ${c.review!['discount_percent']}% · ${context.sales('company approval required')}',
              ),
              Text(
                '${context.sales('Tax')}: ${c.review!['pricing']['tax_total']}',
              ),
              Text(
                '${context.sales('Requested total')}: ${c.review!['currency_code']} ${c.review!['pricing']['grand_total']}',
              ),
              const SizedBox(height: 12),
              Text(
                context.sales(
                  'Company credit review is required. Customer acceptance and delivery acknowledgement remain pending. Submitting does not confirm an order.',
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: c.busy ? null : c.submit,
                icon: const Icon(Icons.send_outlined),
                label: Text(context.sales('Submit for company review')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
