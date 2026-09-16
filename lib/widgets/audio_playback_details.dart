import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';

/// Separates source facts, intermediate PCM, observed sink configuration and
/// unverified physical output. Polling exists only while this sheet is visible.
class AudioPlaybackDetails extends StatefulWidget {
  const AudioPlaybackDetails({
    super.key,
    required this.source,
    required this.inspect,
  });
  final ValueListenable<Map<String, dynamic>> source;
  final Future<Map<String, dynamic>> Function() inspect;
  @override
  State<AudioPlaybackDetails> createState() => _AudioPlaybackDetailsState();
}

class _AudioPlaybackDetailsState extends State<AudioPlaybackDetails> {
  Map<String, dynamic> _native = const {};
  Timer? _timer;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    widget.source.addListener(_sourceChanged);
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  void _sourceChanged() {
    setState(() => _native = const {});
    _refresh();
  }

  Future<void> _refresh() async {
    if (_busy) return;
    _busy = true;
    final source = widget.source.value;
    try {
      final value = await widget.inspect();
      if (mounted && identical(source, widget.source.value)) {
        setState(() => _native = value);
      }
    } catch (_) {
      if (mounted) setState(() => _native = const {});
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.source.removeListener(_sourceChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final info = widget.source.value;
    final lines = <String>[
      if (info['sourceChannels'] != null)
        tr('源文件：{0} · {1} 声道 · {2} Hz', [
          '${info['codec'] ?? ''}'.toUpperCase(),
          info['sourceChannels'],
          info['sampleRate'],
        ]),
      if (info['sourceBits'] != null) tr('源位深：{0} bit', [info['sourceBits']]),
      if (info['layoutEvidence'] == 'unknown') tr('源布局未知；声道数不等于 7.1.4 认证'),
      if (info['layoutEvidence'] == 'provider-declared') tr('声道布局由插件声明，未独立验证'),
      if (info['layoutEvidence'] == 'codec-default') tr('声道布局采用编码格式默认排列'),
      tr('解码路径：{0}', [
        info['decoder'] == 'platform'
            ? tr('系统解码')
            : info['decoder'] ?? tr('尚未探测'),
      ]),
      if (info['pcmChannels'] != null)
        tr('中间 PCM：{0} 声道 · {1} bit', [info['pcmChannels'], info['pcmBits']]),
      if (info['processing'] == 'unknown-layout-equal-mix')
        tr('兼容混音：全部声道等权混为单声道，复制到左右输出；不保留空间定位'),
      if (info['processing'] == 'unknown-layout-discrete')
        tr('保留原始离散声道顺序；扬声器位置尚未确认'),
      if (_native['inputChannels'] is num &&
          (_native['inputChannels'] as num) > 0)
        tr('播放器输入：{0} · {1} 声道', [
          _native['inputMime'],
          _native['inputChannels'],
        ]),
      if (_native['decoder'] != null) tr('系统解码器：{0}', [_native['decoder']]),
      if (_native['trackInitialized'] == true)
        tr('AudioTrack 已配置：{0} 声道 · {1} Hz · {2}', [
          _native['sinkChannels'],
          _native['sinkSampleRate'],
          _encoding(_native['sinkEncoding']),
        ])
      else
        tr('AudioTrack 配置：尚无观测'),
      if (_native['trackInitialized'] == true &&
          _native['sinkEncoding'] == 2 &&
          _number(info['pcmBits'] ?? info['sourceBits']) > 16)
        tr('平台输出为 16 bit；高位深数据未逐位保留'),
      if (_native['trackInitialized'] == true &&
          _native['sinkChannels'] is num &&
          _number(info['pcmChannels'] ?? info['sourceChannels']) >
              (_native['sinkChannels'] as num))
        tr('平台输出声道数少于输入，已发生声道缩减'),
      if (_native['spatializerAvailable'] != null)
        tr('系统空间化能力：{0}；开关：{1}', [
          _native['spatializerAvailable'] == true ? tr('可用') : tr('不可用'),
          _native['spatializerEnabled'] == true ? tr('空间化开启') : tr('空间化关闭'),
        ]),
      tr('物理输出声道与实际空间化：未验证'),
      tr('音质名称、PCM 声道数与系统开关都不是空间输出证明'),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('当前播放链路'), style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            for (final line in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(line),
              ),
          ],
        ),
      ),
    );
  }

  num _number(Object? value) => value is num ? value : 0;

  String _encoding(Object? value) => switch (value) {
    2 => 'PCM 16 bit',
    3 => 'PCM 8 bit',
    4 => 'PCM float32',
    21 => 'PCM 24 bit',
    22 => 'PCM 32 bit',
    _ => tr('编码 {0}', [value]),
  };
}
