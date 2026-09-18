import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../rust/bridge.dart';

class LxNetworkDialog extends StatefulWidget {
  const LxNetworkDialog({super.key});
  @override
  State<LxNetworkDialog> createState() => _LxNetworkDialogState();
}

class _LxNetworkDialogState extends State<LxNetworkDialog> {
  final bridge = RustBridge.instance;
  late final proxy = TextEditingController(text: bridge.lxProxyUrl);
  late bool probe = bridge.lxProbeMedia;
  bool saving = false;
  String? error;

  @override
  void dispose() {
    proxy.dispose();
    super.dispose();
  }

  Future<void> save() async {
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await bridge.configureLxNetwork(proxyUrl: proxy.text, probeMedia: probe);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: AlertDialog(
      title: Text(tr('LX 网络设置')),
      content: SingleChildScrollView(
        child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: proxy,
                  enabled: !saving,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: tr('HTTP(S) 代理地址'),
                    hintText: 'http://127.0.0.1:7890',
                  ),
                ),
                const SizedBox(height: 12),
                Text(tr('留空使用系统网络环境；仅影响 LX 请求、自动更新及地址探测。')),
                const Divider(),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('媒体地址探测')),
                  subtitle: Text(
                    tr('播放前验证 HTTP 200/206，失败时同音质最多尝试两次；仍受移动端超时预算限制。'),
                  ),
                  value: probe,
                  onChanged: saving ? null : (v) => setState(() => probe = v),
                ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        TextButton(onPressed: saving ? null : save, child: Text(tr('保存'))),
      ],
    ),
  );
}
