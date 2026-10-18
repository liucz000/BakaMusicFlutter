import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/system_bars.dart';

class PlayerStatusBarSettings extends ValueNotifier<bool> {
  PlayerStatusBarSettings() : super(false);

  static final instance = PlayerStatusBarSettings();
  static const preferenceKey = 'player.hideStatusBar.v1';
  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  Future<void>? _initialization;
  Future<void>? _pending;
  bool _initialized = false;

  Future<void> initialize() => _initialized
      ? Future<void>.value()
      : _initialization ??= _restore().catchError((
          Object error,
          StackTrace stack,
        ) {
          _initialization = null;
          Error.throwWithStackTrace(error, stack);
        });

  Future<void> _restore() async {
    final preferences = await SharedPreferences.getInstance();
    value = preferences.get(preferenceKey) == true;
    _initialized = true;
  }

  Future<void> setEnabled(bool enabled) {
    late final Future<void> operation;
    operation = (_pending?.catchError((Object _) {}) ?? Future<void>.value())
        .then((_) async {
          try {
            await initialize();
            if (value == enabled) return;
            final preferences = await SharedPreferences.getInstance();
            if (!await preferences.setBool(preferenceKey, enabled)) {
              throw StateError('Could not save player status bar preference');
            }
            value = enabled;
          } finally {
            if (identical(_pending, operation)) _pending = null;
          }
        });
    _pending = operation;
    return operation;
  }
}

class PlayerStatusBar extends StatefulWidget {
  const PlayerStatusBar({super.key, required this.child, this.settings});

  final Widget child;
  final PlayerStatusBarSettings? settings;

  @override
  State<PlayerStatusBar> createState() => _PlayerStatusBarState();
}

class _PlayerStatusBarState extends State<PlayerStatusBar>
    with WidgetsBindingObserver {
  PlayerStatusBarSettings get _settings =>
      widget.settings ?? PlayerStatusBarSettings.instance;
  bool _current = false;
  bool _foreground = true;
  Timer? _metricsTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _settings.addListener(_sync);
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      await _settings.initialize();
    } catch (error) {
      debugPrint('Player status bar preference unavailable: $error');
    }
  }

  @override
  void didUpdateWidget(PlayerStatusBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings == widget.settings) return;
    (oldWidget.settings ?? PlayerStatusBarSettings.instance).removeListener(
      _sync,
    );
    _settings.addListener(_sync);
    unawaited(_initialize());
    _sync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _current = ModalRoute.isCurrentOf(context) ?? false;
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  @override
  void didChangeMetrics() {
    _metricsTimer?.cancel();
    if (!_hidden) return;
    _metricsTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted && _hidden) unawaited(BakaStatusBarVisibility.reapply());
    });
  }

  bool get _hidden =>
      _current &&
      _foreground &&
      _settings.value &&
      PlayerStatusBarSettings.supported;

  void _sync() => unawaited(BakaStatusBarVisibility.setHidden(this, _hidden));

  @override
  void dispose() {
    _metricsTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _settings.removeListener(_sync);
    unawaited(BakaStatusBarVisibility.setHidden(this, false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
