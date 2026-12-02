import 'package:baka_music/l10n/app_locale.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/scheduler.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/services.dart';

import '../data/lyric/lyric_line.dart';
import '../lyric/karaoke_text.dart';
import '../lyric/lyric_interlude_dots.dart';
import '../lyric/native_lyric_timeline.dart';
import 'desktop_lyric_settings.dart';
import 'desktop_lyric_layout.dart';
import 'desktop_lyric_colors.dart';

const _channel = MethodChannel('cc.baka.music/desktop_lyrics');

/// Independent render-only engine: no plugin runtime, database or audio player.
class DesktopLyricOverlay extends StatefulWidget {
  const DesktopLyricOverlay({super.key});
  @override
  State<DesktopLyricOverlay> createState() => _DesktopLyricOverlayState();
}

class _DesktopLyricOverlayState extends State<DesktopLyricOverlay>
    with SingleTickerProviderStateMixin {
  final _timeline = NativeLyricTimeline();
  final _waitingTimeline = NativeLyricFollowTimeline();
  final _position = ValueNotifier(Duration.zero);
  final _age = Stopwatch();
  final _content = GlobalKey();
  late final Ticker _ticker;
  List<LyricLine> _lines = [];
  List<int> _visible = [];
  NativeLyricInterlude? _interlude;
  NativeLyricInterlude? _interludeHandoff;
  List<Set<int>> _groups = [];
  Object? _layoutSignature;
  double? _lyricHeight;
  DesktopLyricSettings _settings = const DesktopLyricSettings();
  double _sample = 0, _speed = 0, _duration = 0, _height = 0;
  double? _screenWidth;
  double _desiredWidth = 0, _sentWidth = 0;
  bool _measureScheduled = false;
  bool _presented = false;
  bool _adjusting = false;
  bool _dragging = false;
  bool _playing = false, _expanded = false;
  String _title = 'BakaMusic', _status = '等待播放';
  Timer? _collapse;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) => _tick());
    _channel.setMethodCallHandler((call) async {
      if (!mounted) return;
      final m = Map<dynamic, dynamic>.from(call.arguments as Map);
      switch (call.method) {
        case 'viewport':
          setState(() => _screenWidth = (m['width'] as num).toDouble());
          _measure();
        case 'settings':
          setState(() {
            _settings = DesktopLyricSettings.fromMap(m);
            if (_settings.locked) _expanded = false;
          });
          _measure();
        case 'document':
          _lines = (m['lines'] as List)
              .map(
                (l) => LyricLine.fromAmll(Map<String, dynamic>.from(l as Map)),
              )
              .toList();
          _timeline.setLines(_lines);
          _waitingTimeline.setLines(_lines);
          _groups = [
            for (final start in _lines.map((line) => line.startTime).toSet())
              _timeline.at(start).active,
          ];
          setState(() {
            _title = m['title'] as String? ?? 'BakaMusic';
            _status = m['status'] as String? ?? '';
            _visible = [];
            _interlude = null;
            _interludeHandoff = null;
          });
          _tick();
          _measure();
        case 'snapshot':
          final language = m['language'] as String?;
          if (language != null && language != activeLanguage) {
            setState(() => activeLanguage = language);
          }
          _lyricOffsetMs = (m['lyricOffsetMs'] as num?)?.toInt() ?? 0;
          _sample = (m['position'] as num).toDouble();
          _speed = (m['speed'] as num).toDouble();
          _duration = (m['duration'] as num).toDouble();
          _age
            ..reset()
            ..start();
          final playing = m['playing'] == true;
          if (_playing != playing) setState(() => _playing = playing);
          if (_speed > 0 && !_ticker.isActive) _ticker.start();
          if (_speed == 0 && _ticker.isActive) _ticker.stop();
          _tick();
      }
    });
    unawaited(_call('ready'));
  }

  Future<void> _call(String name, [Object? data]) async {
    try {
      await _channel.invokeMethod<void>(name, data);
    } catch (_) {
      /* Main engine reports platform failures in settings. */
    }
  }

  int _lyricOffsetMs = 0;

  void _tick() {
    final audioPosition = Duration(
      microseconds:
          (NativeLyricMath.desktopClock(
                    _sample,
                    _age.elapsedMicroseconds / 1000,
                    _speed,
                    _duration,
                  ) *
                  1000)
              .round(),
    );
    _position.value = Duration(
      microseconds: NativeLyricMath.offsetPosition(
        audioPosition.inMicroseconds,
        _lyricOffsetMs,
        false,
      ),
    );
    final state = _timeline.at(_position.value);
    final interlude = state.active.isEmpty
        ? _waitingTimeline.at(_position.value).interlude
        : null;
    if (interlude != null) {
      _interludeHandoff = interlude;
    } else if (state.active.isNotEmpty) {
      _interludeHandoff = null;
    }
    final indices = state.active.toList()..sort();
    // The native waiting interval ends before the next vocal starts. Preview
    // its target during that handoff instead of repainting the previous anchor.
    final handoff = _interludeHandoff;
    if (indices.isEmpty &&
        interlude == null &&
        handoff != null &&
        _position.value.inMicroseconds / 1000000 >= handoff.start &&
        _position.value < _lines[handoff.nextLine].startTime) {
      indices.addAll(_timeline.at(_lines[handoff.nextLine].startTime).active);
      indices.sort();
    }
    // Keep concurrent main/duet/BG voices, rather than overwriting the lead.
    final next = indices.isNotEmpty
        ? indices
        : state.anchor >= 0
        ? [state.anchor]
        : <int>[];
    if (!listEquals(_visible, next) || _interlude != interlude) {
      setState(() {
        _visible = next;
        _interlude = interlude;
      });
      _measure();
    }
  }

  void _measure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      final box = _content.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || _adjusting) return;
      final h = box.size.height.ceilToDouble();
      if ((h - _height).abs() > 1 || (_desiredWidth - _sentWidth).abs() > .5) {
        _height = h;
        _sentWidth = _desiredWidth;
        unawaited(_resizeAndPresent(h, _desiredWidth));
      }
    });
  }

  Future<void> _resizeAndPresent(double height, double width) async {
    await _call('resize', {'height': height, 'width': width});
    // Keep the bootstrap window transparent until Flutter lays out the
    // acknowledged native bounds. No visible default-size -> content-size jump.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || _presented) return;
    _presented = true;
    await _call('present');
  }

  void _touch() {
    _collapse?.cancel();
    _collapse = Timer(const Duration(seconds: 8), () {
      if (mounted) {
        setState(() => _expanded = false);
        _measure();
      }
    });
  }

  void _patch(Map<String, dynamic> data) {
    _touch();
    setState(() => _settings = _settings.patch(data));
    unawaited(_call('patch', data));
    _measure();
  }

  @override
  void dispose() {
    _collapse?.cancel();
    _ticker.dispose();
    _timeline.dispose();
    _waitingTimeline.dispose();
    _position.dispose();
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Widget _button(IconData icon, String label, VoidCallback onTap) => IconButton(
    tooltip: label,
    onPressed: () {
      _touch();
      onTap();
    },
    icon: Icon(icon, size: 21),
    constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
  );
  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    String key,
  ) => Row(
    children: [
      SizedBox(
        width: 58,
        child: Text(label, style: const TextStyle(fontSize: 12)),
      ),
      Expanded(
        child: Slider(
          value: value,
          min: min,
          max: max,
          onChangeStart: (_) {
            _adjusting = true;
            _collapse?.cancel();
          },
          onChanged: (v) =>
              setState(() => _settings = _settings.patch({key: v})),
          onChangeEnd: (v) {
            _adjusting = false;
            _patch({key: v});
          },
        ),
      ),
      SizedBox(
        width: 34,
        child: Text(
          (max <= 1 ? value * 100 : value).round().toString(),
          style: const TextStyle(fontSize: 12),
        ),
      ),
    ],
  );
  Widget _line(int index) {
    final line = _lines[index];
    // A compact desktop window is centered as a unit, including duet/BG rows.
    const align = TextAlign.center;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_settings.romanization &&
              (line.romanization?.isNotEmpty ?? false))
            KaraokeText(
              line: LyricLine(
                startTime: line.startTime,
                text: line.romanization!,
                words: line.romanizationWords,
                lineDuration: line.lineDuration,
              ),
              position: _position,
              activity: _settings.wordByWord ? 1 : 0,
              dimColor:
                  _settings.wordByWord && line.romanizationWords.isNotEmpty
                  ? Color(_settings.unsungColor)
                  : Color(_settings.color),
              brightColor: Color(_settings.color),
              textAlign: align,
              style: TextStyle(
                fontSize: _settings.fontSize * desktopLyricRomanizationScale,
                color: Color(_settings.color),
              ),
            ),
          KaraokeText(
            line: line,
            position: _position,
            style: desktopLyricStyle(_settings, background: line.isBG),
            dimColor: _settings.wordByWord && line.hasWordByWord
                ? Color(_settings.unsungColor)
                : Color(_settings.color),
            brightColor: Color(_settings.color),
            // Use the main lyric's overlapping Rust word-motion envelope;
            // zero activity disables lift and sustained-word emphasis entirely.
            activity: _settings.wordByWord ? 1 : 0,
            textAlign: align,
          ),
          if (_settings.translation && (line.translation?.isNotEmpty ?? false))
            NativePlainLyric(
              line.translation!,
              textAlign: align,
              style: TextStyle(
                fontSize: _settings.fontSize * desktopLyricTranslationScale,
                color: Color(_settings.color),
              ),
            ),
        ],
      ),
    );
  }

  void _beginDrag(DragStartDetails _) {
    _dragging = true;
    _touch();
    unawaited(_call('beginDrag'));
  }

  void _updateDrag(DragUpdateDetails event) {
    unawaited(_call('drag', {'dx': event.delta.dx, 'dy': event.delta.dy}));
  }

  void _endDrag() {
    // Finish only the winning axis. Accepted pointer cancellation also ends it.
    if (!_dragging) return;
    _dragging = false;
    unawaited(_call('endDrag'));
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final view = View.of(context);
    final screenWidth =
        _screenWidth ?? view.physicalSize.width / view.devicePixelRatio;
    final scaler =
        MediaQuery.maybeOf(context)?.textScaler ?? TextScaler.noScaling;
    final signature = (
      _lines,
      _settings.fontSize,
      _settings.width,
      _settings.translation,
      _settings.romanization,
      screenWidth,
      scaler,
      _expanded,
      _title,
      _status,
      activeLanguage,
    );
    if (_layoutSignature != signature) {
      _layoutSignature = signature;
      _desiredWidth = desktopLyricWidth(
        lines: _lines,
        settings: _settings,
        screenWidth: screenWidth,
        textScaler: scaler,
        direction: TextDirection.ltr,
        expanded: _expanded,
        title: _title,
        status: _status.isEmpty ? tr("前奏…") : tr(_status),
      );
      _lyricHeight = _lines.isEmpty
          ? null
          : desktopLyricHeight(
              lines: _lines,
              groups: _groups,
              settings: _settings,
              width: _desiredWidth,
              textScaler: scaler,
              direction: TextDirection.ltr,
            );
    }
    _measure();
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: AppLocale.supportedLocales.firstWhere(
        (locale) => locale.toLanguageTag() == activeLanguage,
        orElse: () => const Locale('en'),
      ),
      supportedLocales: AppLocale.supportedLocales,
      localizationsDelegates: AppLocale.delegates,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Color(_settings.color),
          brightness: Brightness.dark,
        ),
      ),
      home: Material(
        color: Colors.transparent,
        child: SingleChildScrollView(
          // Lay out at the requested width immediately, not the old native
          // surface width. Otherwise expansion paints a narrow frame first.
          child: OverflowBox(
            alignment: Alignment.topCenter,
            minWidth: _desiredWidth,
            maxWidth: _desiredWidth,
            fit: OverflowBoxFit.deferToChild,
            child: Container(
              key: _content,
              width: _desiredWidth,
              decoration: BoxDecoration(
                // Controls retain a readable dark surface even for white presets.
                color:
                    (_expanded
                            ? Colors.black
                            : Color(_settings.backgroundColor))
                        .withValues(alpha: _expanded ? .88 : _settings.opacity),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RepaintBoundary(
                    child: SizedBox(
                      height: _expanded ? 144 : _lyricHeight,
                      child: SingleChildScrollView(
                        physics: _expanded
                            ? null
                            : const NeverScrollableScrollPhysics(),
                        child: ConstrainedBox(
                          // Include empty space below short lyrics in the drag target.
                          constraints: BoxConstraints(
                            minHeight: _expanded ? 144 : (_lyricHeight ?? 0),
                          ),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              setState(() => _expanded = !_expanded);
                              _touch();
                              _measure();
                            },
                            // Match Scrollable's axis touch slop: a pan recognizer
                            // waits longer and loses slow vertical drags to stretching.
                            onVerticalDragStart: _beginDrag,
                            onVerticalDragUpdate: _updateDrag,
                            onVerticalDragEnd: (_) => _endDrag(),
                            onHorizontalDragStart: _beginDrag,
                            onHorizontalDragUpdate: _updateDrag,
                            onHorizontalDragEnd: (_) => _endDrag(),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                12,
                                16,
                                12,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (_interlude case final interval?)
                                    SizedBox(
                                      height:
                                          (_expanded ? 144 : _lyricHeight!) -
                                          24,
                                      child: Center(
                                        child: LyricInterludeDots(
                                          interval: interval,
                                          position: _position,
                                          geometry: LyricInterludeGeometry(
                                            fontSize:
                                                scaler.scale(
                                                  _settings.fontSize,
                                                ) *
                                                .8,
                                            windowHeight: 0,
                                            contentWidth: 0,
                                          ),
                                          color: Color(_settings.color),
                                          alignment: TextAlign.center,
                                        ),
                                      ),
                                    )
                                  else if (_visible.isEmpty) ...[
                                    Text(
                                      _title,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: _settings.fontSize,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Text(
                                      _status.isEmpty ? tr("前奏…") : tr(_status),
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.white70,
                                      ),
                                    ),
                                  ] else
                                    ..._visible.map(_line),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_expanded)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Divider(height: 1, color: Colors.white24),
                          Wrap(
                            alignment: WrapAlignment.center,
                            children: [
                              _button(
                                Icons.skip_previous_rounded,
                                tr("上一首"),
                                () => _call('previous'),
                              ),
                              _button(
                                _playing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                _playing ? tr("暂停") : tr("播放"),
                                () => _call('playPause'),
                              ),
                              _button(
                                Icons.skip_next_rounded,
                                tr("下一首"),
                                () => _call('next'),
                              ),
                              _button(
                                Icons.lock_outline,
                                tr("锁定穿透（在设置页解锁）"),
                                () => _patch({'locked': true}),
                              ),
                              _button(
                                Icons.close_rounded,
                                tr("关闭桌面歌词"),
                                () => _patch({'enabled': false}),
                              ),
                            ],
                          ),
                          _slider(
                            tr("字号"),
                            _settings.fontSize,
                            8,
                            44,
                            'fontSize',
                          ),
                          _slider(
                            tr("背景透明度"),
                            _settings.opacity,
                            0,
                            .85,
                            'opacity',
                          ),
                          _slider(tr("最大宽度"), _settings.width, .25, 1, 'width'),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            alignment: WrapAlignment.center,
                            children: [
                              FilterChip(
                                label: Text(tr("逐字")),
                                selected: _settings.wordByWord,
                                onSelected: (v) => _patch({'wordByWord': v}),
                              ),
                              FilterChip(
                                label: Text(tr("翻译")),
                                selected: _settings.translation,
                                onSelected: (v) => _patch({'translation': v}),
                              ),
                              FilterChip(
                                label: Text(tr("罗马音")),
                                selected: _settings.romanization,
                                onSelected: (v) => _patch({'romanization': v}),
                              ),
                            ],
                          ),
                          DesktopLyricColors(
                            settings: _settings,
                            onChanged: _patch,
                          ),
                          Text(
                            tr("拖动歌词移动 · 点击收起 · 8 秒后自动收起"),
                            style: TextStyle(
                              fontSize: 10,
                              color: Colors.white54,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
