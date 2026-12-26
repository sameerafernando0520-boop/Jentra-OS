import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:jentra_design_system/jentra_design_system.dart';

import '../models.dart';
import '../sales_controller.dart';
import 'components.dart';
import 'order_editor.dart';

class SalesOrders extends StatefulWidget {
  const SalesOrders(this.c, {this.deliveriesOnly = false, super.key});
  final SalesController c;
  final bool deliveriesOnly;
  @override
  State<SalesOrders> createState() => _SalesOrdersState();
}

class _SalesOrdersState extends State<SalesOrders> {
  String _query = '', _filter = 'All orders';
  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final items = c.orders
        .where(
          (o) =>
              (!widget.deliveriesOnly ||
                  [
                    'Dispatched',
                    'Partial delivery',
                  ].contains(o.deliveryState)) &&
              (_filter == 'All orders' || o.status == _filter) &&
              '${o.id} ${c.customer(o.customerId).name}'.toLowerCase().contains(
                _query.toLowerCase(),
              ),
        )
        .toList();
    return SalesPageBody(
      block: widget.deliveriesOnly ? JentraBlock.navy : JentraBlock.blue,
      title: widget.deliveriesOnly
          ? 'Every delivery, in view.'
          : 'Orders, without loose ends.',
      subtitle: widget.deliveriesOnly
          ? 'Track dispatch and partial deliveries. Recipient acknowledgement is a separate step.'
          : 'Follow each order from the first draft to the final handover.',
      action: widget.deliveriesOnly
          ? null
          : FilledButton.icon(
              onPressed: () => openOrderEditor(context, c),
              icon: const Icon(Icons.add),
              label: const Text('New order'),
            ),
      children: [
        if (widget.deliveriesOnly)
          const SalesNotice(
            'Sample delivery states are shown below. Verified recipient email links, exact received quantities and acknowledgement become available with the company rollout.',
          ),
        TextField(
          decoration: InputDecoration(
            labelText: 'Search orders',
            hintText: 'Order number or customer',
            prefixIcon: const Icon(Icons.search),
            fillColor: context.jentraColors.panel,
          ),
          onChanged: (v) => setState(() => _query = v),
        ),
        if (!widget.deliveriesOnly)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final filter in [
                'All orders',
                'Awaiting customer',
                'Company review',
                'Local draft',
              ])
                ChoiceChip(
                  label: Text(filter),
                  selected: _filter == filter,
                  onSelected: (_) => setState(() => _filter = filter),
                ),
            ],
          ),
        if (items.isEmpty)
          const SalesEmpty(
            'Nothing here yet',
            'Try another filter, or start a new order.',
          ),
        for (final order in items) OrderRow(c, order),
      ],
    );
  }
}

class OrderRow extends StatelessWidget {
  const OrderRow(this.c, this.order, {super.key});
  final SalesController c;
  final SalesOrder order;
  @override
  Widget build(BuildContext context) {
    final customer = c.customer(order.customerId);
    final text = Theme.of(context).textTheme;
    return SalesPanel(
      padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
      onTap: () => openOrder(context, c, order),
      child: LayoutBuilder(
        builder: (context, box) {
          final compact =
              box.maxWidth < 580 ||
              MediaQuery.textScalerOf(context).scale(1) > 1.4;
          final name = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(customer.name, style: text.titleMedium),
              Text(
                '${order.local ? 'DRAFT-${order.id.substring(0, 6).toUpperCase()}' : order.id} · ${DateFormat('d MMM').format(order.date)}',
                style: text.bodySmall,
              ),
            ],
          );
          final amount = Text(
            money(order.subtotal.toDecimalString()),
            style: text.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          );
          return Row(
            children: compact
                ? [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          name,
                          const SizedBox(height: 8),
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 16,
                            runSpacing: 4,
                            children: [StatusPill(order.status), amount],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.chevron_right_rounded, size: 24),
                  ]
                : [
                    CustomerAvatar(customer, size: 44),
                    const SizedBox(width: 12),
                    Expanded(flex: 5, child: name),
                    const SizedBox(width: 16),
                    Expanded(
                      flex: 3,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: StatusPill(order.status),
                      ),
                    ),
                    const SizedBox(width: 16),
                    amount,
                    const SizedBox(width: 6),
                    const Icon(Icons.chevron_right_rounded, size: 24),
                  ],
          );
        },
      ),
    );
  }
}

Future<void> openOrder(
  BuildContext context,
  SalesController c,
  SalesOrder order,
) => salesDialog<void>(context, _OrderDetail(c, order));

class _OrderDetail extends StatelessWidget {
  const _OrderDetail(this.c, this.order);
  final SalesController c;
  final SalesOrder order;
  @override
  Widget build(BuildContext context) => SalesSheet(
    block: JentraBlock.navy,
    title: order.local ? 'Local order draft' : order.id,
    closeLabel: 'Close order',
    onClose: () => Navigator.pop(context),
    header: [
      Builder(
        builder: (context) => Text(
          c.customer(order.customerId).name,
          textScaler: context.jentraHeadingScaler,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        '${DateFormat('d MMM yyyy').format(order.date)} · ${order.local ? 'Saved on this device' : 'Sample order'}',
      ),
      const SizedBox(height: 14),
      Builder(
        builder: (context) =>
            SalesAmount('Subtotal', money(order.subtotal.toDecimalString())),
      ),
      const SizedBox(height: 4),
      const Text('Tax and final total: determined at online review.'),
    ],
    footer: !order.local
        ? null
        : SalesActions([
            OutlinedButton.icon(
              onPressed: () async {
                final remove = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Remove this local draft?'),
                    content: const Text(
                      'The saved draft will be removed from this preview on this device.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Keep draft'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Remove draft'),
                      ),
                    ],
                  ),
                );
                if (remove != true) return;
                try {
                  await c.removeDraft(order.id);
                  if (context.mounted) Navigator.pop(context);
                } on Object {
                  if (context.mounted) {
                    salesToast(
                      context,
                      'The draft could not be removed. Try again.',
                    );
                  }
                }
              },
              icon: const Icon(Icons.delete_outline),
              label: const Text('Remove draft'),
            ),
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(context);
                openOrderEditor(context, c, draft: order);
              },
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Continue editing'),
            ),
          ]),
    children: [
      if (order.local)
        const SalesNotice(
          'Saved on this device for up to 24 hours. This draft has not been submitted. Tax, credit, prices and stock require online company review.',
        ),
      OrderStates(
        customer: order.customerState,
        company: order.companyState,
        delivery: order.deliveryState,
      ),
      const SectionTitle('Order lines', inPanel: false),
      for (final line in order.lines) OrderLineRow(line),
      if (parseDiscount(order.discount).isPositive)
        SalesNotice(
          'Discount requested: ${order.discount}%. ${order.discountReason}. A request does not change the approved selling price.',
        ),
      if (order.reference.isNotEmpty ||
          order.requestedDate.isNotEmpty ||
          order.notes.isNotEmpty)
        SalesPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (order.reference.isNotEmpty)
                SalesFact('Customer reference', order.reference),
              if (order.requestedDate.isNotEmpty)
                SalesFact('Requested delivery', order.requestedDate),
              if (order.notes.isNotEmpty) SalesFact('Notes', order.notes),
            ],
          ),
        ),
      const SalesPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionTitle('What happens next'),
            Text(
              'Review commercial terms online. The customer responds to the exact revision, the company makes its own approval decision, and the warehouse controls dispatch. Each partial delivery has its own recipient acknowledgement.',
            ),
          ],
        ),
      ),
      const SalesNotice(
        'Verified email requests are not active in this preview. No customer has been contacted.',
      ),
    ],
  );
}

/// Three separate facts. One never stands for another.
class OrderStates extends StatelessWidget {
  const OrderStates({
    required this.customer,
    required this.company,
    required this.delivery,
    super.key,
  });
  final String customer, company, delivery;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide =
          box.maxWidth > 680 && MediaQuery.textScalerOf(context).scale(1) < 1.5;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (icon, label, state) in [
            (Icons.person_outline, 'Customer response', customer),
            (Icons.business_outlined, 'Company decision', company),
            (Icons.local_shipping_outlined, 'Delivery', delivery),
          ])
            SizedBox(
              width: wide ? (box.maxWidth - 16) / 3 : box.maxWidth,
              child: SalesPanel(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: context.jentraColors.neutralSurface,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Icon(icon, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          StatusPill(state),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

class OrderLineRow extends StatelessWidget {
  const OrderLineRow(this.line, {super.key});
  final SalesLine line;
  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SalesPanel(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          ProductIcon(line.product, size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 2,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(line.product.name, style: text.titleMedium),
                    Text(
                      '${line.quantity} ${line.product.unit} × ${money(line.product.price)}',
                      style: text.bodySmall,
                    ),
                  ],
                ),
                Text(
                  money(line.total.toDecimalString()),
                  style: text.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
