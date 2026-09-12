import 'dart:io';

import 'package:flutter/material.dart';

import 'app_icon_settings.dart';

/// Used only by the Flutter bootstrap and the icon settings preview.
/// Native OS splash resources and other in-app imagery remain unchanged.
class AppStartupLogo extends StatefulWidget {
  const AppStartupLogo({
    super.key,
    this.settings,
    this.size = 192,
    this.holdFirstFrame = false,
  });

  final AppIconSettings? settings;
  final double size;
  final bool holdFirstFrame;

  @override
  State<AppStartupLogo> createState() => _AppStartupLogoState();
}

class _AppStartupLogoState extends State<AppStartupLogo> {
  bool _holdingFirstFrame = false;

  @override
  void initState() {
    super.initState();
    if (widget.holdFirstFrame) {
      WidgetsBinding.instance.deferFirstFrame();
      _holdingFirstFrame = true;
    }
  }

  void _releaseFirstFrame() {
    if (!_holdingFirstFrame) return;
    _holdingFirstFrame = false;
    WidgetsBinding.instance.allowFirstFrame();
  }

  Widget _imageFrame(
    BuildContext context,
    Widget child,
    int? frame,
    bool synchronous,
  ) {
    // Keep the native launch screen until this frame contains decoded pixels,
    // not merely an Image widget with an empty asynchronous image stream.
    if (frame != null) _releaseFirstFrame();
    return child;
  }

  @override
  void dispose() {
    // Startup can finish (or fail) before decoding: never block the next app.
    _releaseFirstFrame();
    super.dispose();
  }

  Widget _defaultLogo() => Image.asset(
    defaultAppLogoAsset,
    width: widget.size,
    height: widget.size,
    fit: BoxFit.contain,
    semanticLabel: 'BakaMusic',
    frameBuilder: _imageFrame,
    errorBuilder: (context, error, stackTrace) {
      _releaseFirstFrame();
      return SizedBox.square(dimension: widget.size);
    },
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AppIconState>(
    valueListenable: widget.settings ?? AppIconSettings.instance,
    builder: (context, state, _) => state.imagePath == null
        ? _defaultLogo()
        : Image(
            image: _LogoFileImage(File(state.imagePath!), state.revision),
            key: ValueKey((state.imagePath, state.revision)),
            width: widget.size,
            height: widget.size,
            fit: BoxFit.contain,
            semanticLabel: 'BakaMusic',
            frameBuilder: _imageFrame,
            errorBuilder: (context, error, stackTrace) => _defaultLogo(),
          ),
  );
}

// Repaired content at the same path needs a fresh completer, not just a new
// widget key; preview and startup still share one decode for each revision.
class _LogoFileImage extends FileImage {
  const _LogoFileImage(super.file, this.revision);
  final int revision;

  @override
  bool operator ==(Object other) =>
      other is _LogoFileImage &&
      other.file.path == file.path &&
      other.scale == scale &&
      other.revision == revision;

  @override
  int get hashCode => Object.hash(file.path, scale, revision);
}
