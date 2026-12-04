import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'wallpaper_settings.dart';
import 'header_backdrop.dart';

/// AppShell and wallpaper settings opt in. Other routes, player/lyrics, MV
/// and popup colors stay independent. Scoped surfaces retain contrast.
class ThemeWallpaper extends StatelessWidget {
  const ThemeWallpaper({super.key, required this.child, this.settings});
  final Widget child;
  final WallpaperSettings? settings;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<WallpaperState>(
    valueListenable: settings ?? WallpaperSettings.instance,
    child: child,
    builder: (context, state, child) => WallpaperScope(
      active: state.active,
      // Always preserve the child slot and its ancestry: toggling a cosmetic
      // setting must not discard searches, scroll offsets or retained tabs.
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: RepaintBoundary(
                  key: const ValueKey('theme-wallpaper-layer'),
                  child: WallpaperImage(
                    imagePath: state.active ? state.imagePath : null,
                    options: state.options,
                    imageRevision: state.imageRevision,
                  ),
                ),
              ),
            ),
          ),
          child!,
        ],
      ),
    ),
  );
}

class WallpaperScope extends InheritedWidget {
  const WallpaperScope({super.key, required this.active, required super.child});

  final bool active;

  static bool activeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WallpaperScope>()?.active ??
      false;

  /// One policy for cards, search fields/chips and headers; no global palette
  /// mutation, so dialogs, player and the bottom dock keep their own colors.
  static Color surface(
    BuildContext context,
    Color color, {
    bool header = false,
  }) {
    if (!activeOf(context)) return color;
    if (MediaQuery.highContrastOf(context)) return color;
    return header ? Colors.transparent : color.withValues(alpha: .45);
  }

  @override
  bool updateShouldNotify(WallpaperScope oldWidget) =>
      active != oldWidget.active;
}

/// Small top bars have no built-in blur. Feather the background at the header
/// boundary, keeping foreground controls sharp and mounted across toggles.
class WallpaperHeaderBlur extends StatelessWidget {
  const WallpaperHeaderBlur({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      if (WallpaperScope.activeOf(context) &&
          !MediaQuery.highContrastOf(context))
        const Positioned.fill(child: HeaderBackdrop(sigma: 10.8)),
      child,
    ],
  );
}

/// Small headers share the wallpaper through the entire status-bar safe area.
/// Keep the surface and blur policy together so a transparent page cannot
/// accidentally retain Miuix's default opaque toolbar.
class WallpaperSmallTopAppBar extends StatelessWidget {
  const WallpaperSmallTopAppBar({
    super.key,
    required this.title,
    this.navigationIcon,
    this.actions,
    this.titlePadding = MiuixTopAppBarDefaults.titlePadding,
  });

  final String title;
  final Widget? navigationIcon;
  final List<Widget>? actions;
  final double titlePadding;

  @override
  Widget build(BuildContext context) => WallpaperHeaderBlur(
    child: MiuixSmallTopAppBar(
      title: title,
      titlePadding: titlePadding,
      navigationIcon: navigationIcon,
      actions: actions,
      color: WallpaperScope.surface(
        context,
        MiuixTheme.of(context).colors.surface,
        header: true,
      ),
    ),
  );
}

/// Shares FileImage's cache between the fixed background and settings preview.
/// Rust caps the long edge at 2048, so neither decodes the original huge photo.
/// Blur applies to the image only, never text/list content; there is no ticker.
class WallpaperImage extends StatelessWidget {
  const WallpaperImage({
    super.key,
    required this.imagePath,
    required this.options,
    this.imageRevision = 0,
  });

  final String? imagePath;
  final WallpaperOptions options;
  final int imageRevision;

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final base = theme.colors.surface;
    final path = imagePath;
    // Respect high contrast even when a user has chosen a light scrim.
    final scrim = MediaQuery.highContrastOf(context)
        ? math.max(.9, options.scrim)
        : options.scrim;
    return ColoredBox(
      color: base,
      child: path == null
          ? null
          : ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (options.fit == WallpaperFit.contain)
                    ImageFiltered(
                      imageFilter: ui.ImageFilter.blur(
                        sigmaX: math.max(24, options.blur),
                        sigmaY: math.max(24, options.blur),
                        tileMode: TileMode.clamp,
                      ),
                      child: Image(
                        image: _WallpaperFileImage(File(path), imageRevision),
                        key: const ValueKey('wallpaper-fill'),
                        fit: BoxFit.cover,
                        filterQuality: FilterQuality.medium,
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) => ColoredBox(color: base),
                      ),
                    ),
                  ImageFiltered(
                    enabled: options.blur > 0,
                    imageFilter: ui.ImageFilter.blur(
                      sigmaX: options.blur,
                      sigmaY: options.blur,
                      tileMode: TileMode.clamp,
                    ),
                    child: Image(
                      image: _WallpaperFileImage(File(path), imageRevision),
                      key: ValueKey((path, imageRevision)),
                      fit: options.fit == WallpaperFit.cover
                          ? BoxFit.cover
                          : BoxFit.contain,
                      alignment: Alignment.center,
                      filterQuality: FilterQuality.medium,
                      excludeFromSemantics: true,
                      errorBuilder: (_, _, _) => ColoredBox(color: base),
                    ),
                  ),
                  ColoredBox(
                    key: const ValueKey('wallpaper-scrim'),
                    color: base.withValues(alpha: scrim),
                  ),
                ],
              ),
            ),
    );
  }
}

/// FileImage otherwise reuses a live failed completer for the same pathname.
/// A successful reimport gets a new cache key, while background and preview
/// still share one decode for that revision.
class _WallpaperFileImage extends FileImage {
  const _WallpaperFileImage(super.file, this.revision);
  final int revision;

  @override
  bool operator ==(Object other) =>
      other is _WallpaperFileImage &&
      other.file.path == file.path &&
      other.scale == scale &&
      other.revision == revision;

  @override
  int get hashCode => Object.hash(file.path, scale, revision);
}
