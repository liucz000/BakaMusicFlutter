import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';

/// Embedded in the shared appearance card, never a floating settings row.
class LanguagePreference extends StatefulWidget {
  const LanguagePreference({super.key});

  @override
  State<LanguagePreference> createState() => _LanguagePreferenceState();
}

class _LanguagePreferenceState extends State<LanguagePreference> {
  String? _error;

  Future<void> _select(int index) async {
    try {
      await AppLocale.instance.update(AppLanguage.values[index]);
      if (mounted) setState(() => _error = null);
    } catch (_) {
      if (mounted) setState(() => _error = '语言设置保存失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return ListenableBuilder(
      listenable: AppLocale.instance,
      builder: (context, _) => MiuixOverlayDropdownPreference(
        title: tr('语言'),
        summary: _error == null ? null : tr(_error!),
        items: [
          tr('跟随系统'),
          AppLanguage.simplified.label,
          AppLanguage.traditional.label,
          AppLanguage.english.label,
        ],
        selectedIndex: AppLocale.instance.language.index,
        onSelectedIndexChange: _select,
      ),
    );
  }
}
