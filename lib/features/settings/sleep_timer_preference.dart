import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../services/sleep_timer_service.dart';
import '../../widgets/baka_card.dart';
import 'sleep_timer_page.dart';

class SleepTimerSettingsSection extends StatelessWidget {
  const SleepTimerSettingsSection({super.key, this.service});
  final SleepTimerService? service;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MiuixSmallTitle(tr('睡眠定时')),
        BakaCard(
          insideMargin: EdgeInsets.zero,
          child: SleepTimerPreference(service: service),
        ),
      ],
    );
  }
}

class SleepTimerPreference extends StatelessWidget {
  const SleepTimerPreference({super.key, this.service});
  final SleepTimerService? service;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final timer = service ?? SleepTimerService.instance;
    return ListenableBuilder(
      listenable: timer,
      builder: (context, _) => MiuixArrowPreference(
        title: tr('定时停止'),
        summary: sleepTimerLabel(timer),
        enabled: !timer.busy,
        onClick: () => openSleepTimerPage(context, service: timer),
      ),
    );
  }
}
