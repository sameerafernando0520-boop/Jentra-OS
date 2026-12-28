import 'package:flutter/material.dart';
import 'package:jentra_design_system/jentra_design_system.dart';

import '../models.dart';
import '../sales_controller.dart';
import 'components.dart';
import 'customers.dart';
import 'orders.dart';
import 'visits.dart';
import 'workspace.dart';

class SalesToday extends StatelessWidget {
  const SalesToday(this.c, {super.key});
  final SalesController c;
  @override
  Widget build(BuildContext context) => SalesPageBody(
    title: 'A good day to connect.',
    subtitle: 'Here’s what’s happening across your sample portfolio.',
    action: newOrderAction(context, c),
    children: [
      LayoutBuilder(
        builder: (context, box) {
          final main = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              _NextVisit(c),
              _Counts(c),
              SectionTitle(
                'Orders to follow up',
                inPanel: false,
                action: TextButton(
                  onPressed: () => c.go(SalesPage.orders),
                  child: const Text('View all orders'),
                ),
              ),
              for (final order in c.orders.take(4)) OrderRow(c, order),
            ],
          );
          final aside = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              SectionTitle(
                'On your agenda',
                inPanel: false,
                action: IconButton(
                  tooltip: 'All visits',
                  onPressed: () => c.go(SalesPage.visits),
                  icon: const Icon(Icons.arrow_forward, size: 22),
                ),
              ),
              for (final visit in c.visits.take(3)) VisitRow(c, visit),
              OutlinedButton.icon(
                onPressed: () => planVisit(context, c),
                icon: const Icon(Icons.add, size: 20),
                label: const Text('Plan a visit'),
              ),
              const SectionTitle('Pick up where you left off', inPanel: false),
              SalesLink(
                title: 'Your local drafts',
                subtitle:
                    '${c.orders.where((o) => o.local).length} saved on this device',
                icon: Icons.edit_note_rounded,
                block: JentraBlock.cyan,
                onTap: () => c.go(SalesPage.orders),
              ),
            ],
          );
          return box.maxWidth >= 1000 &&
                  MediaQuery.textScalerOf(context).scale(1) < 1.5
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 24,
                  children: [
                    Expanded(flex: 7, child: main),
                    Expanded(flex: 4, child: aside),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [main, aside],
                );
        },
      ),
      SectionTitle(
        'Stay close to your customers',
        inPanel: false,
        action: TextButton(
          onPressed: () => c.go(SalesPage.customers),
          child: const Text('Open portfolio'),
        ),
      ),
      LayoutBuilder(
        builder: (context, box) => Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final customer in c.customers.take(3))
              SizedBox(
                width:
                    box.maxWidth > 760 &&
                        MediaQuery.textScalerOf(context).scale(1) < 1.5
                    ? (box.maxWidth - 16) / 3
                    : box.maxWidth,
                child: SalesLink(
                  title: customer.name,
                  subtitle: customer.area,
                  leading: CustomerAvatar(customer),
                  onTap: () => openCustomer(context, c, customer),
                ),
              ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
        child: Text(
          'Preview workspace. All customers, orders and amounts shown here are samples.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    ],
  );
}

/// The next visit, with its time as the largest thing on the page.
class _NextVisit extends StatelessWidget {
  const _NextVisit(this.c);
  final SalesController c;
  @override
  Widget build(BuildContext context) {
    final next = c.visits.where((v) => v.state == 'Scheduled').firstOrNull;
    final customer = next == null ? null : c.customer(next.customerId);
    return JentraBlockTile(
      block: JentraBlock.teal,
      icon: Icons.event_available_outlined,
      iconSize: 104,
      label: const Text(
        'Your next connection',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
      child: Builder(
        builder: (context) {
          final text = Theme.of(context).textTheme;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (next != null)
                Text(
                  next.time,
                  textScaler: MediaQuery.textScalerOf(context)
                      .clamp(maxScaleFactor: 1.2),
                  style: text.displayLarge?.copyWith(
                    fontSize: 80,
                    height: 1,
                    letterSpacing: -4,
                  ),
                ),
              const SizedBox(height: 4),
              Text(
                customer?.name ?? 'You’re all caught up.',
                textScaler: context.jentraHeadingScaler,
                style: text.headlineSmall,
              ),
              const SizedBox(height: 2),
              Text(
                next == null
                    ? 'Start a new order or get to know your customers.'
                    : '${customer!.area}  ·  ${next.purpose}',
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  FilledButton.icon(
                    onPressed: () => customer == null
                        ? c.go(SalesPage.customers)
                        : openCustomer(context, c, customer),
                    icon: const Icon(Icons.person_outline, size: 20),
                    label: const Text('View customer'),
                  ),
                  if (next != null)
                    TextButton.icon(
                      onPressed: () => openVisit(context, c, next),
                      label: const Text('Visit details'),
                      icon: const Icon(Icons.arrow_forward, size: 18),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Counts extends StatelessWidget {
  const _Counts(this.c);
  final SalesController c;
  @override
  Widget build(BuildContext context) {
    final counts = [
      (
        JentraBlock.blue,
        Icons.receipt_long_outlined,
        '${c.orders.where((o) => !o.local).length}',
        'Open orders',
        'Across your sample portfolio',
      ),
      (
        JentraBlock.lime,
        Icons.forum_outlined,
        '${c.orders.where((o) => o.customerState == 'Awaiting response').length}',
        'Awaiting customer',
        'A conversation to follow up',
      ),
      (
        JentraBlock.cyan,
        Icons.edit_note_rounded,
        '${c.orders.where((o) => o.local).length}',
        'Local drafts',
        'Ready when you are',
      ),
      (
        JentraBlock.teal,
        Icons.event_available_outlined,
        '${c.visits.where((v) => v.state == 'Scheduled').length}',
        'Visits planned',
        'Your next connections',
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final columns = box.maxWidth >= 900 && scale < 1.6
            ? 4
            : box.maxWidth >= 280 && scale < 1.6
            ? 2
            : 1;
        return Column(
          spacing: 8,
          children: [
            for (var row = 0; row < counts.length; row += columns)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    for (final (block, icon, value, label, note)
                        in counts.skip(row).take(columns))
                      Expanded(
                        child: JentraBlockTile(
                          block: block,
                          icon: icon,
                          iconSize: 60,
                          radius: 24,
                          padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
                          label: Builder(
                            builder: (context) => Text(
                              value,
                              textScaler: context.jentraHeadingScaler,
                              style: Theme.of(context).textTheme.displayLarge
                                  ?.copyWith(fontSize: 46, letterSpacing: -2),
                            ),
                          ),
                          child: Builder(
                            builder: (context) => Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  label,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                Text(
                                  note,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
