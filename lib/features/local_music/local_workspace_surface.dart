import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../ui/wallpaper/theme_wallpaper.dart';

Color localWorkspaceSurface(BuildContext context) =>
    WallpaperScope.activeOf(context)
    ? Colors.transparent
    : MiuixTheme.of(context).colors.surface;
