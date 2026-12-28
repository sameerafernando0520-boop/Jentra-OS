import 'package:flutter/material.dart';
import 'package:jentra_design_system/jentra_design_system.dart';

/// A flat row on the page.
class EmployeeSurface extends StatelessWidget {
  const EmployeeSurface({
    required this.child,
    this.padding = 16,
    this.tint = false,
    super.key,
  });
  final Widget child;
  final double padding;
  final bool tint;
  @override
  Widget build(BuildContext context) => Material(
    color: tint ? context.jentraColors.infoSurface : context.jentraColors.panel,
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: SizedBox(
      width: double.infinity,
      child: Padding(padding: EdgeInsets.all(padding), child: child),
    ),
  );
}

class EmployeeSectionHeader extends StatelessWidget {
  const EmployeeSectionHeader({
    required this.title,
    this.actionLabel,
    this.onAction,
    super.key,
  });
  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 10, 0, 2),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      children: [
        Semantics(
          header: true,
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
        if (onAction != null)
          TextButton(onPressed: onAction, child: Text(actionLabel ?? '')),
      ],
    ),
  );
}

/// A label with its value at the other end, or under it when space runs out.
class EmployeeFact extends StatelessWidget {
  const EmployeeFact(this.label, this.value, {super.key});
  final String label, value;
  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 16,
        runSpacing: 2,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: context.jentraColors.textSecondary),
          ),
          Text(
            value,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    ),
  );
}
