import 'package:flutter/material.dart';
import 'package:jentra_design_system/jentra_design_system.dart';

import '../models.dart';

/// Sales uses the shared mobile look; see `blocks.dart` in the design system.
ThemeData salesTheme(Brightness brightness) => jentraBlocksTheme(brightness);

String pageLabel(SalesPage page) => switch (page) {
  SalesPage.today => 'Today',
  SalesPage.customers => 'Customers',
  SalesPage.orders => 'Orders',
  SalesPage.catalogue => 'Catalogue',
  SalesPage.visits => 'Visits',
  SalesPage.deliveries => 'Deliveries',
  SalesPage.more => 'More',
};
IconData pageIcon(SalesPage page) => switch (page) {
  SalesPage.today => Icons.space_dashboard_outlined,
  SalesPage.customers => Icons.people_outline_rounded,
  SalesPage.orders => Icons.receipt_long_outlined,
  SalesPage.catalogue => Icons.inventory_2_outlined,
  SalesPage.visits => Icons.event_available_outlined,
  SalesPage.deliveries => Icons.local_shipping_outlined,
  SalesPage.more => Icons.more_horiz_rounded,
};

/// The colour that belongs to the job on a page. Today and More have none.
JentraBlock? pageBlock(SalesPage page) => switch (page) {
  SalesPage.customers => JentraBlock.lime,
  SalesPage.orders => JentraBlock.blue,
  SalesPage.catalogue => JentraBlock.cyan,
  SalesPage.visits => JentraBlock.teal,
  SalesPage.deliveries => JentraBlock.navy,
  SalesPage.today || SalesPage.more => null,
};

/// The app's name in a top bar.
class SalesBrand extends StatelessWidget {
  const SalesBrand({super.key});
  @override
  Widget build(BuildContext context) => const Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      JentraBrandMark(size: 26, semanticsLabel: null),
      SizedBox(width: 10),
      Flexible(child: Text('Jentra Sales', overflow: TextOverflow.ellipsis)),
    ],
  );
}

/// A flat row on the page.
class SalesPanel extends StatelessWidget {
  const SalesPanel({
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.color,
    super.key,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? color;
  @override
  Widget build(BuildContext context) => Material(
    color: color ?? context.jentraColors.panel,
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: SizedBox(
        width: double.infinity,
        child: Padding(padding: padding, child: child),
      ),
    ),
  );
}

/// A whole page: its heading on the job's colour, then rows that overlap it.
class SalesPageBody extends StatelessWidget {
  const SalesPageBody({
    required this.title,
    required this.children,
    this.block,
    this.subtitle,
    this.action,
    super.key,
  });
  final JentraBlock? block;
  final String title;
  final String? subtitle;
  final Widget? action;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final block = this.block;
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final gutter = wide ? 24.0 : 12.0;
    final details = [
      if (subtitle != null) ...[
        const SizedBox(height: 6),
        Text(
          subtitle!,
          style: block == null
              ? TextStyle(color: context.jentraColors.textSecondary)
              : null,
        ),
      ],
      if (action != null) ...[
        const SizedBox(height: 16),
        wide ? Align(alignment: Alignment.centerLeft, child: action) : action!,
      ],
    ];
    final rows = Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1560),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: children,
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (block == null) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(gutter + 8, 12, gutter + 8, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [JentraBlockHeading(title), ...details],
            ),
          ),
          rows,
        ] else ...[
          JentraBlockHeader(
            block: block,
            title: title,
            inset: gutter + 8,
            top: 12,
            children: details,
          ),
          JentraBlockOverlap(block: block, child: rows),
        ],
      ],
    );
  }
}

/// A detail or a form that opens over the page: a coloured bar that stays in
/// place, a scrolling body whose rows overlap it, and an optional [footer].
class SalesSheet extends StatelessWidget {
  const SalesSheet({
    required this.block,
    required this.title,
    required this.closeLabel,
    required this.onClose,
    required this.children,
    this.subtitle,
    this.below,
    this.header = const [],
    this.footer,
    super.key,
  });
  final JentraBlock block;
  final String title, closeLabel;
  final String? subtitle;
  final VoidCallback? onClose;

  /// Stays under the title, such as the steps of a form.
  final Widget? below;

  /// Scrolls with the rows, on the same colour as the bar.
  final List<Widget> header, children;
  final Widget? footer;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ColoredBox(
        color: context.jentraBlocks.fill(block),
        child: SafeArea(
          bottom: false,
          child: JentraBlockScope(
            block: block,
            child: Builder(
              builder: (context) => Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 8, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Semantics(
                                header: true,
                                child: Text(
                                  title,
                                  textScaler: context.jentraHeadingScaler,
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineSmall,
                                ),
                              ),
                              if (subtitle != null)
                                Text(
                                  subtitle!,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: JentraBlockColors.on(block),
                                      ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: closeLabel,
                          onPressed: onClose,
                          color: JentraBlockColors.on(block),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    ?below,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      Expanded(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (header.isNotEmpty)
                JentraBlockHeader(block: block, children: header),
              JentraBlockOverlap(
                block: block,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: children,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      if (footer != null)
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: footer,
          ),
        ),
    ],
  );
}

/// The buttons of a sheet: under each other on a phone, side by side when wide.
class SalesActions extends StatelessWidget {
  const SalesActions(this.children, {super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => box.maxWidth < 560
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: children,
          )
        : Wrap(spacing: 12, runSpacing: 12, children: children),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {this.action, this.inPanel = true, super.key});
  final String text;
  final Widget? action;

  /// False when the title stands on the page, above the rows it names.
  final bool inPanel;
  @override
  Widget build(BuildContext context) => Padding(
    padding: inPanel
        ? const EdgeInsets.only(bottom: 10)
        : const EdgeInsets.fromLTRB(8, 12, 0, 2),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 4,
      children: [
        Semantics(
          header: true,
          child: Text(text, style: Theme.of(context).textTheme.titleLarge),
        ),
        ?action,
      ],
    ),
  );
}

/// A status as an icon and words, so colour is never the only signal.
class StatusPill extends StatelessWidget {
  const StatusPill(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) {
    final colors = context.jentraColors;
    final positive = ['Accepted', 'Approved', 'Completed'].contains(text);
    final attention =
        text.contains('review') ||
        text.contains('Review') ||
        text.contains('Awaiting') ||
        text.contains('Partial');
    final ink = positive
        ? colors.success
        : attention
        ? colors.warning
        : colors.textPrimary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          positive
              ? Icons.check_circle_outline_rounded
              : attention
              ? Icons.hourglass_top_rounded
              : text.contains('draft')
              ? Icons.edit_note_rounded
              : Icons.radio_button_unchecked_rounded,
          size: 18,
          color: ink,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: ink),
          ),
        ),
      ],
    );
  }
}

/// "Label: value" in one line of text, with the value standing out.
class SalesFact extends StatelessWidget {
  const SalesFact(
    this.label,
    this.value, {
    this.icon,
    this.large = false,
    super.key,
  });
  final String label, value;
  final IconData? icon;
  final bool large;
  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final words = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$label: ',
            style: TextStyle(color: context.jentraColors.textSecondary),
          ),
          TextSpan(
            text: value,
            style: large
                ? text.titleLarge
                : const TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: icon == null
          ? words
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 20, color: context.jentraColors.textSecondary),
                const SizedBox(width: 10),
                Expanded(child: words),
              ],
            ),
    );
  }
}

/// A money amount with its label on one line. It shrinks before it is cut off.
class SalesAmount extends StatelessWidget {
  const SalesAmount(this.label, this.amount, {this.size = 40, super.key});
  final String label, amount;
  final double size;
  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: '$label  ', style: text.labelLarge),
            TextSpan(
              text: amount,
              style: text.displayLarge?.copyWith(
                fontSize: size,
                letterSpacing: -size / 28,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        maxLines: 1,
      ),
    );
  }
}

/// The first letters of a customer on a navy square.
class SalesInitials extends StatelessWidget {
  const SalesInitials(
    this.initials, {
    this.size = 48,
    this.accent = false,
    super.key,
  });
  final String initials;
  final double size;

  /// Lime letters, for a square that stands on a lime block.
  final bool accent;

  static String of(String name) => name
      .trim()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .take(2)
      .map((word) => word.characters.first)
      .join()
      .toUpperCase();
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: context.jentraBlocks.fill(JentraBlock.navy),
        borderRadius: BorderRadius.circular(size * .32),
      ),
      child: Text(
        initials,
        textScaler: TextScaler.noScaling,
        style: Theme.of(context).textTheme.titleLarge?.copyWith(
          color: accent ? JentraBlockColors.lime : Colors.white,
          fontSize: size * .36,
        ),
      ),
    ),
  );
}

class CustomerAvatar extends StatelessWidget {
  const CustomerAvatar(
    this.customer, {
    this.size = 48,
    this.accent = false,
    super.key,
  });
  final SalesCustomer customer;
  final double size;
  final bool accent;
  @override
  Widget build(BuildContext context) =>
      SalesInitials(customer.initials, size: size, accent: accent);
}

/// A row that opens something, with a square in the colour of its job.
class SalesLink extends StatelessWidget {
  const SalesLink({
    required this.title,
    required this.onTap,
    this.subtitle,
    this.leading,
    this.icon,
    this.block,
    this.trailing = const Icon(Icons.chevron_right_rounded, size: 24),
    this.selected = false,
    super.key,
  });
  final String title;
  final String? subtitle;
  final Widget? leading;
  final IconData? icon;
  final JentraBlock? block;
  final Widget trailing;
  final bool selected;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: SalesPanel(
      padding: const EdgeInsets.all(12),
      color: selected ? context.jentraColors.infoSurface : null,
      onTap: onTap,
      child: Row(
        children: [
          leading ??
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: block == null
                      ? context.jentraColors.neutralSurface
                      : context.jentraBlocks.fill(block!),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  icon,
                  size: 24,
                  color: block == null
                      ? context.jentraColors.textPrimary
                      : JentraBlockColors.on(block!),
                ),
              ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                if (subtitle != null)
                  Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: 8),
          trailing,
        ],
      ),
    ),
  );
}

class ProductIcon extends StatelessWidget {
  const ProductIcon(this.product, {this.size = 56, super.key});
  final SalesProduct product;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Icon(
      switch (product.symbol) {
        'mug' => Icons.coffee_outlined,
        'flask' => Icons.water_drop_outlined,
        'towel' => Icons.dry_cleaning_outlined,
        'basket' => Icons.shopping_basket_outlined,
        'desk' => Icons.desk_outlined,
        _ => Icons.weekend_outlined,
      },
      size: size * .5,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}

class SalesNotice extends StatelessWidget {
  const SalesNotice(
    this.text, {
    this.icon = Icons.info_outline,
    this.warning = false,
    super.key,
  });
  final String text;
  final IconData icon;
  final bool warning;
  @override
  Widget build(BuildContext context) {
    final colors = context.jentraColors;
    final ink = warning ? colors.warning : colors.info;
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: warning ? colors.warningSurface : colors.infoSurface,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 22, color: ink),
            const SizedBox(width: 12),
            Expanded(
              child: Text(text, style: TextStyle(color: ink)),
            ),
          ],
        ),
      ),
    );
  }
}

class SalesEmpty extends StatelessWidget {
  const SalesEmpty(this.title, this.message, {this.action, super.key});
  final String title, message;
  final Widget? action;
  @override
  Widget build(BuildContext context) => SalesPanel(
    padding: const EdgeInsets.fromLTRB(24, 28, 24, 28),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.search_off_rounded,
          size: 44,
          color: context.jentraColors.textSecondary,
        ),
        const SizedBox(height: 14),
        Text(
          title,
          style: Theme.of(context).textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 6),
        Text(message, textAlign: TextAlign.center),
        if (action != null) ...[const SizedBox(height: 18), action!],
      ],
    ),
  );
}

void salesToast(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );

Future<T?> salesDialog<T>(BuildContext context, Widget child) {
  // Opened from the app itself: a dialog that is opened from a coloured block
  // must not take over that block's text colours.
  final app = Navigator.of(context, rootNavigator: true).context;
  // A full-screen sheet paints its own colour behind the status bar.
  final phone = MediaQuery.sizeOf(context).width < 620;
  // Turning the phone changes the frame below. The key moves the open form to
  // the new frame, so what was typed stays.
  final content = KeyedSubtree(key: GlobalKey(), child: child);
  return showDialog<T>(
    context: app,
    useSafeArea: !phone,
    builder: (context) => MediaQuery.sizeOf(context).width < 620
        ? Dialog.fullscreen(
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            child: content,
          )
        : Dialog(
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960, maxHeight: 860),
              child: content,
            ),
          ),
  );
}
