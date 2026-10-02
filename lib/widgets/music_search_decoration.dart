import 'package:flutter/material.dart';

import '../ui/wallpaper/theme_wallpaper.dart';

InputDecoration musicSearchDecoration(
  BuildContext context,
  String hint, {
  Widget? suffix,
  bool showSearchIcon = true,
  bool compact = false,
}) => InputDecoration(
  hintText: hint,
  prefixIcon: showSearchIcon
      ? const Icon(Icons.search_rounded, size: 22)
      : null,
  suffixIcon: suffix,
  filled: true,
  fillColor: WallpaperScope.surface(
    context,
    Theme.of(context).colorScheme.surfaceContainerLow,
  ),
  isDense: true,
  contentPadding: EdgeInsets.symmetric(
    horizontal: 16,
    vertical: compact ? 12 : 14,
  ),
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(28),
    borderSide: BorderSide.none,
  ),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(28),
    borderSide: BorderSide.none,
  ),
);
