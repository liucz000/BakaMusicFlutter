import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

SystemUiOverlayStyle bakaSystemBarStyle(Brightness brightness) =>
    (brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark)
        .copyWith(
          statusBarColor: Colors.transparent,
          systemStatusBarContrastEnforced: false,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarDividerColor: Colors.transparent,
          systemNavigationBarIconBrightness: brightness == Brightness.dark
              ? Brightness.light
              : Brightness.dark,
          // A contrast scrim can make a transparent navigation bar opaque.
          // Supply readable icons ourselves for both navigation modes.
          systemNavigationBarContrastEnforced: false,
        );

Future<void> enableBakaEdgeToEdge() async {
  // audio_service can execute main() before an Activity exists. Android's
  // flutter/platform handler drops SystemChrome requests while detached and
  // never replies; awaiting that request would permanently block bootstrap.
  // The root observer reapplies the style when the Activity resumes.
  if (!kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
    return;
  }
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await BakaStatusBarVisibility.reapply();
}

class BakaStatusBarVisibility {
  static const _channel = MethodChannel('cc.baka.music/screen');
  static final _owners = <Object>{};
  static Future<void>? _pending;
  static bool? _requested = false;

  static Future<void> setHidden(Object owner, bool hidden) {
    if (hidden) {
      _owners.add(owner);
    } else {
      _owners.remove(owner);
    }
    return _apply();
  }

  static Future<void> reapply() =>
      _owners.isEmpty ? Future<void>.value() : _apply(force: true);

  static Future<void> _apply({bool force = false}) {
    final hidden = _owners.isNotEmpty;
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS) ||
        (!force && hidden == _requested)) {
      return Future<void>.value();
    }
    _requested = hidden;
    late final Future<void> operation;
    operation = (_pending ?? Future<void>.value()).then((_) async {
      try {
        if (defaultTargetPlatform == TargetPlatform.android) {
          await _channel.invokeMethod<void>('setStatusBarHidden', hidden);
        } else {
          await SystemChrome.setEnabledSystemUIMode(
            hidden ? SystemUiMode.manual : SystemUiMode.edgeToEdge,
            overlays: hidden ? [SystemUiOverlay.bottom] : null,
          );
        }
      } on MissingPluginException {
        _requested = null;
      } on PlatformException catch (error) {
        _requested = null;
        debugPrint('Status bar visibility unavailable: $error');
      } finally {
        if (identical(_pending, operation)) _pending = null;
      }
    });
    _pending = operation;
    return operation;
  }
}

class BakaSystemBars extends StatefulWidget {
  const BakaSystemBars({
    super.key,
    required this.brightness,
    required this.child,
  });
  final Brightness brightness;
  final Widget child;

  @override
  State<BakaSystemBars> createState() => _BakaSystemBarsState();
}

class _BakaSystemBarsState extends State<BakaSystemBars>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // A service-started engine may attach its first widget tree only after
    // receiving resumed, so do not rely on observing the next resume event.
    unawaited(enableBakaEdgeToEdge());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(enableBakaEdgeToEdge());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: bakaSystemBarStyle(widget.brightness),
    child: widget.child,
  );
}
