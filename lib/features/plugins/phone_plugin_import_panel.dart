import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../l10n/app_locale.dart';
import '../../plugins/phone_plugin_import.dart';

/// A receiver exists only while this foreground tab is mounted.
class PhonePluginImportPanel extends StatefulWidget {
  const PhonePluginImportPanel({
    super.key,
    required this.client,
    required this.onImported,
    this.kind = 'auto',
  });

  final PhonePluginImportClient client;
  final VoidCallback onImported;
  final String kind;

  @override
  State<PhonePluginImportPanel> createState() => _PhonePluginImportPanelState();
}

class _PhonePluginImportPanelState extends State<PhonePluginImportPanel>
    with WidgetsBindingObserver {
  Timer? _timer;
  Future<void>? _polling;
  PhoneImportStatus? _status;
  PhoneImportPreview? _preview;
  String? _error;
  int _generation = 0;
  int _address = 0;
  bool _busy = false;
  bool _active = false;

  bool _current(int generation) =>
      mounted && _active && generation == _generation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }

  Future<void> _stopClient() async {
    try {
      await widget.client.stop();
    } catch (_) {
      // Receiver cleanup must never expose native diagnostics to the UI.
    }
  }

  void _stop() {
    _active = false;
    _generation++;
    _timer?.cancel();
    _timer = null;
    unawaited(_stopClient());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _stop();
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
          _preview = null;
          _error = tr('手机导入已暂停，请重新开启。');
        });
      }
    }
  }

  Future<void> _start() async {
    if (_busy) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    final generation = ++_generation;
    _active = true;
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
      _preview = null;
      _address = 0;
    });
    try {
      final status = await widget.client.start();
      if (!_current(generation)) {
        // A native start can finish after the sheet has already disappeared.
        if (!_active) await _stopClient();
        return;
      }
      setState(() {
        _busy = false;
        _status = status;
      });
      _continueOrExpire(generation);
    } catch (_) {
      if (_current(generation)) _fail();
    }
  }

  bool get _expired =>
      _status != null &&
      (_status!.expiresInSeconds <= 0 ||
          const {
            'expired',
            'stopped',
            'disconnected',
            'closed',
          }.contains(_status!.state));

  void _fail() {
    _stop();
    setState(() {
      _busy = false;
      _status = null;
      _preview = null;
      _error = tr('无法连接手机导入，请检查局域网后重试。');
    });
  }

  void _schedule(int generation) {
    _timer?.cancel();
    if (!_current(generation) || _expired) return;
    _timer = Timer(const Duration(seconds: 1), () {
      _polling = _poll(generation);
      unawaited(_polling);
    });
  }

  void _continueOrExpire(int generation) {
    if (_expired) {
      _stop();
      setState(() {
        _busy = false;
        _preview = null;
      });
    } else {
      _schedule(generation);
    }
  }

  Future<void> _poll(int generation) async {
    try {
      final status = await widget.client.poll();
      if (!_current(generation)) return;
      setState(() => _status = status);
      _continueOrExpire(generation);
    } catch (_) {
      if (_current(generation)) _fail();
    } finally {
      _polling = null;
    }
  }

  Future<void> _review() async {
    final submission = _status?.submissionId;
    if (_busy || submission == null) return;
    final generation = ++_generation;
    _timer?.cancel();
    setState(() => _busy = true);
    try {
      await _polling;
      if (!_current(generation)) return;
      final preview = await widget.client.preview(
        submission,
        kind: widget.kind,
      );
      if (!_current(generation)) return;
      setState(() {
        _preview = preview;
        _busy = false;
      });
      _schedule(generation);
    } catch (_) {
      if (_current(generation)) _fail();
    }
  }

  Future<void> _reject() async {
    final submission = _status?.submissionId;
    if (_busy || submission == null) return;
    final generation = ++_generation;
    _timer?.cancel();
    setState(() => _busy = true);
    try {
      await _polling;
      if (!_current(generation)) return;
      await widget.client.reject(submission);
      if (!_current(generation)) return;
      final status = await widget.client.poll();
      if (!_current(generation)) return;
      setState(() {
        _status = status;
        _preview = null;
        _busy = false;
      });
      _continueOrExpire(generation);
    } catch (_) {
      if (_current(generation)) _fail();
    }
  }

  Future<void> _install() async {
    final preview = _preview;
    if (_busy || preview == null) return;
    final generation = ++_generation;
    _timer?.cancel();
    setState(() => _busy = true);
    try {
      await _polling;
      if (!_current(generation)) return;
      await widget.client.install(preview);
      if (!_current(generation)) return;
      _stop();
      widget.onImported();
    } catch (_) {
      if (_current(generation)) _fail();
    }
  }

  String _safeHost(String value) {
    final uri = Uri.tryParse(value.contains('://') ? value : 'http://$value');
    return uri?.host ?? '';
  }

  String _metadata(String value) => value.replaceAll(
    RegExp(r'https?://\S+', caseSensitive: false),
    tr('链接已隐藏'),
  );

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final status = _status;
    final preview = _preview;
    final addresses = status?.addresses ?? const <PhoneImportAddress>[];
    final selected = addresses.isEmpty
        ? null
        : addresses[_address.clamp(0, addresses.length - 1)];
    final uri = selected == null ? null : Uri.tryParse(selected.url);
    final manual = uri == null
        ? ''
        : '${uri.scheme}://${uri.authority.split('@').last.split('?').first}';
    return FocusTraversalGroup(
      policy: ReadingOrderTraversalPolicy(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('用手机扫码，发送插件链接'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(tr('手机与本设备需连接同一 Wi-Fi、热点或局域网；电视也可使用网线连接。')),
          const SizedBox(height: 12),
          if (_error != null) Text(_error!),
          if (_expired) Text(tr('二维码已过期，请重新开启手机导入。')),
          if (!_active || _expired)
            FilledButton.icon(
              key: const ValueKey('phone-import-start'),
              onPressed: _busy ? null : _start,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(tr('开启手机导入')),
            )
          else if (preview != null) ...[
            Text(tr('确认要添加的插件')),
            for (final item in preview.items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  [
                    _metadata(item.name),
                    tr('作者：{0}', [_metadata(item.author)]),
                    tr('版本：{0}', [_metadata(item.version)]),
                    item.format == 'lx' ? tr('LX 音源') : 'V2',
                    item.kind == 'resolver' ? tr('播放解析') : tr('音乐插件'),
                  ].join('\n'),
                ),
              ),
            FilledButton(
              key: const ValueKey('phone-import-install'),
              onPressed: _busy ? null : _install,
              child: Text(tr('确认添加')),
            ),
            TextButton(
              onPressed: _busy ? null : _reject,
              child: Text(tr('取消')),
            ),
          ] else if (status?.submissionId != null) ...[
            Text(tr('收到来自 {0} 的插件链接', [_safeHost(status?.sourceHost ?? '')])),
            const SizedBox(height: 8),
            FilledButton(
              key: const ValueKey('phone-import-review'),
              onPressed: _busy ? null : _review,
              child: Text(tr('下载并查看')),
            ),
            TextButton(
              onPressed: _busy ? null : _reject,
              child: Text(tr('拒绝')),
            ),
          ] else if (selected != null) ...[
            if (addresses.length > 1)
              DropdownButtonFormField<int>(
                key: const ValueKey('phone-import-address'),
                initialValue: _address.clamp(0, addresses.length - 1),
                isExpanded: true,
                decoration: InputDecoration(labelText: tr('局域网地址')),
                items: [
                  for (var i = 0; i < addresses.length; i++)
                    DropdownMenuItem(
                      value: i,
                      child: Text(
                        '${_safeHost(addresses[i].url)} · ${_metadata(addresses[i].name)}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _address = value);
                },
              ),
            Center(
              child: Semantics(
                label: tr('手机导入二维码'),
                image: true,
                child: ExcludeSemantics(
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 12),
                    padding: const EdgeInsets.all(16),
                    color: Colors.white,
                    child: QrImageView(
                      data: selected.url,
                      size: 168,
                      padding: EdgeInsets.zero,
                      backgroundColor: Colors.white,
                      eyeStyle: const QrEyeStyle(
                        eyeShape: QrEyeShape.square,
                        color: Colors.black,
                      ),
                      dataModuleStyle: const QrDataModuleStyle(
                        dataModuleShape: QrDataModuleShape.square,
                        color: Colors.black,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SelectableText(manual),
            TextButton.icon(
              key: const ValueKey('phone-import-copy'),
              onPressed: () async {
                try {
                  await Clipboard.setData(ClipboardData(text: selected.url));
                } catch (_) {
                  if (mounted) setState(() => _error = tr('复制失败，请使用二维码。'));
                }
              },
              icon: const Icon(Icons.copy_rounded),
              label: Text(tr('复制手机访问链接')),
            ),
          ],
          if (_active && status != null && !_expired) ...[
            const SizedBox(height: 8),
            Text(tr('剩余 {0} 秒', [status.expiresInSeconds])),
          ],
          if (_busy) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
          ],
        ],
      ),
    );
  }
}
