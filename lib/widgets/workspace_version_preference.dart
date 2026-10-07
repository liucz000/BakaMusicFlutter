import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import '../l10n/app_locale.dart';
import '../services/workspace_runtime.dart';
import '../ui/adaptive/adaptive_dialog.dart';

/// The version gesture only persists unlock intent. Opening online is separate.
class WorkspaceVersionPreference extends StatefulWidget {
  const WorkspaceVersionPreference({
    super.key,
    required this.version,
    this.runtime,
  });
  final String version;
  final WorkspaceRuntime? runtime;

  @override
  State<WorkspaceVersionPreference> createState() =>
      _WorkspaceVersionPreferenceState();
}

class _WorkspaceVersionPreferenceState
    extends State<WorkspaceVersionPreference> {
  final _clock = Stopwatch()..start();
  int? _lastTap;
  int _taps = 0;
  bool _confirming = false;
  bool _saving = false;
  bool _failed = false;

  void _reset() {
    _lastTap = null;
    _taps = 0;
  }

  @override
  void didUpdateWidget(covariant WorkspaceVersionPreference oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.runtime, widget.runtime)) {
      _reset();
      _confirming = false;
      _failed = false;
    }
  }

  void _activate() {
    final runtime = widget.runtime;
    if (runtime == null ||
        !runtime.operational ||
        runtime.busy ||
        _saving ||
        _confirming ||
        runtime.policy.snapshot!.onlineUnlocked) {
      _reset();
      return;
    }
    final now = _clock.elapsedMilliseconds;
    if (_lastTap == null || now - _lastTap! > 2000) _taps = 0;
    _lastTap = now;
    _taps++;
    if (_taps == 5) {
      _reset();
      setState(() {
        _confirming = true;
        _failed = false;
      });
    }
  }

  void _dismiss() {
    if (_saving) return;
    _reset();
    setState(() {
      _confirming = false;
      _failed = false;
    });
  }

  Future<void> _confirm() async {
    final runtime = widget.runtime;
    if (_saving || runtime == null || !runtime.operational || runtime.busy) {
      return;
    }
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await runtime.unlock(confirmed: true);
      if (mounted && identical(runtime, widget.runtime)) {
        setState(() => _confirming = false);
      }
    } catch (_) {
      if (mounted && identical(runtime, widget.runtime)) {
        setState(() => _failed = true);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _clock.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final label = widget.version.isEmpty
        ? tr('版本')
        : tr('版本 {0}', [widget.version]);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FocusableActionDetector(
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                _activate();
                return null;
              },
            ),
          },
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          child: Semantics(
            key: const ValueKey('workspace-version'),
            button: true,
            label: label,
            onTap: _activate,
            child: ExcludeSemantics(
              child: MiuixArrowPreference(title: label, onClick: _activate),
            ),
          ),
        ),
        AdaptiveOverlayDialog(
          show: _confirming,
          title: tr('开启在线工作区'),
          summary: tr('开启后可在设置中切换本地与在线音乐，下次默认从在线音乐启动。不会自动安装来源或上传曲库；确认后仍停留在本地。'),
          onDismissRequest: _dismiss,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_failed)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    widget.runtime?.operational == true
                        ? tr('开启失败，请重试。')
                        : tr('开启失败，请重新打开应用后重试。'),
                    style: TextStyle(
                      color: MiuixTheme.of(context).colors.error,
                    ),
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: MiuixButton(
                      onPressed: _saving ? null : _dismiss,
                      child: Text(tr('取消')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: MiuixButton(
                      key: const ValueKey('workspace-unlock-confirm'),
                      onPressed:
                          _saving ||
                              widget.runtime?.operational != true ||
                              widget.runtime!.busy
                          ? null
                          : _confirm,
                      child: Text(_saving ? tr('正在保存…') : tr('开启')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
