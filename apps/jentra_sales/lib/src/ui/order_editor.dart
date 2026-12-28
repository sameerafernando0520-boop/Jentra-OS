import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:jentra_design_system/jentra_design_system.dart';

import '../models.dart';
import '../sales_controller.dart';
import 'components.dart';
import 'orders.dart';

Future<void> openOrderEditor(
  BuildContext context,
  SalesController c, {
  SalesCustomer? customer,
  SalesOrder? draft,
  SalesProduct? product,
}) => salesDialog<void>(
  context,
  OrderEditor(c, customer: customer, draft: draft, product: product),
);

class OrderEditor extends StatefulWidget {
  const OrderEditor(
    this.c, {
    this.customer,
    this.draft,
    this.product,
    super.key,
  });
  final SalesController c;
  final SalesCustomer? customer;
  final SalesOrder? draft;
  final SalesProduct? product;
  @override
  State<OrderEditor> createState() => _OrderEditorState();
}

class _OrderEditorState extends State<OrderEditor> {
  final _form = GlobalKey<FormState>();
  final _reference = TextEditingController(),
      _notes = TextEditingController(),
      _reason = TextEditingController(),
      _discount = TextEditingController(text: '0');
  final _quantities = <String, TextEditingController>{};
  final _products = <SalesProduct>[];
  late final String _id, _commandId;
  String? _customer, _error;
  String _requestedDate = '';
  bool _review = false, _saving = false, _allowClose = false, _closing = false;
  bool _locked = false;
  late final String _initialSignature;
  String get _signature => jsonEncode([
    _customer,
    _reference.text,
    _notes.text,
    _reason.text,
    _discount.text,
    _requestedDate,
    _products.map((p) => [p.id, _quantities[p.id]!.text]).toList(),
  ]);
  @override
  void initState() {
    super.initState();
    final draft = widget.draft;
    _id = draft?.id ?? widget.c.newId();
    _commandId = draft?.commandId ?? widget.c.newId();
    _customer = draft?.customerId ?? widget.customer?.id;
    _reference.text = draft?.reference ?? '';
    _notes.text = draft?.notes ?? '';
    _reason.text = draft?.discountReason ?? '';
    _discount.text = draft?.discount ?? '0';
    _requestedDate = draft?.requestedDate ?? '';
    if (draft != null) {
      for (final line in draft.lines) {
        _products.add(line.product);
        _quantities[line.product.id] = TextEditingController(
          text: line.quantity,
        );
      }
    }
    if (widget.product != null) {
      _products.add(widget.product!);
      _quantities[widget.product!.id] = TextEditingController(text: '1');
    }
    _initialSignature = _signature;
    widget.c.addListener(_workspaceChanged);
  }

  void _workspaceChanged() {
    if (!mounted || _locked) return;
    final available =
        widget.c.preview &&
        (widget.draft == null ||
            widget.c.orders.any((o) => o.local && o.id == _id));
    if (available) return;
    _locked = true;
    _reference.clear();
    _notes.clear();
    _reason.clear();
    _discount.clear();
    for (final quantity in _quantities.values) {
      quantity.clear();
    }
    setState(() => _allowClose = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null) Navigator.of(context).removeRoute(route);
    });
  }

  Future<void> _close() async {
    if (_saving || _closing || _locked) return;
    _closing = true;
    if (_signature != _initialSignature) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Discard unsaved changes?'),
          content: const Text(
            'Keep editing to review and save your draft. Discarding removes the changes from this editor.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep editing'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Discard changes'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (discard != true) {
        _closing = false;
        return;
      }
    }
    if (!mounted) return;
    setState(() => _allowClose = true);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    widget.c.removeListener(_workspaceChanged);
    for (final t in [
      _reference,
      _notes,
      _reason,
      _discount,
      ..._quantities.values,
    ]) {
      t.dispose();
    }
    super.dispose();
  }

  List<SalesLine> get _lines =>
      _products.map((p) => SalesLine(p, _quantities[p.id]!.text)).toList();
  SalesOrder _order() => SalesOrder(
    id: _id,
    customerId: _customer!,
    date: widget.draft?.date ?? widget.c.now(),
    lines: List.unmodifiable(_lines),
    customerState: 'Not requested',
    companyState: 'Not submitted',
    deliveryState: 'Not scheduled',
    local: true,
    reference: _reference.text.trim(),
    notes: _notes.text.trim(),
    discount: _discount.text,
    discountReason: _reason.text.trim(),
    commandId: _commandId,
    requestedDate: _requestedDate,
  );
  void _next() {
    if (!_form.currentState!.validate()) return;
    if (_products.isEmpty) {
      setState(() => _error = 'Add at least one product before review.');
      return;
    }
    setState(() {
      _error = null;
      _review = true;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.c.saveDraft(_order());
      if (!mounted) return;
      setState(() => _allowClose = true);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      Navigator.pop(context);
      salesToast(
        context,
        'Preview draft saved on this device. No order was submitted.',
      );
    } on SalesFailure catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _saving = false;
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _error = 'The draft could not be saved. Keep this editor open and try again.';
          _saving = false;
        });
      }
    }
  }

  Future<void> _add() async {
    if (_products.length >= 100) {
      setState(() => _error = 'Keep this order within 100 product lines.');
      return;
    }
    final result = await salesDialog<SalesProduct>(
      context,
      _ProductPicker(
        widget.c.products,
        excluded: _products.map((p) => p.id).toSet(),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _products.add(result);
      _quantities[result.id] = TextEditingController(text: '1');
      _error = null;
    });
  }

  /// The running subtotal, or a dash while a quantity is not valid yet.
  String get _subtotal {
    try {
      final totals = _lines.map((line) => line.total);
      return money(
        totals.isEmpty
            ? '0.00'
            : totals.reduce((a, b) => a + b).toDecimalString(),
      );
    } on FormatException {
      return '—';
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _allowClose,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _close();
    },
    child: _locked
        ? const SizedBox.shrink()
        : LayoutBuilder(
            builder: (context, box) {
              final order = _review ? _order() : null;
              return SalesSheet(
                // Review starts at its top, not where the form was scrolled to.
                key: ValueKey(_review),
                block: _review ? JentraBlock.navy : JentraBlock.blue,
                title: _review
                    ? 'Review your order'
                    : widget.draft == null
                    ? 'New order'
                    : 'Continue your draft',
                closeLabel: 'Close order editor',
                onClose: _saving ? null : _close,
                below: _Steps(review: _review),
                header: order == null ? const [] : _reviewHeader(order),
                footer: _footer(roomy: box.maxHeight >= 560),
                children: order == null
                    ? [_buildForm(context)]
                    : _reviewRows(order),
              );
            },
          ),
  );

  Widget _footer({required bool roomy}) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      if (_error != null)
        SalesNotice(_error!, icon: Icons.error_outline, warning: true),
      JentraBlockTile(
        block: JentraBlock.navy,
        radius: 24,
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_review && roomy)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 2, 8, 10),
                child: ListenableBuilder(
                  listenable: Listenable.merge(_quantities.values.toList()),
                  builder: (_, _) =>
                      SalesAmount('Subtotal', _subtotal, size: 26),
                ),
              ),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _saving
                        ? null
                        : () {
                            if (_review) {
                              setState(() => _review = false);
                            } else {
                              _close();
                            }
                          },
                    child: Text(
                      _review ? 'Back to edit' : 'Cancel',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: _saving
                        ? null
                        : _review
                        ? _save
                        : _next,
                    child: Text(
                      _saving
                          ? 'Saving…'
                          : _review
                          ? 'Save local draft'
                          : 'Review order',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ],
  );

  Widget _buildForm(BuildContext context) => Form(
    key: _form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        SalesPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('Start with your customer'),
              DropdownButtonFormField<String>(
                initialValue: _customer,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Customer',
                  prefixIcon: Icon(Icons.person_outline),
                ),
                items: widget.c.customers
                    .map(
                      (c) => DropdownMenuItem(
                        value: c.id,
                        child: Text(c.name, overflow: TextOverflow.ellipsis),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() => _customer = v),
                validator: (v) => v == null ? 'Choose a customer.' : null,
              ),
            ],
          ),
        ),
        const SectionTitle('Build the order', inPanel: false),
        for (final product in _products)
          SalesPanel(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ProductIcon(product, size: 48),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            product.name,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            '${product.code} · ${money(product.price)} / ${product.unit}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove ${product.name}',
                      onPressed: () {
                        setState(() {
                          _products.remove(product);
                          _quantities.remove(product.id)?.dispose();
                        });
                      },
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextFormField(
                  key: ValueKey(product.id),
                  controller: _quantities[product.id],
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Quantity · ${product.unit}',
                    helperText: 'Up to 3 decimal places. Example: 12.5',
                  ),
                  validator: (v) {
                    try {
                      parseQuantity(v ?? '');
                      return null;
                    } on FormatException catch (e) {
                      return e.message;
                    }
                  },
                ),
              ],
            ),
          ),
        SalesLink(
          title: 'Add product',
          subtitle: _products.isEmpty
              ? 'Choose products from your sample catalogue.'
              : null,
          icon: Icons.add_rounded,
          block: JentraBlock.cyan,
          onTap: _add,
        ),
        SalesPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('Delivery & reference'),
              TextFormField(
                controller: _reference,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: 'Customer reference (optional)',
                  hintText: 'PO number or visit reference',
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () async {
                  final date = await showDatePicker(
                    context: context,
                    initialDate: widget.c.now(),
                    firstDate: DateUtils.dateOnly(widget.c.now()),
                    lastDate: widget.c.now().add(const Duration(days: 365)),
                  );
                  if (date != null && mounted) {
                    setState(
                      () =>
                          _requestedDate = DateFormat('yyyy-MM-dd')
                              .format(date),
                    );
                  }
                },
                icon: const Icon(Icons.calendar_today_outlined, size: 18),
                label: Text(
                  _requestedDate.isEmpty
                      ? 'Choose requested delivery date'
                      : 'Requested delivery: $_requestedDate',
                ),
              ),
            ],
          ),
        ),
        SalesPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('Request a discount'),
              const Text(
                'A discount request needs company approval. Your requested percentage does not change the current price.',
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _discount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Requested discount (%)',
                ),
                validator: (v) {
                  try {
                    parseDiscount(v ?? '');
                    return null;
                  } on FormatException catch (e) {
                    return e.message;
                  }
                },
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _reason,
                maxLength: 500,
                decoration: const InputDecoration(labelText: 'Discount reason'),
                validator: (v) {
                  try {
                    if (parseDiscount(_discount.text).isPositive &&
                        (v == null || v.trim().isEmpty)) {
                      return 'Add a reason for your discount request.';
                    }
                  } on Object {
                    return null;
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
        SalesPanel(
          child: TextFormField(
            controller: _notes,
            minLines: 2,
            maxLines: 4,
            maxLength: 2000,
            decoration: const InputDecoration(
              labelText: 'Order notes (optional)',
            ),
          ),
        ),
        const SalesNotice(
          'Preview prices and availability are illustrative. Online review must confirm current prices, tax, credit and stock before a real order can be submitted.',
        ),
      ],
    ),
  );

  List<Widget> _reviewHeader(SalesOrder order) {
    final customer = widget.c.customer(order.customerId);
    return [
      Builder(
        builder: (context) => Text(
          customer.name,
          textScaler: context.jentraHeadingScaler,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
      ),
      const SizedBox(height: 2),
      Text(customer.address),
      Text(customer.terms),
      const SizedBox(height: 14),
      Builder(
        builder: (context) =>
            SalesAmount('Subtotal', money(order.subtotal.toDecimalString())),
      ),
      const SizedBox(height: 4),
      const Text('Tax & final total: available after online review.'),
    ];
  }

  List<Widget> _reviewRows(SalesOrder order) => [
    const SalesNotice(
      'Preview review · Not saved yet. Save on this device for up to 24 hours. No real order will be submitted.',
      warning: true,
    ),
    OrderStates(
      customer: order.customerState,
      company: order.companyState,
      delivery: order.deliveryState,
    ),
    const SectionTitle('Your order', inPanel: false),
    for (final line in order.lines) OrderLineRow(line),
    SalesPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SalesFact(
            'Discount request',
            '${order.discount}% · ${order.discountReason.isEmpty ? 'No discount requested' : order.discountReason}',
          ),
          SalesFact(
            'Requested delivery',
            order.requestedDate.isEmpty ? 'Not selected' : order.requestedDate,
          ),
          if (order.reference.isNotEmpty)
            SalesFact('Reference', order.reference),
          if (order.notes.isNotEmpty) SalesFact('Notes', order.notes),
        ],
      ),
    ),
  ];
}

/// Build, then review: where the order is now.
class _Steps extends StatelessWidget {
  const _Steps({required this.review});
  final bool review;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 8, 12, 0),
    child: Row(
      spacing: 8,
      children: [
        for (final (index, label) in ['1  Build', '2  Review'].indexed)
          Expanded(
            child: Semantics(
              selected: review == (index == 1),
              child: Container(
                alignment: Alignment.center,
                constraints: const BoxConstraints(minHeight: 40),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: review == (index == 1)
                      ? JentraBlockColors.lime
                      : Colors.white.withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  label,
                  textScaler: context.jentraHeadingScaler,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: review == (index == 1)
                        ? JentraBlockColors.ink
                        : Colors.white,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _ProductPicker extends StatefulWidget {
  const _ProductPicker(this.products, {required this.excluded});
  final List<SalesProduct> products;
  final Set<String> excluded;
  @override
  State<_ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends State<_ProductPicker> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final products = widget.products
        .where(
          (p) =>
              !widget.excluded.contains(p.id) &&
              '${p.name} ${p.code}'.toLowerCase().contains(query.toLowerCase()),
        )
        .toList();
    final theme = Theme.of(context);
    return SalesSheet(
      block: JentraBlock.cyan,
      title: 'Add a product',
      closeLabel: 'Close products',
      onClose: () => Navigator.pop(context),
      below: Padding(
        padding: const EdgeInsets.fromLTRB(0, 8, 12, 4),
        child: Theme(
          data: theme,
          child: TextField(
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Search products',
              prefixIcon: const Icon(Icons.search),
              fillColor: context.jentraColors.panel,
            ),
            onChanged: (v) => setState(() => query = v),
          ),
        ),
      ),
      children: [
        if (products.isEmpty)
          const SalesEmpty(
            'No more matching products',
            'Try another search or change the quantity of an existing line.',
          ),
        for (final p in products)
          SalesLink(
            leading: ProductIcon(p, size: 48),
            title: p.name,
            subtitle: '${p.code} · ${money(p.price)} / ${p.unit}',
            trailing: const Icon(Icons.add_circle_outline),
            onTap: () => Navigator.pop(context, p),
          ),
      ],
    );
  }
}
