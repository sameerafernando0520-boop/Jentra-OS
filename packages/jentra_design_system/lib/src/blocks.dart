import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'theme.dart';
import 'tokens.dart';

/// "Blocks", the look of the Jentra mobile apps. Desktop does not use it.
///
/// Every job owns one solid colour, and that colour follows the person into the
/// job: attendance and orders are [blue], leave and visits [teal], pay and order
/// review [navy], the next step and people [lime], drafts and help [cyan].
enum JentraBlock { blue, teal, navy, lime, cyan }

@immutable
final class JentraBlockColors extends ThemeExtension<JentraBlockColors> {
  const JentraBlockColors._({
    required this.blue,
    required this.teal,
    required this.navy,
    required this.cyan,
  });

  static const ink = JentraColors.navy900;
  static const lime = Color(0xFFA6F26B);
  static const light = JentraBlockColors._(
    blue: Color(0xFF0058C2),
    teal: Color(0xFF00756C),
    navy: JentraColors.navy900,
    cyan: Color(0xFFBDEFF7),
  );
  static const dark = JentraBlockColors._(
    blue: Color(0xFF1E6FE0),
    teal: Color(0xFF00807A),
    navy: Color(0xFF16324D),
    cyan: Color(0xFF8FDDEA),
  );

  final Color blue;
  final Color teal;
  final Color navy;
  final Color cyan;

  Color fill(JentraBlock block) => switch (block) {
    JentraBlock.blue => blue,
    JentraBlock.teal => teal,
    JentraBlock.navy => navy,
    JentraBlock.lime => lime,
    JentraBlock.cyan => cyan,
  };

  static bool isBright(JentraBlock block) =>
      block == JentraBlock.lime || block == JentraBlock.cyan;

  /// Text and icons on a block. Every pair has a contrast of at least 4.5.
  static Color on(JentraBlock block) => isBright(block) ? ink : Colors.white;

  @override
  JentraBlockColors copyWith() => this;

  @override
  JentraBlockColors lerp(covariant JentraBlockColors? other, double t) =>
      other == null || t < .5 ? this : other;
}

extension JentraBlocksContext on BuildContext {
  JentraBlockColors get jentraBlocks =>
      Theme.of(this).extension<JentraBlockColors>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? JentraBlockColors.dark
          : JentraBlockColors.light);

  /// Labels no longer fit beside each other at this text size.
  bool get jentraLargeText => MediaQuery.textScalerOf(this).scale(14) > 20;

  /// Headings start large, so they grow less than body text. This keeps long
  /// Sinhala and Tamil words whole on a small phone.
  TextScaler get jentraHeadingScaler =>
      MediaQuery.textScalerOf(this).clamp(maxScaleFactor: 1.5);
}

/// A field outline that keeps the floating label inside the field, above the
/// text, because the field has a colour of its own.
class _BlockFieldBorder extends OutlineInputBorder {
  const _BlockFieldBorder({super.borderSide, super.borderRadius});

  @override
  bool get isOutline => false;

  @override
  _BlockFieldBorder copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
  }) => _BlockFieldBorder(
    borderSide: borderSide ?? this.borderSide,
    borderRadius: borderRadius ?? this.borderRadius,
  );

  @override
  _BlockFieldBorder scale(double t) => _BlockFieldBorder(
    borderSide: borderSide.scale(t),
    borderRadius: borderRadius * t,
  );

  _BlockFieldBorder _between(
    OutlineInputBorder a,
    OutlineInputBorder b,
    double t,
  ) => _BlockFieldBorder(
    borderSide: BorderSide.lerp(a.borderSide, b.borderSide, t),
    borderRadius: BorderRadius.lerp(a.borderRadius, b.borderRadius, t)!,
  );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) =>
      a is OutlineInputBorder ? _between(a, this, t) : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is OutlineInputBorder ? _between(this, b, t) : super.lerpTo(b, t);

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0,
    double gapPercentage = 0,
    TextDirection? textDirection,
  }) => super.paint(canvas, rect, textDirection: textDirection);
}

/// The shared mobile theme: flat rows on a cool canvas, big type, no outlines.
ThemeData jentraBlocksTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final base = dark ? JentraTheme.dark() : JentraTheme.light();
  final canvas = Color(dark ? 0xFF050D16 : 0xFFEEF3F8);
  final row = dark ? const Color(0xFF122437) : Colors.white;
  final field = Color(dark ? 0xFF1C344C : 0xFFE3EBF3);
  final ink = dark ? const Color(0xFFF4F8FC) : JentraBlockColors.ink;
  final muted = Color(dark ? 0xFFAFC1D1 : 0xFF4E6275);
  final link = Color(dark ? 0xFF8CC4FF : 0xFF0058C2);
  final line = Color(dark ? 0xFF2A435A : 0xFFDCE5EE);
  final strong = Color(dark ? 0xFF7F98AF : 0xFF6E8295);
  final button = dark ? JentraBlockColors.lime : JentraBlockColors.ink;
  final onButton = dark ? JentraBlockColors.ink : Colors.white;
  final semantic = base.extension<JentraSemanticColors>()!.copyWith(
    panel: row,
    panelElevated: field,
    border: line,
    borderStrong: strong,
    textPrimary: ink,
    textSecondary: muted,
    navigation: dark ? JentraBlockColors.dark.navy : JentraBlockColors.ink,
    action: link,
    focusRing: link,
    neutralSurface: field,
    success: Color(dark ? 0xFF7FE0C4 : 0xFF00695C),
    warning: Color(dark ? 0xFFFFCF80 : 0xFF8A4A00),
    warningSurface: Color(dark ? 0xFF3A2B0E : 0xFFFFE9BF),
    info: dark ? const Color(0xFFBDEFF7) : JentraBlockColors.ink,
    infoSurface: Color(dark ? 0xFF12394A : 0xFFD5F4F9),
  );
  final scheme = base.colorScheme.copyWith(
    primary: link,
    onPrimary: dark ? JentraBlockColors.ink : Colors.white,
    primaryContainer: semantic.infoSurface,
    onPrimaryContainer: semantic.info,
    surface: row,
    onSurface: ink,
    onSurfaceVariant: muted,
    surfaceContainerLowest: canvas,
    surfaceContainerLow: row,
    surfaceContainer: field,
    surfaceContainerHigh: row,
    surfaceContainerHighest: field,
    outline: strong,
    outlineVariant: line,
  );
  final type = base.textTheme.apply(bodyColor: ink, displayColor: ink);
  TextStyle? heavy(
    TextStyle? style,
    double size,
    double height,
    double spacing,
  ) => style?.copyWith(
    fontSize: size,
    height: height,
    fontWeight: FontWeight.w800,
    letterSpacing: spacing,
  );
  final text = type.copyWith(
    displayLarge: heavy(type.displayLarge, 64, 1.05, -2.4),
    headlineLarge: heavy(type.headlineLarge, 36, 1.12, -1.3),
    headlineMedium: heavy(type.headlineMedium, 28, 1.18, -.9),
    headlineSmall: heavy(type.headlineSmall, 23, 1.22, -.6),
    titleLarge: heavy(type.titleLarge, 20, 1.3, -.4),
    titleMedium: type.titleMedium?.copyWith(
      fontSize: 17,
      height: 1.35,
      fontWeight: FontWeight.w700,
      letterSpacing: -.1,
    ),
    bodyLarge: type.bodyLarge?.copyWith(fontSize: 16, height: 1.45),
    bodyMedium: type.bodyMedium?.copyWith(fontSize: 15, height: 1.45),
    bodySmall: type.bodySmall?.copyWith(
      fontSize: 13,
      height: 1.4,
      color: muted,
    ),
    labelLarge: type.labelLarge?.copyWith(
      fontSize: 16,
      height: 1.3,
      fontWeight: FontWeight.w700,
      letterSpacing: 0,
    ),
    labelMedium: type.labelMedium?.copyWith(
      fontSize: 14,
      height: 1.35,
      fontWeight: FontWeight.w700,
      letterSpacing: 0,
    ),
  );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(18));
  OutlineInputBorder input(Color color, double width) => _BlockFieldBorder(
    borderRadius: BorderRadius.circular(18),
    borderSide: width == 0
        ? BorderSide.none
        : BorderSide(color: color, width: width),
  );
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: canvas,
    canvasColor: row,
    dividerColor: line,
    textTheme: text,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    extensions: [
      semantic,
      dark ? JentraBlockColors.dark : JentraBlockColors.light,
    ],
    iconTheme: IconThemeData(color: ink, size: 22),
    appBarTheme: AppBarTheme(
      backgroundColor: canvas,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      toolbarHeight: 60,
      titleTextStyle: text.titleMedium,
    ),
    cardTheme: CardThemeData(
      color: row,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 8),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    dialogTheme: base.dialogTheme.copyWith(
      backgroundColor: row,
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: row,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    dividerTheme: DividerThemeData(color: line, thickness: 1, space: 1),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: link,
      linearTrackColor: field,
    ),
    chipTheme: base.chipTheme.copyWith(
      showCheckmark: false,
      backgroundColor: row,
      selectedColor: button,
      labelStyle: text.labelMedium?.copyWith(
        color: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected) ? onButton : ink,
        ),
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      side: BorderSide.none,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      isDense: false,
      // Sinhala and Tamil messages need more than one line on a phone.
      errorMaxLines: 6,
      filled: true,
      fillColor: field,
      hintStyle: text.bodyMedium?.copyWith(color: muted),
      labelStyle: text.bodyMedium?.copyWith(color: muted),
      floatingLabelStyle: text.bodyMedium?.copyWith(color: link),
      prefixIconColor: muted,
      suffixIconColor: muted,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      constraints: const BoxConstraints(minHeight: 60),
      border: input(strong, 0),
      enabledBorder: input(strong, 0),
      disabledBorder: input(line, 0),
      focusedBorder: input(link, 2),
      errorBorder: input(semantic.danger, 1.5),
      focusedErrorBorder: input(semantic.danger, 2),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: _filled(button, onButton, line, muted, link, text.labelLarge),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 52),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        backgroundColor: field,
        foregroundColor: ink,
        disabledForegroundColor: muted,
        textStyle: text.labelLarge,
        shape: shape,
      ).copyWith(side: _focusSide(link)),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        foregroundColor: link,
        textStyle: text.labelLarge?.copyWith(fontSize: 15),
        shape: shape,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: dark ? JentraBlockColors.dark.navy : ink,
      contentTextStyle: text.bodyMedium?.copyWith(color: Colors.white),
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: shape,
    ),
  );
}

WidgetStateProperty<BorderSide?> _focusSide(Color color) =>
    WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? BorderSide(color: color, width: 2)
          : BorderSide.none,
    );

ButtonStyle _filled(
  Color fill,
  Color on,
  Color disabledFill,
  Color disabledInk,
  Color focus,
  TextStyle? text,
) => FilledButton.styleFrom(
  minimumSize: const Size(0, 56),
  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
  backgroundColor: fill,
  foregroundColor: on,
  disabledBackgroundColor: disabledFill,
  disabledForegroundColor: disabledInk,
  textStyle: text,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
).copyWith(side: _focusSide(focus));

/// Gives everything inside a block readable text, icons and buttons.
class JentraBlockScope extends StatelessWidget {
  const JentraBlockScope({required this.block, required this.child, super.key});
  final JentraBlock block;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final on = JentraBlockColors.on(block);
    final bright = JentraBlockColors.isBright(block);
    final text = theme.textTheme.apply(bodyColor: on, displayColor: on);
    return Theme(
      data: theme.copyWith(
        textTheme: text,
        iconTheme: theme.iconTheme.copyWith(color: on),
        progressIndicatorTheme: ProgressIndicatorThemeData(
          color: on,
          linearTrackColor: on.withValues(alpha: .24),
        ),
        extensions: [
          context.jentraBlocks,
          context.jentraColors.copyWith(
            textPrimary: on,
            textSecondary: on,
            action: on,
            success: on,
            warning: on,
            danger: on,
          ),
        ],
        filledButtonTheme: FilledButtonThemeData(
          style: _filled(
            bright ? JentraBlockColors.ink : JentraBlockColors.lime,
            bright ? Colors.white : JentraBlockColors.ink,
            on.withValues(alpha: .16),
            on.withValues(alpha: .8),
            on,
            text.labelLarge,
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: theme.textButtonTheme.style?.copyWith(
            foregroundColor: WidgetStatePropertyAll(on),
          ),
        ),
      ),
      child: IconTheme.merge(
        data: IconThemeData(color: on),
        child: DefaultTextStyle(
          style: text.bodyMedium ?? TextStyle(color: on),
          child: child,
        ),
      ),
    );
  }
}

/// A solid tile. Its oversized [icon] has space of its own at the end of the
/// tile, or beside [label] when there is one, so it never sits under text.
class JentraBlockTile extends StatelessWidget {
  const JentraBlockTile({
    required this.block,
    required this.child,
    this.label,
    this.icon,
    this.iconSize = 72,
    this.onTap,
    this.padding = const EdgeInsets.fromLTRB(20, 18, 20, 18),
    this.radius = 28,
    super.key,
  });
  final JentraBlock block;
  final Widget child;
  final Widget? label;
  final IconData? icon;
  final double iconSize;
  final VoidCallback? onTap;
  final EdgeInsets padding;
  final double radius;

  Widget _picture({required bool top}) => ExcludeSemantics(
    child: SizedBox(
      width: iconSize * .84,
      height: iconSize * .8,
      child: OverflowBox(
        alignment: top ? Alignment.bottomLeft : Alignment.topLeft,
        maxWidth: iconSize,
        maxHeight: iconSize,
        child: Icon(
          icon,
          size: iconSize,
          color: JentraBlockColors.on(block).withValues(alpha: .24),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Material(
    color: context.jentraBlocks.fill(block),
    borderRadius: BorderRadius.circular(radius),
    clipBehavior: Clip.antiAlias,
    child: JentraBlockScope(
      block: block,
      child: InkWell(
        onTap: onTap,
        focusColor: JentraBlockColors.on(block).withValues(alpha: .18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (label != null)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: padding.copyWith(bottom: 0),
                      child: label,
                    ),
                  ),
                  if (icon != null) _picture(top: true),
                ],
              ),
            Padding(
              padding: label == null ? padding : padding.copyWith(top: 4),
              child: child,
            ),
            if (label == null && icon != null)
              Align(
                alignment: Alignment.centerRight,
                child: _picture(top: false),
              ),
          ],
        ),
      ),
    ),
  );
}

/// The coloured top of a job screen. Follow it with a [JentraBlockOverlap].
class JentraBlockHeader extends StatelessWidget {
  const JentraBlockHeader({
    required this.block,
    this.title,
    this.children = const [],
    this.inset = 20,
    this.top = 4,
    super.key,
  });
  final JentraBlock block;
  final String? title;
  final List<Widget> children;
  final double inset, top;
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.jentraBlocks.fill(block),
    child: JentraBlockScope(
      block: block,
      child: Builder(
        builder: (context) => Padding(
          padding: EdgeInsets.fromLTRB(inset, top, inset, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title != null) JentraBlockHeading(title!),
              ...children,
            ],
          ),
        ),
      ),
    ),
  );
}

/// A large heading. When its longest word does not fit on one line, it gets
/// smaller instead of breaking the word, which matters most in Tamil.
class JentraBlockHeading extends StatelessWidget {
  const JentraBlockHeading(this.text, {this.style, super.key});
  final String text;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(
      context,
    ).style.merge(this.style ?? Theme.of(context).textTheme.headlineLarge);
    final scaler = context.jentraHeadingScaler;
    return Semantics(
      header: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final painter = TextPainter(
            text: TextSpan(
              text: text.trim().split(RegExp(r'\s+')).join('\n'),
              style: style,
            ),
            textDirection: Directionality.of(context),
            textScaler: scaler,
          )..layout();
          final longest = painter.width;
          painter.dispose();
          final fit = longest > box.maxWidth
              ? math.max(.6, box.maxWidth / longest * .98)
              : 1.0;
          return Text(
            text,
            textScaler: scaler,
            style: style.copyWith(
              fontSize: (style.fontSize ?? 14) * fit,
              letterSpacing: (style.letterSpacing ?? 0) * fit,
            ),
          );
        },
      ),
    );
  }
}

/// A field with its [label] above it, where the label can wrap. A label inside
/// the field has one line only, so large text would have to shrink or be cut
/// off. Give the field itself no label.
class JentraBlockField extends StatelessWidget {
  const JentraBlockField({required this.label, required this.child, super.key});
  final String label;
  final Widget child;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // Screen readers get the label with the field instead.
      ExcludeSemantics(
        child: Text(
          label,
          style: Theme.of(context).inputDecorationTheme.labelStyle,
        ),
      ),
      const SizedBox(height: 6),
      Semantics(label: label, child: child),
    ],
  );
}

/// Carries the header colour a little way down behind the first rows.
class JentraBlockOverlap extends StatelessWidget {
  const JentraBlockOverlap({
    required this.block,
    required this.child,
    super.key,
  });
  final JentraBlock block;
  final Widget child;
  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned(
        left: 0,
        right: 0,
        top: 0,
        height: 24,
        child: ColoredBox(color: context.jentraBlocks.fill(block)),
      ),
      child,
    ],
  );
}

/// The Jentra logo on a page or a block. On a block the lettering takes the
/// text colour, because its green end is too faint on a coloured background.
class JentraBlockLogo extends StatelessWidget {
  const JentraBlockLogo({this.block, this.size = 28, super.key});
  final JentraBlock? block;
  final double size;
  @override
  Widget build(BuildContext context) {
    final block = this.block;
    if (block == null) {
      return JentraBrandLockup(
        size: size,
        inverse: Theme.of(context).brightness == Brightness.dark,
      );
    }
    return Semantics(
      image: true,
      label: 'Jentra OS',
      excludeSemantics: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            JentraBrandMark(size: size),
            SizedBox(width: size * .3),
            ColorFiltered(
              colorFilter: ColorFilter.mode(
                JentraBlockColors.on(block),
                BlendMode.srcIn,
              ),
              child: JentraBrandWordmark(
                height: size * .57,
                inverse: !JentraBlockColors.isBright(block),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A calendar day as a small tile. Without a [block] it is a plain day.
class JentraBlockDay extends StatelessWidget {
  const JentraBlockDay({
    required this.day,
    required this.month,
    this.block,
    super.key,
  });
  final String day, month;
  final JentraBlock? block;
  @override
  Widget build(BuildContext context) {
    final ink = block == null
        ? context.jentraColors.textPrimary
        : JentraBlockColors.on(block!);
    return Container(
      constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: block == null
            ? context.jentraColors.neutralSurface
            : context.jentraBlocks.fill(block!),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            day,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: ink,
              fontSize: 22,
              height: 1.1,
            ),
          ),
          Text(
            month,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: ink,
              fontSize: 12,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// An app bar in the colour of a job, or in the canvas colour without one.
AppBar jentraBlockAppBar(
  BuildContext context, {
  JentraBlock? block,
  Widget? title,
  Widget? leading,
  List<Widget>? actions,
}) {
  if (block == null) {
    return AppBar(title: title, leading: leading, actions: actions);
  }
  final on = JentraBlockColors.on(block);
  return AppBar(
    backgroundColor: context.jentraBlocks.fill(block),
    foregroundColor: on,
    titleTextStyle: Theme.of(
      context,
    ).appBarTheme.titleTextStyle?.copyWith(color: on),
    title: title,
    leading: leading,
    actions: actions,
  );
}

@immutable
class JentraBlockDestination {
  const JentraBlockDestination({
    required this.icon,
    required this.label,
    this.key,
  });
  final IconData icon;
  final String label;
  final Key? key;
}

/// The floating navigation bar: a dark capsule with a lime pill on the current
/// page. The page ends above it, so a focused row or field is never hidden
/// behind the bar; a short fade softens that edge.
class JentraBlockNavigationBar extends StatelessWidget {
  const JentraBlockNavigationBar({
    required this.destinations,
    required this.selected,
    required this.onSelected,
    super.key,
  });
  final List<JentraBlockDestination> destinations;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final canvas = Theme.of(context).scaffoldBackgroundColor;
    final style = Theme.of(
      context,
    ).textTheme.labelMedium?.copyWith(fontSize: 12, height: 1.2);
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5);
    // Longer names get more room, so translated names fit a small phone.
    final room = [
      for (final (index, destination) in destinations.indexed)
        () {
          final painter = TextPainter(
            text: TextSpan(
              text: destination.label,
              style: style?.copyWith(fontWeight: FontWeight.w800),
            ),
            textDirection: Directionality.of(context),
            textScaler: scaler,
          )..layout();
          final width = painter.width;
          painter.dispose();
          return math.max(48, (width + (index == selected ? 26 : 12)).ceil());
        }(),
    ];
    // The gaps give way first. When the names still cannot fit whole, only the
    // current page shows its name.
    final width =
        math.min(
          560,
          MediaQuery.sizeOf(context).width -
              MediaQuery.paddingOf(context).horizontal,
        ) -
        36;
    final total = room.fold(0, (sum, value) => sum + value);
    final least = 48 * room.length;
    final compact = least > width || total > width * 1.12;
    // Every item keeps 48; only the room that a longer name adds gives way.
    final give = total > width ? (width - least) / (total - least) : 1;
    int share(int index) => 4800 + ((room[index] - 48) * 100 * give).floor();
    // A split-screen window can be too narrow for one row of full-size items.
    final perRow = math.max(1, math.min(room.length, width ~/ 48));

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(child: ColoredBox(color: canvas)),
        Positioned(
          top: -20,
          left: 0,
          right: 0,
          height: 20,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [canvas.withValues(alpha: 0), canvas],
                ),
              ),
            ),
          ),
        ),
        SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: 12),
          child: Center(
            heightFactor: 1,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 560),
              margin: const EdgeInsets.symmetric(horizontal: 12),
              child: Material(
                color: context.jentraColors.navigation,
                borderRadius: BorderRadius.circular(35),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (
                        var first = 0;
                        first < destinations.length;
                        first += perRow
                      )
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (
                                var i = first;
                                i < math.min(first + perRow, room.length);
                                i++
                              )
                                Expanded(
                                  flex: compact && i != selected
                                      ? 48
                                      : compact
                                      ? math.max(
                                          48,
                                          (width - 48 * (perRow - 1)).floor(),
                                        )
                                      : share(i),
                                  child: _BlockNavigationItem(
                                    destination: destinations[i],
                                    selected: i == selected,
                                    showLabel: !compact || i == selected,
                                    scaler: scaler,
                                    style: style,
                                    onTap: () => onSelected(i),
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _BlockNavigationItem extends StatelessWidget {
  const _BlockNavigationItem({
    required this.destination,
    required this.selected,
    required this.showLabel,
    required this.scaler,
    required this.style,
    required this.onTap,
  });
  final JentraBlockDestination destination;
  final bool selected, showLabel;
  final TextScaler scaler;
  final TextStyle? style;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final color = selected ? JentraBlockColors.ink : Colors.white;
    return Semantics(
      selected: selected,
      button: true,
      label: showLabel ? null : destination.label,
      child: InkWell(
        key: destination.key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(29),
        focusColor: Colors.white.withValues(alpha: .24),
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : JentraMotion.standard,
          constraints: const BoxConstraints(minHeight: 58),
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? JentraBlockColors.lime
                : JentraBlockColors.lime.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(29),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(destination.icon, size: 24, color: color),
              if (showLabel) ...[
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    destination.label,
                    maxLines: 1,
                    textScaler: scaler,
                    style: style?.copyWith(
                      color: color,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
