import 'dart:io';

import 'package:flutter/material.dart';

import 'app_icon_settings.dart';

/// Used only by the Flutter bootstrap and the icon settings preview.
/// Native OS splash resources and other in-app imagery remain unchanged.
class AppStartupLogo extends StatelessWidget {
  const AppStartupLogo({super.key, this.settings, this.size = 192});

  final AppIconSettings? settings;
  final double size;

  Widget _defaultLogo() => Image.asset(
    defaultAppLogoAsset,
    width: size,
    height: size,
    fit: BoxFit.contain,
    semanticLabel: 'BakaMusic',
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AppIconState>(
    valueListenable: settings ?? AppIconSettings.instance,
    builder: (context, state, _) => state.imagePath == null
        ? _defaultLogo()
        : Image(
            image: _LogoFileImage(File(state.imagePath!), state.revision),
            key: ValueKey((state.imagePath, state.revision)),
            width: size,
            height: size,
            fit: BoxFit.contain,
            semanticLabel: 'BakaMusic',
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
