import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../ui/shell/workspace_page_scaffold.dart';
import '../../l10n/strings.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../widgets/baka_card.dart';
import '../settings/appearance_preferences.dart';

/// Local settings never instantiate the legacy plugin/download settings owner.
class LocalSettingsPage extends StatefulWidget {
  const LocalSettingsPage({super.key, required this.onOpenLibrary});
  final VoidCallback onOpenLibrary;

  @override
  State<LocalSettingsPage> createState() => _LocalSettingsPageState();
}

class _LocalSettingsPageState extends State<LocalSettingsPage> {
  late final _package = PackageInfo.fromPlatform();
  bool _failed = false;

  @override
  Widget build(BuildContext context) => WorkspacePageScaffold(
    title: tr('设置'),
    subtitle: tr('让音乐更合心意'),
    content: (padding) => AdaptivePageBody(
      padding: padding,
      builder: (context, insets) => ListView(
        padding: insets + const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          BakaCard(
            child: MiuixArrowPreference(
              title: tr('曲库与文件'),
              summary: tr('音乐目录、扫描与来源状态'),
              onClick: widget.onOpenLibrary,
            ),
          ),
          const SizedBox(height: 16),
          MiuixSmallTitle(tr('外观')),
          AppearancePreferences(onError: () => setState(() => _failed = true)),
          if (_failed)
            BakaCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(tr('外观设置保存失败')),
              ),
            ),
          const SizedBox(height: 16),
          BakaCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: FutureBuilder<PackageInfo>(
                future: _package,
                builder: (context, snapshot) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('关于'),
                      style: MiuixTheme.of(context).textStyles.title3,
                    ),
                    const Text('BakaMusic'),
                    if (snapshot.hasData) Text(snapshot.data!.version),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
