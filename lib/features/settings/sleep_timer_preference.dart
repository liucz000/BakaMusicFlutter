import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_locale.dart';
import '../../services/background_playback.dart';
import '../../services/sleep_timer_service.dart';
import '../../ui/adaptive/adaptive_sheet.dart';

String sleepTimerLabel(SleepTimerService timer) {
  if (timer.busy) return tr('正在停止播放…');
  if (timer.error != null) return tr(timer.error!);
  final remaining = timer.remaining;
  if (remaining == null) return tr('睡前设个时间，到时自动停止播放');
  final seconds = (remaining.inMilliseconds / 1000).ceil();
  return tr('{0} 后停止播放', [
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
  ]);
}

Future<void> showSleepTimerSheet(
  BuildContext context, {
  SleepTimerService? service,
}) async {
  await showAppAdaptiveSheet<void>(
    context,
    builder: (_) =>
        SleepTimerSheet(service: service ?? SleepTimerService.instance),
  );
}

class SleepTimerPreference extends StatelessWidget {
  const SleepTimerPreference({super.key, this.service});
  final SleepTimerService? service;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final timer = service ?? SleepTimerService.instance;
    return ListenableBuilder(
      listenable: timer,
      builder: (context, _) => ListTile(
        leading: const Icon(Icons.bedtime_outlined),
        title: Text(tr('定时停止')),
        subtitle: Text(sleepTimerLabel(timer)),
        trailing: const Icon(Icons.chevron_right_rounded),
        enabled: !timer.busy,
        onTap: () => showSleepTimerSheet(context, service: timer),
      ),
    );
  }
}

class SleepTimerSheet extends StatefulWidget {
  const SleepTimerSheet({super.key, required this.service});
  final SleepTimerService service;

  @override
  State<SleepTimerSheet> createState() => _SleepTimerSheetState();
}

class _SleepTimerSheetState extends State<SleepTimerSheet> {
  final _minutes = TextEditingController(text: '30');
  String? _error;

  void _start(int? minutes) {
    if (minutes == null || minutes < 1 || minutes > 180) {
      setState(() => _error = '请输入 1–180 分钟');
      return;
    }
    try {
      widget.service.start(minutes);
      Navigator.of(context).pop();
    } catch (_) {
      setState(() => _error = '暂时无法开启，请稍后重试');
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
    return AdaptiveSheetBody(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ListenableBuilder(
          listenable: widget.service,
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('定时停止'), style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Text(
                tr(
                  BackgroundPlayback.supported
                      ? '安心听歌、听书入睡，到时自动停止播放并退出应用。'
                      : '安心听歌、听书入睡，到时自动停止播放。',
                ),
              ),
              const SizedBox(height: 8),
              Text(tr('从现在开始计时，暂停或切歌不会重置；仅本次有效。')),
              if (widget.service.remaining != null) ...[
                const SizedBox(height: 12),
                Text(sleepTimerLabel(widget.service)),
              ],
              const SizedBox(height: 20),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final minutes in [15, 30, 45, 60, 90])
                    OutlinedButton(
                      onPressed: widget.service.busy
                          ? null
                          : () => _start(minutes),
                      child: Text(tr('{0} 分钟', [minutes])),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _minutes,
                enabled: !widget.service.busy,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(3),
                ],
                decoration: InputDecoration(
                  labelText: tr('自定义时长（分钟）'),
                  helperText: tr('1–180 分钟'),
                  errorText: _error == null ? null : tr(_error!),
                ),
                onSubmitted: (value) => _start(int.tryParse(value)),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: widget.service.busy
                    ? null
                    : () => _start(int.tryParse(_minutes.text)),
                child: Text(
                  tr(widget.service.remaining == null ? '开始计时' : '重新计时'),
                ),
              ),
              if (widget.service.remaining != null)
                TextButton(
                  onPressed: widget.service.busy
                      ? null
                      : () {
                          try {
                            widget.service.cancel();
                            Navigator.of(context).pop();
                          } catch (_) {
                            setState(() => _error = '暂时无法取消，请稍后重试');
                          }
                        },
                  child: Text(tr('取消定时停止')),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
