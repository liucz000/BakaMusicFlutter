import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../rust/bridge.dart';
import '../../ui/adaptive/adaptive_dialog.dart';
import '../../widgets/baka_card.dart';

class PluginNetworkDialog extends StatefulWidget {
  const PluginNetworkDialog({
    super.key,
    required this.show,
    required this.onDismiss,
  });
  final bool show;
  final VoidCallback onDismiss;

  @override
  State<PluginNetworkDialog> createState() => _PluginNetworkDialogState();
}

class _PluginNetworkDialogState extends State<PluginNetworkDialog> {
  final bridge = RustBridge.instance;
  late final proxy = TextEditingController(text: bridge.pluginProxyUrl);
  late bool probe = bridge.pluginProbeMedia;
  bool saving = false;
  String? error;

  @override
  void didUpdateWidget(covariant PluginNetworkDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.show && !oldWidget.show) {
      proxy.text = bridge.pluginProxyUrl;
      probe = bridge.pluginProbeMedia;
      error = null;
    }
  }

  @override
  void dispose() {
    proxy.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    FocusScope.of(context).unfocus();
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await bridge.configurePluginNetwork(
        proxyUrl: proxy.text,
        probeMedia: probe,
      );
      if (mounted) widget.onDismiss();
    } catch (e) {
      if (mounted) {
        setState(() {
          error =
              e is RustBridgeException &&
                  e.message.contains('Invalid 插件 proxy URL')
              ? tr('请填写有效的代理地址，以 http:// 或 https:// 开头。')
              : tr('设置未保存，请重试。');
        });
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    return AdaptiveOverlayDialog(
      show: widget.show,
      title: tr('插件网络设置'),
      summary: tr('应用于插件的网络请求和媒体链接探测'),
      onDismissRequest: () {
        if (!saving) widget.onDismiss();
      },
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BakaCard(
            insideMargin: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MiuixTextField(
                  controller: proxy,
                  enabled: !saving,
                  label: tr('代理地址'),
                  singleLine: true,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => save(),
                ),
                const SizedBox(height: 10),
                Text(
                  tr('通常无需填写；使用代理时，填入代理服务提供的地址。'),
                  style: theme.textStyles.footnote1.copyWith(
                    color: theme.colors.onSurfaceVariantSummary,
                  ),
                ),
                const SizedBox(height: 12),
                const MiuixHorizontalDivider(),
                MiuixSwitchPreference(
                  insideMargin: const EdgeInsets.symmetric(vertical: 16),
                  title: tr('媒体地址探测'),
                  summary: tr(
                    '播放前验证媒体链接是否返回 HTTP 200/206；状态异常时会重新获取一次同音质链接，可能增加少量等待时间。',
                  ),
                  value: probe,
                  enabled: !saving,
                  onChanged: (v) => setState(() => probe = v),
                ),
              ],
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  error!,
                  style: TextStyle(color: theme.colors.error),
                ),
              ),
            ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: MiuixTextButton(
                  tr('取消'),
                  onPressed: saving ? null : widget.onDismiss,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: MiuixButton(
                  onPressed: saving ? null : save,
                  colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                  child: Text(saving ? tr('正在保存') : tr('保存')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
