import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:jentra_design_system/jentra_design_system.dart';

import '../models.dart';
import '../sales_controller.dart';
import 'components.dart';
import 'today.dart';
import 'customers.dart';
import 'orders.dart';
import 'catalogue.dart';
import 'visits.dart';
import 'order_editor.dart';

const _phonePages = [
  SalesPage.today,
  SalesPage.customers,
  SalesPage.orders,
  SalesPage.more,
];

class SalesWorkspace extends StatelessWidget {
  const SalesWorkspace(this.controller, {super.key});
  final SalesController controller;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final phone = box.maxWidth < 700;
      final extended =
          box.maxWidth >= 1180 &&
          MediaQuery.textScalerOf(context).scale(1) < 1.6;
      final page = controller.page;
      final block = pageBlock(page);
      return Scaffold(
        appBar: phone
            ? jentraBlockAppBar(
                context,
                block: block,
                title: const SalesBrand(),
                actions: [
                  _ThemeButton(controller),
                  _WorkspaceMenu(controller, block: block),
                  const SizedBox(width: 4),
                ],
              )
            : null,
        body: SafeArea(
          child: Row(
            children: [
              if (!phone) _SalesNavigation(controller, extended: extended),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!phone) _TopBar(controller),
                    const _PreviewBand(),
                    if (controller.notice != null)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: SalesNotice(controller.notice!),
                      ),
                    Expanded(
                      child: SingleChildScrollView(
                        key: PageStorageKey(page),
                        padding: const EdgeInsets.only(bottom: 24),
                        child: switch (page) {
                          SalesPage.today => SalesToday(controller),
                          SalesPage.customers => SalesCustomers(controller),
                          SalesPage.orders => SalesOrders(controller),
                          SalesPage.catalogue => SalesCatalogue(controller),
                          SalesPage.visits => SalesVisits(controller),
                          SalesPage.deliveries => SalesOrders(
                            controller,
                            deliveriesOnly: true,
                          ),
                          SalesPage.more => _SalesMore(controller),
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: phone
            ? JentraBlockNavigationBar(
                selected: _phonePages.contains(page)
                    ? _phonePages.indexOf(page)
                    : _phonePages.length - 1,
                onSelected: (i) => controller.go(_phonePages[i]),
                destinations: [
                  for (final page in _phonePages)
                    JentraBlockDestination(
                      icon: pageIcon(page),
                      label: pageLabel(page),
                    ),
                ],
              )
            : null,
      );
    },
  );
}

/// The amber line that marks the sample workspace on every page.
class _PreviewBand extends StatelessWidget {
  const _PreviewBand();
  @override
  Widget build(BuildContext context) {
    final colors = context.jentraColors;
    return ColoredBox(
      color: colors.warningSurface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: Row(
          children: [
            Icon(Icons.science_outlined, size: 18, color: colors.warning),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Preview · Sample company',
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: colors.warning),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SalesNavigation extends StatelessWidget {
  const _SalesNavigation(this.c, {required this.extended});
  final SalesController c;
  final bool extended;
  static const _quiet = Color(0xFFC6D3E0);
  @override
  Widget build(BuildContext context) => Container(
    width: extended ? 232 : 92,
    color: context.jentraBlocks.fill(JentraBlock.navy),
    child: CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(extended ? 24 : 12, 28, 12, 24),
            child: extended
                ? const JentraBlockLogo(block: JentraBlock.navy, size: 32)
                : const Center(child: JentraBrandMark(size: 34)),
          ),
        ),
        SliverList.list(
          children: [for (final page in SalesPage.values) _item(page)],
        ),
        SliverFillRemaining(
          hasScrollBody: false,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (extended)
                const Padding(
                  padding: EdgeInsets.fromLTRB(26, 24, 20, 0),
                  child: Text(
                    'Sample data. Explore every step without creating real orders.',
                    style: TextStyle(color: _quiet, fontSize: 12, height: 1.5),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: extended
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: c.leave,
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.logout, size: 20),
                          label: const Text('Exit preview'),
                        ),
                      )
                    : IconButton(
                        tooltip: 'Exit preview',
                        onPressed: c.leave,
                        icon: const Icon(Icons.logout, color: Colors.white),
                      ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _item(SalesPage page) {
    final selected = c.page == page;
    final ink = selected ? JentraBlockColors.ink : _quiet;
    final label = Text(
      pageLabel(page),
      style: TextStyle(
        color: ink,
        fontSize: extended ? 15 : 12,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? JentraBlockColors.lime : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => c.go(page),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: extended ? 16 : 4,
                vertical: extended ? 14 : 10,
              ),
              child: extended
                  ? Row(
                      children: [
                        Icon(pageIcon(page), size: 24, color: ink),
                        const SizedBox(width: 14),
                        Expanded(child: label),
                        if (page == SalesPage.orders)
                          Text(
                            '${c.orders.length}',
                            style: TextStyle(color: ink, fontSize: 13),
                          ),
                      ],
                    )
                  : Column(
                      children: [
                        Icon(pageIcon(page), size: 24, color: ink),
                        const SizedBox(height: 4),
                        FittedBox(fit: BoxFit.scaleDown, child: label),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar(this.c);
  final SalesController c;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(32, 10, 20, 10),
    child: Row(
      children: [
        Expanded(
          child: Text(
            'Sales workspace  /  ${pageLabel(c.page)}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        const Icon(Icons.calendar_today_outlined, size: 18),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            DateFormat('EEE, d MMM yyyy').format(c.now()),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        const SizedBox(width: 16),
        _ThemeButton(c),
        _WorkspaceMenu(c),
      ],
    ),
  );
}

class _ThemeButton extends StatelessWidget {
  const _ThemeButton(this.c);
  final SalesController c;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: c.themeMode == ThemeMode.dark
        ? 'Switch to light theme'
        : 'Switch to dark theme',
    onPressed: c.toggleTheme,
    icon: Icon(
      c.themeMode == ThemeMode.dark
          ? Icons.light_mode_outlined
          : Icons.dark_mode_outlined,
    ),
  );
}

class _WorkspaceMenu extends StatelessWidget {
  const _WorkspaceMenu(this.c, {this.block});
  final SalesController c;
  final JentraBlock? block;
  @override
  Widget build(BuildContext context) {
    final block = this.block;
    return PopupMenuButton<String>(
      tooltip: 'Workspace menu',
      icon: CircleAvatar(
        radius: 18,
        backgroundColor: block == null
            ? context.jentraBlocks.fill(JentraBlock.navy)
            : JentraBlockColors.on(block),
        child: Text(
          'AP',
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: block == null
                ? Colors.white
                : context.jentraBlocks.fill(block),
          ),
        ),
      ),
      onSelected: (v) {
        if (v == 'exit') {
          c.leave();
        } else {
          c.go(SalesPage.more);
        }
      },
      itemBuilder: (_) => const [
        PopupMenuItem(
          value: 'account',
          child: Text('Preview account & settings'),
        ),
        PopupMenuItem(value: 'exit', child: Text('Exit preview')),
      ],
    );
  }
}

/// The version in pubspec.yaml. A test fails when the two differ.
const salesVersion = '0.1.5+6';

class _SalesMore extends StatelessWidget {
  const _SalesMore(this.c);
  final SalesController c;
  @override
  Widget build(BuildContext context) => SalesPageBody(
    title: 'Your workspace',
    subtitle: 'Everything you need for the next conversation.',
    children: [
      for (final page in [
        SalesPage.catalogue,
        SalesPage.visits,
        SalesPage.deliveries,
      ])
        SalesLink(
          title: pageLabel(page),
          icon: pageIcon(page),
          block: pageBlock(page),
          onTap: () => c.go(page),
        ),
      SalesLink(
        title: 'Local order drafts',
        subtitle:
            '${c.orders.where((o) => o.local).length} saved · expires after 24 hours',
        icon: Icons.drafts_outlined,
        block: JentraBlock.cyan,
        onTap: () => c.go(SalesPage.orders),
      ),
      SalesPanel(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          secondary: const Icon(Icons.dark_mode_outlined),
          title: const Text('Dark appearance'),
          value: c.themeMode == ThemeMode.dark,
          onChanged: (_) => c.toggleTheme(),
        ),
      ),
      const SalesNotice(
        'This first release is an interactive Sales preview. Company access, live order submission and verified email confirmations will become available after the portfolio backend rollout. Preview visits stay in this session; saved order drafts use protected storage.',
      ),
      const SalesPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionTitle('Built around your next step'),
            Text(
              'Customer acceptance, company approval and delivery acknowledgement are tracked separately. A local draft is never a confirmed order. Your discount request is reviewed by your company.',
            ),
            SizedBox(height: 20),
            Text('Jentra Sales · $salesVersion'),
            SizedBox(height: 8),
            Text(
              'English interface · Sinhala and Tamil are planned. Collections and return requests follow in a later release.',
            ),
          ],
        ),
      ),
      OutlinedButton.icon(
        onPressed: c.leave,
        icon: const Icon(Icons.logout),
        label: const Text('Exit preview'),
      ),
    ],
  );
}

Widget newOrderAction(
  BuildContext context,
  SalesController c, {
  SalesCustomer? customer,
}) => FilledButton.icon(
  onPressed: () => openOrderEditor(context, c, customer: customer),
  icon: const Icon(Icons.add, size: 20),
  label: const Text('New order'),
);
