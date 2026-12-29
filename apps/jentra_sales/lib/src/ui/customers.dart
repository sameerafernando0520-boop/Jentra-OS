import 'package:flutter/material.dart';
import 'package:jentra_design_system/jentra_design_system.dart';

import '../models.dart';
import '../sales_controller.dart';
import 'components.dart';
import 'order_editor.dart';
import 'orders.dart';

class SalesCustomers extends StatefulWidget {
  const SalesCustomers(this.c, {super.key});
  final SalesController c;
  @override
  State<SalesCustomers> createState() => _SalesCustomersState();
}

class _SalesCustomersState extends State<SalesCustomers> {
  String _query = '';
  SalesCustomer? _selected;
  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final items = c.customers
        .where(
          (v) => '${v.name} ${v.area} ${v.contact}'.toLowerCase().contains(
            _query.toLowerCase(),
          ),
        )
        .toList();
    return SalesPageBody(
      block: JentraBlock.lime,
      title: 'Your customers',
      subtitle:
          '${c.customers.length} customers in your sample portfolio. Every connection counts.',
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final split =
                box.maxWidth >= 820 &&
                MediaQuery.textScalerOf(context).scale(1) < 1.5;
            final selected = items.any((item) => item.id == _selected?.id)
                ? _selected
                : items.firstOrNull;
            final list = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                TextField(
                  decoration: InputDecoration(
                    labelText: 'Search customers',
                    hintText: 'Name, area or contact',
                    prefixIcon: const Icon(Icons.search),
                    fillColor: context.jentraColors.panel,
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                  child: Text(
                    '${items.length} customers',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                if (items.isEmpty)
                  const SalesEmpty(
                    'No matching customers',
                    'Try a different name, area or contact.',
                  ),
                for (final customer in items)
                  SalesLink(
                    title: customer.name,
                    subtitle: '${customer.area} · ${customer.contact}',
                    leading: CustomerAvatar(customer),
                    selected: split && selected?.id == customer.id,
                    onTap: () => split
                        ? setState(() => _selected = customer)
                        : openCustomer(context, c, customer),
                  ),
              ],
            );
            return split
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 24,
                    children: [
                      Expanded(flex: 5, child: list),
                      Expanded(
                        flex: 6,
                        child: selected == null
                            ? const SalesEmpty(
                                'Select a customer',
                                'Choose a customer to see their details.',
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                spacing: 8,
                                children: [
                                  SalesPanel(child: _CustomerHead(c, selected)),
                                  ..._customerDetail(context, c, selected),
                                ],
                              ),
                      ),
                    ],
                  )
                : list;
          },
        ),
      ],
    );
  }
}

Future<void> openCustomer(
  BuildContext context,
  SalesController c,
  SalesCustomer customer,
) => salesDialog<void>(
  context,
  Builder(
    builder: (context) => SalesSheet(
      block: JentraBlock.lime,
      title: 'Customer details',
      closeLabel: 'Close customer',
      onClose: () => Navigator.pop(context),
      header: [_CustomerHead(c, customer)],
      children: _customerDetail(context, c, customer),
    ),
  ),
);

class _CustomerHead extends StatelessWidget {
  const _CustomerHead(this.c, this.customer);
  final SalesController c;
  final SalesCustomer customer;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: CustomerAvatar(customer, size: 88, accent: true),
      ),
      const SizedBox(height: 12),
      Builder(
        builder: (context) => Text(
          customer.name,
          textScaler: context.jentraHeadingScaler,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
      ),
      const SizedBox(height: 2),
      Text(customer.area),
      const SizedBox(height: 16),
      FilledButton.icon(
        onPressed: () => openOrderEditor(context, c, customer: customer),
        icon: const Icon(Icons.add, size: 20),
        label: const Text('New order'),
      ),
    ],
  );
}

List<Widget> _customerDetail(
  BuildContext context,
  SalesController c,
  SalesCustomer customer,
) {
  final orders = c.orders.where((o) => o.customerId == customer.id);
  return [
    SalesPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionTitle('Customer information'),
          _DetailLine(
            Icons.person_outline,
            'Primary contact',
            customer.contact,
          ),
          _DetailLine(Icons.mail_outline, 'Email', customer.email),
          _DetailLine(
            Icons.location_on_outlined,
            'Delivery address',
            customer.address,
          ),
          _DetailLine(
            Icons.credit_card_outlined,
            'Payment terms',
            customer.terms,
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => salesToast(
              context,
              'Preview contact: ${customer.contact}. Contact sharing is available with company access.',
            ),
            icon: const Icon(Icons.contact_mail_outlined, size: 20),
            label: const Text('Contact details'),
          ),
        ],
      ),
    ),
    JentraBlockTile(
      block: JentraBlock.navy,
      child: Builder(
        builder: (context) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Sample outstanding balance'),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                money(customer.outstanding),
                maxLines: 1,
                style: Theme.of(context).textTheme.headlineLarge,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Illustrative only. Posted invoices and allocations determine a real balance.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    ),
    const SectionTitle('Recent orders', inPanel: false),
    if (orders.isEmpty)
      const SalesPanel(
        child: Text(
          'No orders yet. Start a conversation and build your first order.',
        ),
      ),
    for (final order in orders.take(5)) OrderRow(c, order),
  ];
}

class _DetailLine extends StatelessWidget {
  const _DetailLine(this.icon, this.label, this.value);
  final IconData icon;
  final String label, value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 22, color: context.jentraColors.textSecondary),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: Theme.of(context).textTheme.bodySmall),
              // Not SelectableText: on the web that is an unnamed text box
              // for screen readers.
              SelectionArea(
                child: Text(
                  value,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
