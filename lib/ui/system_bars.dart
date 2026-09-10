import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

Future<void> enableBakaEdgeToEdge() =>
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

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
