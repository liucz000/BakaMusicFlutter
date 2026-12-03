import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'system_theme_colors.dart';

const appearanceSeedColors = <String, Color>{
  '蓝色': Color(0xFF3482FF),
  '绿色': Color(0xFF36D167),
  '紫色': Color(0xFF7C4DFF),
  '黄色': Color(0xFFFFB21D),
  '橙色': Color(0xFFFF5722),
  '粉色': Color(0xFFE91E63),
  '青色': Color(0xFF00BCD4),
};

enum AppDisplayMode { automatic, standard, car }

@immutable
class AppearanceOptions {
  const AppearanceOptions({
    this.mode = MiuixColorSchemeMode.system,
    this.seed,
    this.palette = MiuixThemePaletteStyle.tonalSpot,
    this.spec = MiuixThemeColorSpec.spec2021,
    this.autoCollapseNavigation = true,
    this.displayMode = AppDisplayMode.automatic,
  });

  final MiuixColorSchemeMode mode;
  final Color? seed;
  final MiuixThemePaletteStyle palette;
  final MiuixThemeColorSpec spec;
  final bool autoCollapseNavigation;
  final AppDisplayMode displayMode;
  bool get monet => switch (mode) {
    MiuixColorSchemeMode.monetSystem ||
    MiuixColorSchemeMode.monetLight ||
    MiuixColorSchemeMode.monetDark => true,
    _ => false,
  };

  AppearanceOptions copyWith({
    MiuixColorSchemeMode? mode,
    Color? seed,
    bool systemSeed = false,
    MiuixThemePaletteStyle? palette,
    MiuixThemeColorSpec? spec,
    bool? autoCollapseNavigation,
    AppDisplayMode? displayMode,
  }) => AppearanceOptions(
    mode: mode ?? this.mode,
    seed: systemSeed ? null : seed ?? this.seed,
    palette: palette ?? this.palette,
    spec: spec ?? this.spec,
    autoCollapseNavigation:
        autoCollapseNavigation ?? this.autoCollapseNavigation,
    displayMode: displayMode ?? this.displayMode,
  );

  Map<String, Object?> toJson() => {
    'mode': mode.name,
    'seed': seed?.toARGB32(),
    'palette': palette.name,
    'spec': spec.name,
    'autoCollapseNavigation': autoCollapseNavigation,
    'displayMode': displayMode.name,
  };

  factory AppearanceOptions.fromJson(Map<String, dynamic> json) {
    T read<T extends Enum>(List<T> values, dynamic name, T fallback) =>
        values.where((value) => value.name == name).firstOrNull ?? fallback;
    final seed = json['seed'];
    return AppearanceOptions(
      mode: read(
        MiuixColorSchemeMode.values,
        json['mode'],
        MiuixColorSchemeMode.system,
      ),
      seed: seed is int && seed >= 0 && seed <= 0xFFFFFFFF
          ? Color(seed | 0xFF000000)
          : null,
      palette: read(
        MiuixThemePaletteStyle.values,
        json['palette'],
        MiuixThemePaletteStyle.tonalSpot,
      ),
      spec: MiuixThemeColorSpec.spec2021,
      displayMode: read(
        AppDisplayMode.values,
        json['displayMode'],
        AppDisplayMode.automatic,
      ),
      autoCollapseNavigation: json['autoCollapseNavigation'] is bool
          ? json['autoCollapseNavigation'] as bool
          : true,
    );
  }
}

class AppearanceSettings extends ValueNotifier<AppearanceOptions> {
  AppearanceSettings() : super(const AppearanceOptions());
  static final instance = AppearanceSettings();
  static const preferenceKey = 'appearance.monetEnabled';
  static const optionsKey = 'appearance.options.v1';
  Future<void> _pending = Future.value();

  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.get(optionsKey);
    if (stored is String) {
      try {
        value = AppearanceOptions.fromJson(
          jsonDecode(stored) as Map<String, dynamic>,
        );
        return;
      } catch (_) {
        /* Corrupt settings fall back to the legacy preference. */
      }
    }
    value = AppearanceOptions(
      mode: prefs.get(preferenceKey) == true
          ? MiuixColorSchemeMode.monetSystem
          : MiuixColorSchemeMode.system,
    );
  }

  Future<void> update(AppearanceOptions Function(AppearanceOptions) change) {
    final operation = _pending.then((_) async {
      final next = change(value);
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(optionsKey, jsonEncode(next.toJson()))) {
        throw StateError('Could not save appearance settings');
      }
      value = next;
    });
    _pending = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> setMonetEnabled(bool enabled) => update(
    (old) => old.copyWith(
      mode: enabled
          ? MiuixColorSchemeMode.monetSystem
          : MiuixColorSchemeMode.system,
    ),
  );
}

class BakaAppearance extends StatefulWidget {
  const BakaAppearance({super.key, required this.child});

  final Widget child;

  @override
  State<BakaAppearance> createState() => _BakaAppearanceState();
}

class _BakaAppearanceState extends State<BakaAppearance>
    with WidgetsBindingObserver {
  MiuixColors? _light;
  MiuixColors? _dark;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppearanceSettings.instance.addListener(_refresh);
    _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final request = ++_request;
    final options = AppearanceSettings.instance.value;
    if (!options.monet || options.seed != null) return;
    // Load both brightness variants together so switching never uses stale colors.
    final colors = await loadSystemThemeColors();
    if (!mounted || request != _request) return;
    setState(() {
      _light = colors.light;
      _dark = colors.dark;
    });
  }

  @override
  void dispose() {
    AppearanceSettings.instance.removeListener(_refresh);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<AppearanceOptions>(
        valueListenable: AppearanceSettings.instance,
        builder: (context, options, child) {
          // Keep platform refresh/race protection here; custom seeds use the library
          // controller directly. No key changes: navigation and playback stay mounted.
          final platform = options.monet && options.seed == null;
          final mode = platform
              ? switch (options.mode) {
                  MiuixColorSchemeMode.monetLight => MiuixColorSchemeMode.light,
                  MiuixColorSchemeMode.monetDark => MiuixColorSchemeMode.dark,
                  _ => MiuixColorSchemeMode.system,
                }
              : options.mode;
          return MiuixThemeController(
            colorSchemeMode: mode,
            keyColor: options.seed,
            paletteStyle: options.palette,
            colorSpec: MiuixThemeColorSpec.spec2021,
            lightColors: platform
                ? (_light ?? miuixMonetSystemColors(dark: false))
                : null,
            darkColors: platform
                ? (_dark ?? miuixMonetSystemColors(dark: true))
                : null,
            child: child!,
          );
        },
        child: widget.child,
      );
}
