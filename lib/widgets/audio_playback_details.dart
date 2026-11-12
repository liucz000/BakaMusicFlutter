import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import '../ui/adaptive/adaptive_sheet.dart';

/// Shared by the quality picker and the landscape song information page.
Future<void> showAudioPlaybackDetails(
  BuildContext context, {
  required Widget details,
}) => showAppAdaptiveSheet<void>(
  context,
  builder: (context) => AdaptiveSheetBody(
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tr('播放详情'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          details,
        ],
      ),
    ),
  ),
);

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

  @override
  void didUpdateWidget(covariant AudioPlaybackDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      oldWidget.source.removeListener(_sourceChanged);
      widget.source.addListener(_sourceChanged);
      _native = const {};
      _refresh();
    }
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
      if (mounted && identical(source, widget.source.value)) {
        setState(() => _native = const {});
      }
    } finally {
      _busy = false;
      if (mounted && !identical(source, widget.source.value)) {
        unawaited(_refresh());
      }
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
    final source = widget.source.value;
    final canInspect =
        source['stage'] != 'preparing' && source['stage'] != 'failed';
    final native = canInspect ? _native : const <String, dynamic>{};
    final converted =
        source['pcmChannels'] != null ||
        source['decoder'] == 'baka-ac4-rust' ||
        source['decoder'] == 'baka-dtsx-rust' ||
        source['decoder'] == 'rust-flac-pcm' ||
        source['decoder'] == 'rust-vorbis-pcm';
    final info = Map<String, dynamic>.of(source);
    if (!converted) {
      if ('${info['codec'] ?? ''}'.trim().isEmpty) {
        info['codec'] = _codec(native['inputMime']);
        if ('${info['codec'] ?? ''}'.isEmpty) {
          info['codec'] = native['inputCodec'];
        }
      }
      for (final (key, value) in [
        ('sourceChannels', native['inputChannels']),
        ('sampleRate', native['inputSampleRate']),
        ('sourceBits', native['inputBits']),
      ]) {
        if (_number(info[key]) <= 0) info[key] = value;
      }
    }
    if (info['decoder'] == null && native['inputMime'] != null) {
      info['decoder'] = 'platform';
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final codec = '${info['codec'] ?? ''}'.toUpperCase();
    final compatible = info['processing'] == 'unknown-layout-equal-mix';
    if (converted &&
        native['inputMime'] == 'audio/raw' &&
        _number(info['pcmChannels']) <= 0) {
      info['pcmChannels'] = native['inputChannels'];
    }
    final sessionOutput = native['outputScope'] == 'audio-session';
    final ready = sessionOutput
        ? native['itemReady'] == true
        : native['trackInitialized'] == true;
    final outputChannels = sessionOutput
        ? native['sessionOutputChannels']
        : native['sinkChannels'];
    final outputRate = sessionOutput
        ? native['sessionOutputSampleRate']
        : native['sinkSampleRate'];
    String channels(Object? value) =>
        _number(value) > 0 ? tr('{0} 声道', [value]) : tr('暂未获取');
    String rate(Object? value) => _number(value) > 0
        ? '${(_number(value) / 1000).toString().replaceFirst(RegExp(r'\.0$'), '')} kHz'
        : tr('暂未获取');
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: colors.primaryContainer,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              children: [
                Icon(
                  Icons.graphic_eq_rounded,
                  size: 40,
                  color: colors.onPrimaryContainer,
                ),
                const SizedBox(height: 12),
                Text(
                  codec.isEmpty
                      ? tr(source['stage'] == 'preparing' ? '正在读取音源' : '暂未获取')
                      : codec,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.onPrimaryContainer,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  channels(info['sourceChannels']),
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: colors.onPrimaryContainer,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          _section(tr('音源'), [
            _row(tr('采样率'), rate(info['sampleRate'])),
            if (_number(info['sourceBits']) > 0)
              _row(tr('位深'), "${info['sourceBits']} bit"),
            _row(tr('声道'), channels(info['sourceChannels'])),
          ]),
          const SizedBox(height: 20),
          _section(tr('当前播放'), [
            _row(tr('播放方式'), compatible ? tr('兼容播放') : tr('标准播放')),
            _row(
              tr(sessionOutput ? '系统输出声道' : '系统接收声道'),
              ready ? channels(outputChannels) : tr('暂未获取'),
            ),
            _row(tr('采样率'), ready ? rate(outputRate) : tr('暂未获取')),
            if (ready && !sessionOutput)
              _row(tr('音频精度'), _encoding(native['sinkEncoding'])),
            if (sessionOutput &&
                ready &&
                native['outputPortTypes'] is List &&
                (native['outputPortTypes'] as List).isNotEmpty)
              _row(tr('输出设备'), _ports(native['outputPortTypes'] as List)),
          ]),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              tr(compatible ? '已合并声道以兼容当前设备，不保留空间定位。' : '实际听感取决于连接的设备与系统音效。'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          Material(
            color: colors.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              title: Text(tr('技术信息'), style: theme.textTheme.titleSmall),
              tilePadding: const EdgeInsets.symmetric(horizontal: 16),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              shape: const Border(),
              collapsedShape: const Border(),
              children: [
                _row(
                  tr('解码方式'),
                  info['decoder'] == 'platform'
                      ? tr('系统解码')
                      : info['decoder'] == null
                      ? tr('暂未获取')
                      : tr('应用解码'),
                ),
                if (native['decoder'] != null)
                  _row(tr('系统解码器'), '${native['decoder']}'),
                if (native['backend'] != null)
                  _row(tr('播放引擎'), '${native['backend']}'),
                if (native['inputMime'] != null)
                  _row(tr('输入格式'), '${native['inputMime']}'),
                if (_number(info['pcmChannels']) > 0)
                  _row(
                    tr('中间 PCM'),
                    '${channels(info['pcmChannels'])} · ${info['pcmBits'] ?? '—'} bit',
                  ),
                _row(
                  tr('声道布局'),
                  tr(switch (info['layoutEvidence']) {
                    'provider-declared' => '音源声明',
                    'codec-default' => '格式默认',
                    _ => '尚未确认',
                  }),
                ),
                _row(tr('空间音效'), tr('实际输出尚未确认')),
                if (sessionOutput) _note(tr('输出信息来自系统音频会话，不代表当前音轨的独立声道输出。')),
                if (native['spatializerAvailable'] != null)
                  _row(
                    tr('系统空间音效开关'),
                    tr(
                      native['spatializerEnabled'] == true ? '空间化开启' : '空间化关闭',
                    ),
                  ),
                if (ready &&
                    native['sinkEncoding'] == 2 &&
                    _number(info['pcmBits'] ?? info['sourceBits']) > 16)
                  _note(tr('当前系统接收 16 bit 音频，已转换精度。')),
                _note(tr('系统接收参数不代表扬声器的实际输出；多声道音源也不等同于 7.1.4 空间播放。')),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _section(String title, List<Widget> rows) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        title,
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 8),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(children: rows),
      ),
    ],
  );

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 2,
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          flex: 3,
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );

  Widget _note(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );

  num _number(Object? value) => value is num ? value : 0;

  String _codec(Object? mime) => switch (mime) {
    'audio/mpeg' => 'MP3',
    'audio/mp4a-latm' => 'AAC',
    'audio/raw' => 'PCM',
    'audio/flac' => 'FLAC',
    'audio/vorbis' => 'VORBIS',
    'audio/opus' => 'OPUS',
    'audio/alac' => 'ALAC',
    'audio/ac4' => 'AC-4',
    'audio/ac3' => 'AC-3',
    'audio/eac3' => 'E-AC-3',
    String value when value.startsWith('audio/') => value.substring(6),
    _ => '',
  };

  String _encoding(Object? value) => switch (value) {
    2 => 'PCM 16 bit',
    3 => 'PCM 8 bit',
    4 => 'PCM float32',
    21 => 'PCM 24 bit',
    22 => 'PCM 32 bit',
    _ => tr('暂未获取'),
  };

  String _ports(List ports) => ports
      .map(
        (port) => tr(switch (port) {
          'Speaker' => '内置扬声器',
          'Receiver' => '听筒',
          'Headphones' => '有线耳机',
          'BluetoothA2DPOutput' || 'BluetoothHFP' || 'BluetoothLE' => '蓝牙音频',
          'AirPlay' => 'AirPlay',
          'USBAudio' => 'USB 音频',
          'HDMIOutput' => 'HDMI 音频',
          'CarAudio' => '车载音频',
          'LineOut' => '线路输出',
          _ => '其他音频输出',
        }),
      )
      .toSet()
      .join(' · ');
}
