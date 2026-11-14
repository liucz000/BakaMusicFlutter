import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PlayerScreenAwakeSettings extends ValueNotifier<bool> {
  PlayerScreenAwakeSettings() : super(false);

  static final instance = PlayerScreenAwakeSettings();
  static const preferenceKey = 'player.keepScreenOn.v1';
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
              throw StateError('Could not save player screen preference');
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

class PlayerScreenAwake extends StatefulWidget {
  const PlayerScreenAwake({
    super.key,
    required this.child,
    this.settings,
    this.enabled,
  });
  final Widget child;
  final PlayerScreenAwakeSettings? settings;

  /// Overrides the music-page preference for active video or PV playback.
  final bool? enabled;

  @override
  State<PlayerScreenAwake> createState() => _PlayerScreenAwakeState();
}

class _PlayerScreenAwakeState extends State<PlayerScreenAwake>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('cc.baka.music/screen');
  static Future<void>? _pending;
  static final _owners = <Object, bool>{};
  static bool? _requested;
  PlayerScreenAwakeSettings get _settings =>
      widget.settings ?? PlayerScreenAwakeSettings.instance;
  bool _current = false;
  bool _foreground = true;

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
      debugPrint('Player screen preference unavailable: $error');
    }
  }

  @override
  void didUpdateWidget(PlayerScreenAwake oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings != widget.settings) {
      (oldWidget.settings ?? PlayerScreenAwakeSettings.instance).removeListener(
        _sync,
      );
      _settings.addListener(_sync);
      unawaited(_initialize());
    }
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

  void _sync() =>
      _request(_current && _foreground && (widget.enabled ?? _settings.value));

  void _request(bool enabled) {
    if (!PlayerScreenAwakeSettings.supported) return;
    _owners[this] = enabled;
    _updateScreen();
  }

  static void _updateScreen() {
    final enabled = _owners.values.any((enabled) => enabled);
    if (!PlayerScreenAwakeSettings.supported || _requested == enabled) return;
    _requested = enabled;
    final operation = (_pending ?? Future<void>.value()).then((_) async {
      try {
        await _channel.invokeMethod<void>('setKeepScreenOn', enabled);
      } on MissingPluginException {
        _requested = null;
      } on PlatformException catch (error) {
        _requested = null;
        debugPrint('Player screen state unavailable: $error');
      }
    });
    _pending = operation;
    unawaited(
      operation.whenComplete(() {
        if (identical(_pending, operation)) _pending = null;
      }),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settings.removeListener(_sync);
    if (_owners.remove(this) != null) _updateScreen();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
