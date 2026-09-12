import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'desktop_lyric_service.dart';
import 'desktop_lyric_colors.dart';

/// Every option lives in the shared settings card, including recovery actions.
class DesktopLyricPreferences extends StatefulWidget {
  const DesktopLyricPreferences({super.key});
  @override
  State<DesktopLyricPreferences> createState() =>
      _DesktopLyricPreferencesState();
}

class _DesktopLyricPreferencesState extends State<DesktopLyricPreferences> {
  bool _showResetConfirmation = false;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final service = DesktopLyricService.instance;
    Future<void> patch(Map<String, dynamic> values) async {
      try {
        await service.update(values);
      } catch (_) {
        /* notifier shows error */
      }
    }

    return Column(
      children: [
        ValueListenableBuilder(
          valueListenable: service.settings,
          builder: (context, settings, _) => BakaCard(
            insideMargin: EdgeInsets.zero,
            child: Column(
              children: [
                MiuixSwitchPreference(
                  title: tr("桌面歌词"),
                  summary: tr("显示在其他应用上层 · 点击歌词调节，拖动移动"),
                  value: settings.enabled,
                  onChanged: (v) => patch({'enabled': v}),
                ),
                MiuixSwitchPreference(
                  title: tr("逐字歌词"),
                  value: settings.wordByWord,
                  onChanged: (v) => patch({'wordByWord': v}),
                ),
                MiuixSwitchPreference(
                  title: tr("锁定并穿透触摸"),
                  summary: tr("锁定后在这里关闭开关即可解锁"),
                  value: settings.locked,
                  enabled: settings.enabled,
                  onChanged: (v) => patch({'locked': v}),
                ),
                MiuixSwitchPreference(
                  title: tr("暂停时隐藏"),
                  value: settings.hideWhenPaused,
                  onChanged: (v) => patch({'hideWhenPaused': v}),
                ),
                MiuixSwitchPreference(
                  title: tr("显示翻译"),
                  value: settings.translation,
                  onChanged: (v) => patch({'translation': v}),
                ),
                MiuixSwitchPreference(
                  title: tr("显示罗马音"),
                  value: settings.romanization,
                  onChanged: (v) => patch({'romanization': v}),
                ),
                MiuixArrowPreference(
                  title: tr("重置歌词位置"),
                  summary: tr("移回屏幕上方并解除锁定"),
                  onClick: () async {
                    try {
                      await DesktopLyricService.channel.invokeMethod<void>(
                        'resetPosition',
                      );
                      await patch({'locked': false});
                    } catch (e) {
                      service.error.value = tr("位置重置失败：{0}", [e]);
                    }
                  },
                ),
                MiuixBasicComponent(
                  title: tr("歌词配色"),
                  bottomAction: DesktopLyricColors(
                    settings: settings,
                    onChanged: patch,
                    editable: true,
                  ),
                ),
                MiuixArrowPreference(
                  title: tr("恢复默认样式"),
                  summary: tr("字号 24 · 冰蓝色 · 90% 宽度"),
                  onClick: () => setState(() => _showResetConfirmation = true),
                ),
                ValueListenableBuilder(
                  valueListenable: service.error,
                  builder: (context, error, _) => error == null
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            error,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
        MiuixOverlayDialog(
          show: _showResetConfirmation,
          title: tr("恢复默认样式？"),
          summary: tr("将重置字号、歌词配色、背景颜色与透明度，并恢复为 90% 宽度。当前自定义样式将被覆盖。"),
          onDismissRequest: () =>
              setState(() => _showResetConfirmation = false),
          content: Row(
            children: [
              Expanded(
                child: MiuixTextButton(
                  tr("取消"),
                  onPressed: () =>
                      setState(() => _showResetConfirmation = false),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: MiuixButton(
                  colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                  onPressed: () {
                    setState(() => _showResetConfirmation = false);
                    patch({
                      'fontSize': 24,
                      'width': .9,
                      'opacity': .35,
                      'color': 0xFF8CE9FF,
                      'unsungColor': 0xFFFFFFFF,
                      'backgroundColor': 0xFF000000,
                    });
                  },
                  child: Text(tr("恢复默认")),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
