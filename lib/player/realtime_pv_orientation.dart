import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Scope the landscape request to the mounted PV surface, never to the saved
/// setting. Leaving the player restores the app's unrestricted orientation.
class RealtimePvOrientation extends StatefulWidget {
  const RealtimePvOrientation({super.key, required this.child});
  final Widget child;

  @override
  State<RealtimePvOrientation> createState() => _RealtimePvOrientationState();
}

class _RealtimePvOrientationState extends State<RealtimePvOrientation>
    with WidgetsBindingObserver {
  static Future<void> _pending = Future.value();

  void _request(bool landscape) {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    // Serialize enter/leave/resume so a delayed enter cannot relock a page
    // which has already been disposed.
    _pending = _pending
        .then(
          (_) => SystemChrome.setPreferredOrientations(
            landscape
                ? [
                    DeviceOrientation.landscapeLeft,
                    DeviceOrientation.landscapeRight,
                  ]
                : [],
          ),
        )
        .catchError((Object error) {
          debugPrint('PV orientation request unavailable: $error');
        });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _request(true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _request(true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _request(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
