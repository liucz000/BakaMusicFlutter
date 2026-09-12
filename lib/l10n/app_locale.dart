import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'strings.dart';
export 'strings.dart';

enum AppLanguage {
  system(null, '跟随系统'),
  simplified(
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
    '简体中文',
  ),
  traditional(
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    '繁體中文',
  ),
  english(Locale('en'), 'English');

  const AppLanguage(this.locale, this.label);
  final Locale? locale;
  final String label;
}

class AppLocale extends ChangeNotifier with WidgetsBindingObserver {
  AppLocale();
  static final instance = AppLocale();
  static const preferenceKey = 'app.language.v1';
  static const supportedLocales = [
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    Locale('en'),
  ];
  static const delegates = GlobalMaterialLocalizations.delegates;
  AppLanguage _language = AppLanguage.system;
  AppLanguage get language => _language;
  Locale? get locale => _language.locale;
  bool _observing = false;
  Future<void>? _pending;

  /// Explicit Chinese scripts take priority over region; unsupported system
  /// languages try the next preferred locale, then fall back to English.
  static Locale resolve(List<Locale>? locales, Iterable<Locale> supported) {
    for (final locale in locales ?? const <Locale>[]) {
      if (locale.languageCode == 'en') return supportedLocales[2];
      if (locale.languageCode == 'zh') {
        final traditional =
            locale.scriptCode == 'Hant' ||
            (locale.scriptCode != 'Hans' &&
                const ['TW', 'HK', 'MO'].contains(locale.countryCode));
        return supportedLocales[traditional ? 1 : 0];
      }
    }
    return supportedLocales[2];
  }

  Locale get effectiveLocale =>
      locale ??
      resolve(
        WidgetsBinding.instance.platformDispatcher.locales,
        supportedLocales,
      );

  void _refresh() {
    activeLanguage = effectiveLocale.toLanguageTag();
    notifyListeners();
  }

  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.get(preferenceKey);
    _language =
        AppLanguage.values.where((value) => value.name == stored).firstOrNull ??
        AppLanguage.system;
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    _refresh();
  }

  Future<void> update(AppLanguage language) {
    late final Future<void> operation;
    operation = (_pending?.catchError((Object _) {}) ?? Future<void>.value())
        .then((_) async {
          try {
            final prefs = await SharedPreferences.getInstance();
            if (!await prefs.setString(preferenceKey, language.name)) {
              throw StateError('Language preference was not saved');
            }
            _language = language;
            _refresh();
          } finally {
            if (identical(_pending, operation)) _pending = null;
          }
        });
    // Keep later writes running even when an earlier write fails.
    _pending = operation;
    operation.ignore();
    return operation;
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (_language == AppLanguage.system) _refresh();
  }

  /// Register each translated widget with Flutter's locale dependency, so
  /// retained routes and const children update without losing navigation state.
  static void watch(BuildContext context) {
    Localizations.maybeLocaleOf(context);
  }

  @override
  void dispose() {
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
