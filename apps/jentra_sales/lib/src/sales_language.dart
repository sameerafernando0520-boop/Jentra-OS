import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'sales_translations.dart';

/// A message may end with the reference of the saved command it is about.
final _reference = RegExp(r'^(.+) Reference (\S+)\.$');

String salesText(String language, String source) {
  final copy = salesTranslations[source];
  if (copy == null) {
    final parts = _reference.firstMatch(source);
    if (parts == null || !salesTranslations.containsKey(parts[1])) {
      return source;
    }
    return '${salesText(language, parts[1]!)} '
        '${salesText(language, 'Reference')} ${parts[2]}.';
  }
  return switch (language) {
    'si' => copy.$1,
    'ta' => copy.$2,
    _ => source,
  };
}

extension SalesText on BuildContext {
  String sales(String source) =>
      salesText(Localizations.localeOf(this).languageCode, source);

  String salesState(Object? state) => sales(switch (state) {
    'submitted' => 'Awaiting company review',
    'approved' => 'Approved',
    'accepted' => 'Accepted',
    'rejected' => 'Rejected',
    'draft' => 'Draft',
    'confirmed' => 'Confirmed',
    'delivered' || 'fulfilled' => 'Delivered',
    'cancelled' => 'Cancelled',
    'completed' || 'closed' => 'Completed',
    'email_link_pending' => 'Awaiting a customer email link',
    'not_requested' => 'No response requested',
    'pending' => 'Response pending',
    'expired' || 'superseded' || 'revoked' => 'Request a fresh link',
    _ => 'Contact your company',
  });
}

class SalesLocalizedApp extends StatefulWidget {
  const SalesLocalizedApp({
    required this.home,
    required this.title,
    required this.theme,
    this.darkTheme,
    this.themeMode = ThemeMode.system,
    super.key,
  });
  final String title;
  final Widget home;
  final ThemeData theme;
  final ThemeData? darkTheme;
  final ThemeMode themeMode;
  @override
  State<SalesLocalizedApp> createState() => _SalesLocalizedAppState();
}

class _SalesLocalizedAppState extends State<SalesLocalizedApp> {
  Locale? locale;
  void changeLanguage(String code) => setState(() => locale = Locale(code));

  @override
  Widget build(BuildContext context) => MaterialApp(
    locale: locale,
    title: widget.title,
    debugShowCheckedModeBanner: false,
    supportedLocales: const [Locale('en'), Locale('si'), Locale('ta')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: widget.home,
    theme: widget.theme,
    darkTheme: widget.darkTheme,
    themeMode: widget.themeMode,
  );
}

class SalesLanguageMenu extends StatelessWidget {
  const SalesLanguageMenu({this.color, super.key});
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final app = context.findAncestorStateOfType<_SalesLocalizedAppState>();
    if (app == null) return const SizedBox.shrink();
    return PopupMenuButton<String>(
      tooltip: context.sales('Language'),
      initialValue: Localizations.localeOf(context).languageCode,
      iconColor: color,
      icon: const Icon(Icons.language),
      onSelected: (code) => app.changeLanguage(code),
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'en', child: Text('English')),
        PopupMenuItem(value: 'si', child: Text('සිංහල')),
        PopupMenuItem(value: 'ta', child: Text('தமிழ்')),
      ],
    );
  }
}
