import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart' show MiuixSwitch;

import '../../services/hpx_settings.dart';

import '../../l10n/app_locale.dart';
import '../../services/audio_effects_settings.dart';
import '../../services/backup_file_service.dart';
import '../../services/player_service.dart';
import '../../ui/adaptive/adaptive_sheet.dart';
part 'audio_effects_controls.dart';
part 'audio_effects_panel.dart';
part 'audio_effects_editor.dart';

typedef AudioEffectsImport = Future<({String name, String text})?> Function();

Future<void> showAudioEffectsSheet(
  BuildContext context, {
  AudioEffectsSettings? settings,
  bool? effectsSupported,
  Stream<double>? speedStream,
  double? initialSpeed,
  int? sampleRate,
  Future<void> Function(double)? setSpeed,
  AudioEffectsImport? importFile,
  Future<String?> Function(String, String, String)? exportFile,
}) => showAppAdaptiveSheet<void>(
  context,
  builder: (_) => AudioEffectsSheet(
    settings: settings ?? AudioEffectsSettings.instance,
    effectsSupported: effectsSupported ?? AudioEffectsSettings.supported,
    speedStream:
        speedStream ?? PlayerService.instance.handler.player.speedStream,
    initialSpeed: initialSpeed ?? PlayerService.instance.handler.player.speed,
    sampleRate:
        sampleRate ??
        (settings == null
            ? (PlayerService.instance.handler.audioInfo.value['sampleRate']
                      as num?)
                  ?.toInt()
            : null),
    audioInfo: settings == null
        ? PlayerService.instance.handler.audioInfo
        : null,
    setSpeed: setSpeed ?? PlayerService.instance.handler.player.setSpeed,
    importFile: importFile,
    exportFile: exportFile,
  ),
);

class AudioEffectsSheet extends StatefulWidget {
  const AudioEffectsSheet({
    super.key,
    required this.settings,
    required this.effectsSupported,
    required this.speedStream,
    required this.initialSpeed,
    required this.setSpeed,
    this.importFile,
    this.exportFile,
    this.sampleRate,
    this.audioInfo,
  });
  final AudioEffectsSettings settings;
  final bool effectsSupported;
  final Stream<double> speedStream;
  final double initialSpeed;
  final Future<void> Function(double) setSpeed;
  final AudioEffectsImport? importFile;
  final int? sampleRate;
  final ValueListenable<Map<String, dynamic>>? audioInfo;
  final Future<String?> Function(String, String, String)? exportFile;
  @override
  State<AudioEffectsSheet> createState() => _AudioEffectsSheetState();
}

class _AudioEffectsSheetState extends State<AudioEffectsSheet> {
  String _page = 'main';
  bool _forward = true;
  bool _busy = false;
  String? _error;
  String? _notice;
  Future<void> Function()? _retry;
  bool _hallExpanded = false;
  List<Map<String, dynamic>> _presets = [];
  List<List<double>> _points = [];
  String _query = '';
  String _category = 'all';
  int _responseRevision = 0;
  late final ScrollController _speedScroll;

  @override
  void initState() {
    super.initState();
    const speeds = [
      .25,
      .5,
      .75,
      .8,
      .9,
      .95,
      1.0,
      1.05,
      1.1,
      1.25,
      1.5,
      1.75,
      2.0,
      2.5,
      3.0,
    ];
    final index = speeds.indexOf(widget.initialSpeed);
    _speedScroll = ScrollController(
      initialScrollOffset: math.max(0, (index - 1) * 74.0),
    );
    widget.settings.preferences.addListener(_changed);
    widget.settings.available.addListener(_changed);
    widget.audioInfo?.addListener(_sourceChanged);
    if (widget.effectsSupported && widget.settings.available.value) {
      _refreshResponse();
    }
  }

  @override
  void dispose() {
    widget.settings.preferences.removeListener(_changed);
    widget.settings.available.removeListener(_changed);
    widget.audioInfo?.removeListener(_sourceChanged);
    _speedScroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
    if (widget.settings.available.value) unawaited(_refreshResponse());
  }

  Future<void> _refreshResponse() async {
    final revision = ++_responseRevision;
    try {
      final rate =
          (widget.audioInfo?.value['sampleRate'] as num?)?.toInt() ??
          widget.sampleRate;
      final points = await widget.settings.response(
        sampleRate: rate != null && rate >= 8000 && rate <= 384000
            ? rate
            : null,
      );
      if (mounted && revision == _responseRevision) {
        setState(() => _points = points);
      }
    } catch (_) {
      /* A plot failure must not invent a response curve. */
    }
  }

  void _sourceChanged() {
    if (widget.effectsSupported && widget.settings.available.value) {
      unawaited(_refreshResponse());
    }
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
      _retry = null;
    });
    try {
      await operation();
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = tr('音效操作未完成，请重试');
          _retry = operation;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openPage(String page) {
    if (_page == page) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      const order = ['main', 'editor', 'presets'];
      _forward = order.indexOf(page) > order.indexOf(_page);
      _page = page;
    });
  }

  Duration get _motionDuration => MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 280);

  Widget _pageTransition(Widget child, Animation<double> animation) =>
      AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) {
          final incoming = child!.key == ValueKey(_page);
          final direction =
              (_forward ? 1.0 : -1.0) *
              (Directionality.of(context) == TextDirection.rtl ? -1 : 1);
          final progress = Curves.easeOutCubic.transform(animation.value);
          return FractionalTranslation(
            translation: Offset(
              (1 - progress) * (incoming ? .12 : -.06) * direction,
              0,
            ),
            child: Opacity(opacity: progress, child: child),
          );
        },
      );

  void _rebuild(VoidCallback operation) => setState(operation);

  bool get _enabled => !_busy && widget.settings.available.value;
  Map<String, dynamic> get _prefs => widget.settings.preferences.value;
  List<Map<String, dynamic>> get _bands => (_prefs['bands'] as List? ?? [])
      .map((b) => Map<String, dynamic>.from(b as Map))
      .toList();
  void _change(String key, Object value) => _run(
    () => widget.settings.update({
      key: value,
      if (const ['bands', 'preampDb', 'postampDb'].contains(key))
        'presetName': tr('自定义'),
    }),
  );
  void _band(int index, String key, Object value) {
    final bands = _bands;
    bands[index] = {...bands[index], key: value};
    _run(
      () => widget.settings.update({'bands': bands, 'presetName': tr('自定义')}),
    );
  }

  Future<void> _showPresets() => _run(() async {
    final presets = await widget.settings.presets();
    if (mounted) {
      setState(() {
        _presets = [
          for (final category in ['builtin', 'autoeq', 'imported'])
            ...presets.where((preset) => preset['category'] == category),
        ];
      });
      _openPage('presets');
    }
  });
  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final notice =
        _notice ??
        (widget.settings.restoreError.value ? tr('未能读取上次的音效设置，请重新选择预设') : null);
    return PopScope(
      canPop: _page == 'main',
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && mounted) {
          _openPage(_page == 'presets' ? 'editor' : 'main');
        }
      },
      child: AdaptiveSheetBody(
        heightFraction: .88,
        fillHeight: true,
        child: Column(
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(top: 10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.onSurfaceVariant
                      .withValues(alpha: .25),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: Row(
                children: [
                  if (_page != 'main')
                    IconButton(
                      tooltip: tr('返回'),
                      onPressed: () =>
                          _openPage(_page == 'presets' ? 'editor' : 'main'),
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Text(
                        tr(
                          _page == 'main'
                              ? '音频效果'
                              : _page == 'editor'
                              ? '参数均衡器'
                              : '均衡器预设',
                        ),
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    style: IconButton.styleFrom(
                      backgroundColor: Theme.of(context)
                          .colorScheme
                          .surfaceContainer,
                    ),
                    tooltip: MaterialLocalizations.of(context)
                        .closeButtonTooltip,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            if (_error != null || notice != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _error ?? notice!,
                        style: TextStyle(
                          color: _error != null
                              ? Theme.of(context).colorScheme.error
                              : Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                    if (_retry != null)
                      TextButton(
                        onPressed: _busy ? null : () => _run(_retry!),
                        child: Text(tr('重试')),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: ClipRect(
                child: AnimatedSwitcher(
                  duration: _motionDuration,
                  reverseDuration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 210),
                  transitionBuilder: _pageTransition,
                  layoutBuilder: (current, previous) => Stack(
                    fit: StackFit.expand,
                    children: [
                      for (final child in previous)
                        ExcludeSemantics(child: IgnorePointer(child: child)),
                      ?current,
                    ],
                  ),
                  child: SingleChildScrollView(
                    key: ValueKey(_page),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: _page == 'main'
                          ? _main()
                          : _page == 'editor'
                          ? _editor()
                          : _picker(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _import() => _run(() async {
    final file = await (widget.importFile ?? _pickFile)();
    if (file == null) return;
    await widget.settings.importPreset(file.name, file.text);
    final presets = await widget.settings.presets();
    if (mounted) {
      setState(() {
        _presets = presets;
      });
      _openPage('editor');
    }
  });
  Future<void> _export(String format) => _run(() async {
    if (format == 'autoeq' && (_prefs['postampDb'] as num?) != 0) {
      setState(() {
        _notice = tr('AutoEQ 文本无法保存后级增益，请导出 JSON');
      });
      return;
    }
    final text = await widget.settings.exportPreset(format);
    final name = format == 'json'
        ? 'BakaMusic-EQ.json'
        : 'BakaMusic-AutoEQ.txt';
    final mime = format == 'json' ? 'application/json' : 'text/plain';
    final destination =
        await (widget.exportFile ??
            (name, text, mime) => BackupFileService.save(
              name,
              text,
              mimeType: mime,
            ))(name, text, mime);
    if (mounted && destination != null) setState(() => _notice = tr('预设已导出'));
  });
  static Future<({String name, String text})?> _pickFile() async {
    final file = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: 'Equalizer preset',
          extensions: ['txt', 'json'],
          mimeTypes: ['text/plain', 'application/json'],
          uniformTypeIdentifiers: ['public.plain-text', 'public.json'],
        ),
      ],
    );
    if (file == null) return null;
    if (await file.length() > 65536) {
      throw const FormatException('Preset exceeds 64 KiB');
    }
    return (name: file.name, text: utf8.decode(await file.readAsBytes()));
  }
}
