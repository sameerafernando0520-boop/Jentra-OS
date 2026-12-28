import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:jentra_design_system/jentra_design_system.dart';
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
              appBar: jentraBlockAppBar(
                context,
                block: wide ? null : _blocks[_page],
                title: const SalesBrand(),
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
                    if (wide) _rail(context, box, labels, icons),
                    Expanded(
                      child: SingleChildScrollView(
                        key: ValueKey(_page),
                        padding: const EdgeInsets.only(bottom: 24),
                        child: SalesPageBody(
                          block: _blocks[_page],
                          title: labels[_page],
                          subtitle: c.scope == null
                              ? null
                              : switch (_page) {
                                  1 =>
                                    '${c.customers.length} ${_assigned(context)}',
                                  2 => '$_awaiting ${_requests(context)}',
                                  _ => null,
                                },
                          action:
                              _page == 3 && c.scope != null && c.visitsAvailable
                              ? FieldPlanVisitButton(c)
                              : null,
                          children: [
                            if (c.busy)
                              LinearProgressIndicator(
                                semanticsLabel: context.sales(
                                  'Checking current Sales authority',
                                ),
                              ),
                            if (c.error != null)
                              SalesNotice(
                                context.sales(c.error!),
                                warning: true,
                              ),
                            if (c.scopes.length > 1)
                              SalesPanel(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 4,
                                ),
                                child: DropdownButton<String>(
                                  value: c.scope?.key,
                                  isExpanded: true,
                                  hint: Text(
                                    context.sales('Company and branch'),
                                  ),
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
                                                FieldSalesScope.fromJson(s)
                                                    .key ==
                                                key,
                                          );
                                          _guarded(
                                            () => c.selectScope(
                                              FieldSalesScope.fromJson(row),
                                            ),
                                          );
                                        },
                                ),
                              ),
                            if (c.pending != null)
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
                            if (c.scope == null)
                              SalesEmpty(
                                context.sales('Choose your company'),
                                context.sales(
                                  'Select a company and branch to open your current customer portfolio.',
                                ),
                              )
                            else
                              ...switch (_page) {
                                0 => _today(context),
                                1 => _customers(context),
                                2 => _orders(context),
                                3 => [FieldVisitsPage(c)],
                                _ => _more(context),
                              },
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              bottomNavigationBar: wide
                  ? null
                  : JentraBlockNavigationBar(
                      selected: _page,
                      onSelected: _navigate,
                      destinations: [
                        for (var i = 0; i < labels.length; i++)
                          JentraBlockDestination(
                            icon: icons[i],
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

  static const _blocks = [
    null,
    JentraBlock.lime,
    JentraBlock.blue,
    JentraBlock.teal,
    null,
  ];

  int get _awaiting => widget.controller.orders
      .where((r) => r['company_state'] == 'submitted')
      .length;

  String _assigned(BuildContext context) => context.sales(
    widget.controller.customers.length == 1
        ? 'assigned customer'
        : 'assigned customers',
  );

  String _requests(BuildContext context) => context.sales(
    _awaiting == 1
        ? 'request awaiting company review'
        : 'requests awaiting company review',
  );

  Widget _rail(
    BuildContext context,
    BoxConstraints box,
    List<String> labels,
    List<IconData> icons,
  ) {
    final large = MediaQuery.textScalerOf(context).scale(1) >= 1.6;
    final extended = box.maxWidth >= 1180 && !large;
    final style = Theme.of(context).textTheme.labelMedium;
    return NavigationRail(
      scrollable: true,
      extended: extended,
      backgroundColor: context.jentraBlocks.fill(JentraBlock.navy),
      indicatorColor: JentraBlockColors.lime,
      selectedIconTheme: const IconThemeData(color: JentraBlockColors.ink),
      unselectedIconTheme: const IconThemeData(color: Color(0xFFC6D3E0)),
      selectedLabelTextStyle: style?.copyWith(
        color: Colors.white,
        fontWeight: FontWeight.w700,
      ),
      unselectedLabelTextStyle: style?.copyWith(color: const Color(0xFFC6D3E0)),
      selectedIndex: _page,
      onDestinationSelected: _navigate,
      labelType: extended ? null : NavigationRailLabelType.all,
      destinations: [
        for (var i = 0; i < labels.length; i++)
          NavigationRailDestination(
            icon: Icon(icons[i]),
            label: Text(labels[i]),
          ),
      ],
    );
  }

  List<Widget> _today(BuildContext context) {
    final c = widget.controller;
    Widget count(int value) => Builder(
      builder: (context) => Text(
        '$value',
        textScaler: context.jentraHeadingScaler,
        style: Theme.of(context).textTheme.displayLarge
            ?.copyWith(fontSize: 84, height: 1, letterSpacing: -4),
      ),
    );
    return [
      JentraBlockTile(
        block: JentraBlock.lime,
        icon: Icons.groups_outlined,
        iconSize: 112,
        label: Text(
          context.sales('Your assigned portfolio'),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            count(c.customers.length),
            Builder(
              builder: (context) => Text(
                _assigned(context),
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => _navigate(1),
              icon: const Icon(Icons.add),
              label: Text(context.sales('Prepare an order')),
            ),
          ],
        ),
      ),
      JentraBlockTile(
        block: JentraBlock.blue,
        icon: Icons.receipt_long_outlined,
        iconSize: 84,
        onTap: () => _navigate(2),
        label: count(_awaiting),
        child: Builder(
          builder: (context) => Text(
            _requests(context),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
      ),
      SalesNotice(
        context.sales(
          'Customer email acceptance, company approval and delivery acknowledgement are separate.',
        ),
      ),
    ];
  }

  List<Widget> _customers(BuildContext context) {
    final c = widget.controller;
    return [
      TextField(
        decoration: InputDecoration(
          labelText: context.sales('Search assigned customers'),
          prefixIcon: const Icon(Icons.search),
          fillColor: context.jentraColors.panel,
        ),
        onChanged: (q) => setState(() => _query = q),
      ),
      for (final row in c.customers.where(
        (r) =>
            (r['name'] as String).toLowerCase().contains(_query.toLowerCase()),
      ))
        SalesLink(
          leading: SalesInitials(SalesInitials.of(row['name'] as String)),
          title: row['name'] as String,
          subtitle:
              '${context.sales('Payment terms')}: ${row['payment_terms_days']} ${context.sales('days')} · ${row['delivery_terms']}',
          selected: c.selectedCustomer == row['id'],
          onTap: c.busy || c.pending != null
              ? null
              : () => _guarded(() => c.selectCustomer(row['id'] as String)),
        ),
      if (c.customers.isEmpty)
        SalesEmpty(
          context.sales('No assigned customers'),
          context.sales(
            'Ask your company to review your dated customer assignments.',
          ),
        ),
      if (c.selectedCustomer != null && c.catalogueReady && c.pending == null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: FieldOrderComposer(c, key: _composerKey),
        ),
    ];
  }

  List<Widget> _orders(BuildContext context) {
    final c = widget.controller;
    return [
      if (c.orders.isEmpty)
        SalesEmpty(
          context.sales('No submitted requests'),
          context.sales('Prepare an order from your assigned customers.'),
        ),
      for (final order in c.orders) _FieldOrderRow(c, order),
    ];
  }

  List<Widget> _more(BuildContext context) => [
    SalesNotice(
      context.sales(
        'Online review is required for each submission. Backgrounding or signing out locks this Sales workspace. Recovery retains the original protected command.',
      ),
    ),
    OutlinedButton.icon(
      onPressed: () => _guarded(widget.onLeave),
      icon: const Icon(Icons.logout),
      label: Text(context.sales('Sign out of Sales')),
    ),
  ];
}

/// One submitted request: who it is for, three separate facts, and its total.
class _FieldOrderRow extends StatelessWidget {
  const _FieldOrderRow(this.c, this.order);
  final FieldSalesController c;
  final FieldSalesJson order;
  @override
  Widget build(BuildContext context) {
    final name =
        c.customers
                .where((r) => r['id'] == order['customer_id'])
                .firstOrNull?['name']
            as String? ??
        context.sales('Assigned customer');
    return SalesPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SalesInitials(SalesInitials.of(name), size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  name,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SalesFact(
            context.sales('Company'),
            context.salesState(order['company_state']),
            icon: Icons.business_outlined,
          ),
          SalesFact(
            context.sales('Customer'),
            context.salesState(order['customer_state'] ?? 'email_link_pending'),
            icon: Icons.person_outline,
          ),
          SalesFact(
            context.sales('Delivery'),
            context.salesState(order['delivery_state'] ?? 'not_requested'),
            icon: Icons.local_shipping_outlined,
          ),
          if (order['canonical_order_id'] != null)
            SalesFact(
              context.sales('Company order'),
              context.salesState(order['canonical_state'] ?? 'draft'),
              icon: Icons.receipt_long_outlined,
            ),
          const SizedBox(height: 6),
          SalesFact(
            context.sales('Requested total'),
            '${order['preview']['currency_code']} ${order['preview']['pricing']['grand_total']}',
            large: true,
          ),
          if (order['decision_reason'] != null)
            SalesFact(
              context.sales('Company reason'),
              '${order['decision_reason']}',
            ),
        ],
      ),
    );
  }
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
    return Form(
      key: _form,
      onChanged: c.invalidateReview,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          JentraBlockTile(
            block: JentraBlock.blue,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Builder(
                  builder: (context) =>
                      SectionTitle(context.sales('Prepare a governed order')),
                ),
                Text(
                  '${context.sales('Delivery address')}: ${address.isEmpty ? context.sales('Ask your company to provide an approved address') : address}',
                ),
                const SizedBox(height: 4),
                Text(
                  '${context.sales('Payment terms')}: ${customer['payment_terms_days']} ${context.sales('days')} · ${customer['delivery_terms']}',
                ),
                const SizedBox(height: 10),
                Text(
                  '${context.sales('Prices and discount ceilings come from your company.')} ${fieldStockNote(c.products, text: context.sales)}',
                ),
              ],
            ),
          ),
          SalesPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
              ],
            ),
          ),
          for (final p in c.products)
            SalesPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p['name'] as String,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            '${p['currency_code']} ${p['unit_price']} / ${p['unit']}',
                          ),
                          Text(
                            context.sales(
                              fieldStockLabel(fieldStockState(p, _warehouse)),
                            ),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                      if (!_quantities.containsKey(p['policy_id']))
                        OutlinedButton.icon(
                          onPressed: c.busy || _quantities.length >= 100
                              ? null
                              : () {
                                  setState(
                                    () =>
                                        _quantities[p['policy_id'] as String] =
                                            TextEditingController(text: '1'),
                                  );
                                  c.invalidateReview();
                                },
                          icon: const Icon(Icons.add, size: 20),
                          label: Text(context.sales('Add product')),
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
                      fieldStockState(p, _warehouse) ==
                          FieldStockState.outOfStock)
                    Text(
                      context.sales(
                        'Out of stock in this warehouse. Your company may not be able to supply this line on time.',
                      ),
                      style: TextStyle(color: context.jentraColors.danger),
                    ),
                ],
              ),
            ),
          if (c.products.isEmpty && !c.busy)
            SalesNotice(
              context.sales(
                'No current governed prices are available for this customer.',
              ),
            ),
          SalesPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
                      return context.sales(
                        'Use 0 to 100 with up to 2 decimals.',
                      );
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
                          ? context.sales(
                              'Add a reason for the company review.',
                            )
                          : null;
                    } on Object {
                      return null;
                    }
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _notes,
                  enabled: !c.busy,
                  maxLength: 2000,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: context.sales('Order notes'),
                  ),
                ),
              ],
            ),
          ),
          if (_error != null) SalesNotice(context.sales(_error!)),
          OutlinedButton.icon(
            onPressed: c.busy ? null : saveLocal,
            icon: const Icon(Icons.save_outlined),
            label: Text(context.sales('Save protected local draft')),
          ),
          if (c.review == null)
            FilledButton.icon(
              onPressed: c.busy ? null : _review,
              icon: const Icon(Icons.fact_check_outlined),
              label: Text(context.sales('Review current company terms')),
            )
          else ...[
            OutlinedButton.icon(
              onPressed: c.busy ? null : _review,
              icon: const Icon(Icons.fact_check_outlined),
              label: Text(context.sales('Review current company terms')),
            ),
            JentraBlockTile(
              block: JentraBlock.navy,
              child: Builder(builder: _reviewed),
            ),
          ],
        ],
      ),
    );
  }

  /// The terms the company returned for exactly this order.
  Widget _reviewed(BuildContext context) {
    final c = widget.c;
    final review = c.review!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(context.sales('Online commercial review')),
        SalesFact(
          context.sales('Requested total'),
          '${review['currency_code']} ${review['pricing']['grand_total']}',
          large: true,
        ),
        SalesFact(
          context.sales('Requested subtotal'),
          '${review['currency_code']} ${review['pricing']['subtotal']}',
        ),
        SalesFact(
          context.sales('Requested discount'),
          '${review['discount_percent']}% · ${context.sales('company approval required')}',
        ),
        SalesFact(context.sales('Tax'), '${review['pricing']['tax_total']}'),
        SalesFact(
          context.sales('Reviewed delivery address'),
          (review['terms']['ship_to'] as Map).values.whereType<String>().join(
            ', ',
          ),
        ),
        SalesFact(
          context.sales('Reviewed payment terms'),
          '${review['terms']['payment_terms_days']} ${context.sales('days')} · ${review['terms']['delivery_terms']}',
        ),
        const SizedBox(height: 10),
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
    );
  }
}
