import 'package:flutter/material.dart';
import 'package:jentra_design_system/jentra_design_system.dart';

import '../l10n/employee_strings.dart';

class EmployeeHeading extends StatelessWidget {
  const EmployeeHeading(this.text, {this.large = false, super.key});
  final String text;
  final bool large;
  @override
  Widget build(BuildContext context) => large
      ? JentraBlockHeading(text)
      : Semantics(
          header: true,
          child: Text(text, style: Theme.of(context).textTheme.titleLarge),
        );
}

class EmployeeMessage extends StatelessWidget {
  const EmployeeMessage({
    required this.title,
    this.message,
    this.icon = Icons.info_outline,
    this.warning = false,
    this.error = false,
    this.action,
    super.key,
  });
  final String title;
  final String? message;
  final IconData icon;
  final bool warning, error;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    final colors = context.jentraColors;
    final ink = error
        ? colors.danger
        : warning
        ? colors.warning
        : colors.info;
    final fill = error
        ? colors.dangerSurface
        : warning
        ? colors.warningSurface
        : colors.infoSurface;
    return Semantics(
      container: true,
      liveRegion: error,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: ink, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.labelLarge
                        ?.copyWith(color: ink, fontSize: 15),
                  ),
                ),
              ],
            ),
            if (message != null) ...[
              const SizedBox(height: 8),
              Text(
                message!,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: ink),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 12), action!],
          ],
        ),
      ),
    );
  }
}

/// A row that opens something. [block] shows which job it belongs to.
class EmployeeActionTile extends StatelessWidget {
  const EmployeeActionTile({
    required this.title,
    required this.icon,
    required this.onTap,
    this.subtitle,
    this.block,
    super.key,
  });
  final String title;
  final String? subtitle;
  final IconData icon;
  final JentraBlock? block;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: context.jentraColors.panel,
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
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
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right_rounded, size: 24),
              const SizedBox(width: 4),
            ],
          ],
        ),
      ),
    ),
  );
}

enum _Tone { plain, good, waiting, stopped }

class EmployeeStatus extends StatelessWidget {
  const EmployeeStatus(
    this.label, {
    this.icon = Icons.info_outline,
    bool warning = false,
    super.key,
  }) : _tone = warning ? _Tone.waiting : _Tone.plain;

  const EmployeeStatus._(this.label, this.icon, this._tone);

  /// The words, icon and colour of a record status sent by the server.
  factory EmployeeStatus.record(String status, EmployeeStrings strings) {
    final (icon, tone) = switch (status) {
      'approved' ||
      'acknowledged' ||
      'resolved' => (Icons.check_circle_outline_rounded, _Tone.good),
      'pending_evidence' ||
      'cancellation_requested' ||
      'mixed' ||
      'reviewed' ||
      'in_progress' => (Icons.hourglass_top_rounded, _Tone.waiting),
      'created' || 'draft' => (Icons.edit_note_rounded, _Tone.waiting),
      'rejected' || 'declined' => (Icons.highlight_off_rounded, _Tone.stopped),
      'cancelled' ||
      'withdrawn' ||
      'closed' => (Icons.do_not_disturb_on_outlined, _Tone.plain),
      'submitted' => (Icons.schedule_send_outlined, _Tone.plain),
      'open' => (Icons.forum_outlined, _Tone.plain),
      _ => (Icons.info_outline, _Tone.plain),
    };
    return EmployeeStatus._(strings(status), icon, tone);
  }

  final String label;
  final IconData icon;
  final _Tone _tone;
  @override
  Widget build(BuildContext context) {
    final colors = context.jentraColors;
    final ink = switch (_tone) {
      _Tone.good => colors.success,
      _Tone.waiting => colors.warning,
      _Tone.stopped => colors.danger,
      _Tone.plain => colors.textPrimary,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: ink),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: ink),
          ),
        ),
      ],
    );
  }
}

/// The scrolling body of a page. With a [block] the page starts with a header in
/// that job's colour, holding the [title] and [header], and its rows overlap it.
class EmployeePageBody extends StatelessWidget {
  const EmployeePageBody({
    required this.children,
    this.onRefresh,
    this.block,
    this.title,
    this.header = const [],
    super.key,
  });
  final List<Widget> children;
  final Future<void> Function()? onRefresh;
  final JentraBlock? block;
  final String? title;
  final List<Widget> header;
  @override
  Widget build(BuildContext context) {
    final block = this.block;
    // The floating bar covers the end of the page, so scroll past it.
    final end = MediaQuery.paddingOf(context).bottom + 24;
    final scroll = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: block == null
          ? EdgeInsets.fromLTRB(12, 8, 12, end)
          : EdgeInsets.only(bottom: end),
      children: block == null
          ? _spaced(children)
          : [
              JentraBlockHeader(block: block, title: title, children: header),
              JentraBlockOverlap(
                block: block,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _spaced(children),
                  ),
                ),
              ),
            ],
    );
    return onRefresh == null
        ? scroll
        : RefreshIndicator(onRefresh: onRefresh!, child: scroll);
  }

  static List<Widget> _spaced(List<Widget> children) => [
    for (var i = 0; i < children.length; i++) ...[
      if (i > 0) const SizedBox(height: 8),
      children[i],
    ],
  ];
}

/// Text that sits on the page itself, lined up with the text inside rows.
class EmployeeInset extends StatelessWidget {
  const EmployeeInset({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.fromLTRB(8, 8, 8, 2), child: child);
}
