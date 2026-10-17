import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../services/background_playback.dart';
import '../../services/sleep_timer_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/adaptive/adaptive_page_route.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../widgets/baka_card.dart';

String _countdown(Duration remaining) {
  final seconds = (remaining.inMilliseconds / 1000).ceil();
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

String sleepTimerLabel(SleepTimerService timer) {
  if (timer.busy) return tr('正在停止播放…');
  if (timer.error != null) return tr(timer.error!);
  final remaining = timer.remaining;
  if (remaining == null) return tr('睡前设个时间，到时自动停止播放');
  return tr('{0} 后停止播放', [_countdown(remaining)]);
}

Future<void> openSleepTimerPage(
  BuildContext context, {
  SleepTimerService? service,
}) async {
  await Navigator.of(context).push<void>(
    AdaptivePageRoute<void>(
      settings: const RouteSettings(name: '/sleep-timer'),
      builder: (_) => SleepTimerPage(service: service),
    ),
  );
}

class SleepTimerPage extends StatefulWidget {
  const SleepTimerPage({super.key, this.service});
  final SleepTimerService? service;

  @override
  State<SleepTimerPage> createState() => _SleepTimerPageState();
}

class _SleepTimerPageState extends State<SleepTimerPage> {
  final _minutes = TextEditingController(text: '30');
  int _selectedMinutes = 30;
  bool _custom = false;
  String? _error;
  SleepTimerService get _timer => widget.service ?? SleepTimerService.instance;

  void _start() {
    final minutes = _custom ? int.tryParse(_minutes.text) : _selectedMinutes;
    if (minutes == null || minutes < 1 || minutes > 180) {
      setState(() => _error = '请输入 1–180 分钟');
      return;
    }
    try {
      _timer.start(minutes);
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() => _error = null);
    } catch (_) {
      setState(() => _error = '暂时无法开启，请稍后重试');
    }
  }

  void _cancel() {
    try {
      _timer.cancel();
      setState(() => _error = null);
    } catch (_) {
      setState(() => _error = '暂时无法取消，请稍后重试');
    }
  }

  @override
  void dispose() {
    _minutes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    return Theme(
      data: ThemeData(
        brightness: theme.brightness,
        colorScheme: ColorScheme.fromSeed(
          seedColor: colors.primary,
          brightness: theme.brightness,
          surface: colors.surface,
          onSurface: colors.onSurface,
        ).copyWith(onSurfaceVariant: colors.onSurfaceVariantSummary),
      ),
      child: ThemeWallpaper(
        child: Material(
          type: MaterialType.transparency,
          child: Builder(
            builder: (context) => MiuixScaffold(
              containerColor: Colors.transparent,
              topBar: WallpaperHeaderBlur(
                child: MiuixSmallTopAppBar(
                  title: tr('定时停止'),
                  titlePadding: 72,
                  color: WallpaperScope.surface(
                    context,
                    colors.surface,
                    header: true,
                  ),
                  navigationIcon: IconButton(
                    tooltip: MaterialLocalizations.of(context)
                        .backButtonTooltip,
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ),
              ),
              content: (padding) => AdaptivePageBody(
                padding: padding,
                maxWidth: 600,
                builder: (context, insets) => ListenableBuilder(
                  listenable: _timer,
                  builder: (context, _) {
                    final remaining = _timer.remaining;
                    final active = remaining != null;
                    return ListView(
                      padding:
                          insets + const EdgeInsets.fromLTRB(16, 16, 16, 32),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tr(active ? '剩余时间' : '让声音陪你入睡'),
                                style: TextStyle(
                                  fontSize: 16,
                                  color: colors.onSurfaceVariantSummary,
                                ),
                              ),
                              const SizedBox(height: 12),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  active
                                      ? _countdown(remaining)
                                      : tr('{0} 分钟', [
                                          _custom
                                              ? (_minutes.text.isEmpty
                                                    ? '—'
                                                    : _minutes.text)
                                              : _selectedMinutes,
                                        ]),
                                  key: const ValueKey('sleep-timer-duration'),
                                  style: TextStyle(
                                    fontSize: 52,
                                    height: 1.15,
                                    fontWeight: FontWeight.w600,
                                    color: colors.onSurface,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                tr(
                                  BackgroundPlayback.supported
                                      ? '到时停止播放并退出应用，播放进度会为你保留。'
                                      : '到时停止播放，播放进度会为你保留。',
                                ),
                                style: TextStyle(
                                  height: 1.5,
                                  color: colors.onSurfaceVariantSummary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        BakaCard(
                          insideMargin: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                tr('播放多久'),
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                  color: colors.onSurface,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                tr(active ? '选择新时长后，点击重新计时' : '选好时长，安心听歌或听书'),
                                style: TextStyle(
                                  color: colors.onSurfaceVariantSummary,
                                ),
                              ),
                              const SizedBox(height: 16),
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                children: [
                                  for (final minutes in [15, 30, 45, 60, 90])
                                    ChoiceChip(
                                      label: Text(tr('{0} 分钟', [minutes])),
                                      selected:
                                          !_custom &&
                                          _selectedMinutes == minutes,
                                      showCheckmark: false,
                                      onSelected: _timer.busy
                                          ? null
                                          : (_) => setState(() {
                                              _selectedMinutes = minutes;
                                              _custom = false;
                                              _error = null;
                                            }),
                                    ),
                                  ChoiceChip(
                                    label: Text(tr('自定义')),
                                    selected: _custom,
                                    showCheckmark: false,
                                    onSelected: _timer.busy
                                        ? null
                                        : (_) => setState(() {
                                            _custom = true;
                                            _error = null;
                                          }),
                                  ),
                                ],
                              ),
                              if (_custom) ...[
                                const SizedBox(height: 20),
                                TextField(
                                  controller: _minutes,
                                  enabled: !_timer.busy,
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                    LengthLimitingTextInputFormatter(3),
                                  ],
                                  decoration: InputDecoration(
                                    labelText: tr('自定义时长（分钟）'),
                                    helperText: tr('1–180 分钟'),
                                    border: const OutlineInputBorder(),
                                  ),
                                  onChanged: (_) =>
                                      setState(() => _error = null),
                                  onSubmitted: (_) => _start(),
                                ),
                              ],
                              if (_error != null || _timer.error != null) ...[
                                const SizedBox(height: 12),
                                Text(
                                  tr(_error ?? _timer.error!),
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 24),
                              FilledButton(
                                onPressed: _timer.busy ? null : _start,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                  child: Text(
                                    tr(
                                      _timer.busy
                                          ? '正在停止播放…'
                                          : active
                                          ? '重新计时'
                                          : '开始计时',
                                    ),
                                  ),
                                ),
                              ),
                              if (active)
                                TextButton(
                                  onPressed: _timer.busy ? null : _cancel,
                                  child: Text(tr('取消定时停止')),
                                ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 16, 8, 0),
                          child: Text(
                            tr('暂停、切歌或离开此页，计时都会继续；仅本次有效。'),
                            style: TextStyle(
                              height: 1.5,
                              color: colors.onSurfaceVariantSummary,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
