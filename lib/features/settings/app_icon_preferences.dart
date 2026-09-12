import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../rust/wallpaper.dart';
import '../../ui/appearance_photo_picker.dart';
import '../../ui/branding/app_icon_desktop.dart';
import '../../ui/branding/app_icon_settings.dart';
import '../../ui/branding/app_startup_logo.dart';

/// Hosted inside its destination's card; both stores own separate copies and
/// preference keys, including when the user explicitly copies the other image.
class AppIconPreferences extends StatefulWidget {
  const AppIconPreferences({
    super.key,
    required this.settings,
    required this.otherSettings,
    this.pickImage,
    this.desktop,
    this.onSystemFeedback,
  });

  final AppIconSettings settings;
  final AppIconSettings otherSettings;
  final Future<String?> Function(AppIconTarget)? pickImage;
  final AppIconDesktop? desktop;
  final ValueChanged<String>? onSystemFeedback;

  @override
  State<AppIconPreferences> createState() => _AppIconPreferencesState();
}

class _AppIconPreferencesState extends State<AppIconPreferences> {
  AppIconSettings get _settings => widget.settings;
  bool get _isDesktop => _settings.target == AppIconTarget.desktop;
  late final _defaultDesktop = AppIconDesktop();
  AppIconDesktop get _desktop => widget.desktop ?? _defaultDesktop;
  bool _busy = false;
  (String, bool)? _feedback;

  String get _savedMessage => !_isDesktop
      ? '启动图案已更新，下次打开应用时显示'
      : _desktop.isIOS
      ? '图片已选好，请继续导出桌面图标'
      : '图片已选好，请继续添加或更新桌面图标';

  Future<void> _run(
    Future<String?> Function() action, {
    bool systemAction = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _feedback = null;
    });
    (String, bool)? feedback;
    try {
      final message = await action();
      if (message != null) feedback = (message, false);
    } catch (error) {
      feedback = (
        systemAction
            ? '桌面图标操作未完成，已选图片保持不变，请重试'
            : switch (error) {
                WallpaperException(code: 'wallpaper_size') =>
                  '图片过大，请选择 20 MB、3200 万像素以内的图片',
                WallpaperException(
                  code: 'wallpaper_format' || 'wallpaper_decode',
                ) =>
                  '图片格式或内容异常，请选择有效的 JPG、PNG 或 WebP 图片',
                _ => '图片保存失败，原设置已保留，请重试',
              },
        true,
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _feedback = feedback;
        });
        if (systemAction && _desktop.isAndroid && feedback != null) {
          widget.onSystemFeedback?.call(tr(feedback.$1));
        }
      }
    }
  }

  Future<void> _choose() => _run(() async {
    final settings = _settings;
    final picker = widget.pickImage;
    if (picker == null) {
      final changed = await AppearancePhotoPicker.choose(
        purpose: _isDesktop
            ? AppearancePhotoPurpose.desktopIcon
            : AppearancePhotoPurpose.startupLogo,
        importImage: settings.importImage,
      );
      if (!changed) return null;
    } else {
      final path = await picker(settings.target);
      if (path == null) return null;
      await settings.importImage(path);
    }
    return _savedMessage;
  });

  Future<void> _copyOther() => _run(() async {
    final path = widget.otherSettings.value.imagePath;
    if (path == null) return null;
    await _settings.importImage(path);
    return _savedMessage;
  });

  Future<void> _reset() => _run(() async {
    await _settings.reset();
    return !_isDesktop
        ? '启动图案已恢复默认'
        : _desktop.isIOS
        ? '已恢复默认图片，请重新导出桌面图标'
        : '已恢复默认图片，请重新添加或更新桌面图标';
  });

  Future<void> _applyDesktop() => _run(() async {
    final result = await _desktop.apply(await _settings.desktopImageBytes());
    return switch (result) {
      DesktopIconResult.requested => '已发送添加请求，请在系统弹窗中确认；桌面添加结果以系统为准',
      DesktopIconResult.updated => '桌面快捷方式图标已提交更新，请返回桌面查看',
      DesktopIconResult.saved => '图标已导出，请按下方步骤添加到主屏幕',
      DesktopIconResult.cancelled => null,
      DesktopIconResult.unavailable => '当前系统或桌面未开放此操作，已选图片保持不变',
      DesktopIconResult.rateLimited => '桌面更新频率受系统限制，请稍后重试',
      DesktopIconResult.permissionDenied =>
        '桌面快捷方式权限已关闭，请在系统设置 → 应用管理 → BakaMusic → 其他权限中允许创建桌面快捷方式，然后重试',
    };
  }, systemAction: true);

  Widget _note(String text, {bool error = false, bool live = false}) {
    final theme = MiuixTheme.of(context);
    return Semantics(
      liveRegion: live,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Text(
          tr(text),
          style: theme.textStyles.body2.copyWith(
            color: error
                ? theme.colors.error
                : theme.colors.onSurfaceVariantSummary,
          ),
        ),
      ),
    );
  }

  Widget _preview(AppIconState state) {
    final theme = MiuixTheme.of(context);
    final image = Semantics(
      label: _isDesktop ? tr('桌面图标预览') : tr('启动图案预览'),
      child: AppStartupLogo(settings: _settings, size: 80),
    );
    final description = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          state.imagePath == null ? tr('默认图案') : tr('自选图片'),
          style: theme.textStyles.subtitle.copyWith(
            color: theme.colors.onSurface,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _isDesktop
              ? tr('在桌面上，用喜欢的图片打开 BakaMusic。')
              : tr('打开应用时显示你喜欢的图案；最先出现的系统启动画面保持原样。'),
          style: theme.textStyles.body2.copyWith(
            color: theme.colors.onSurfaceVariantSummary,
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final fontSize = theme.textStyles.body2.fontSize ?? 14;
          final scale =
              MediaQuery.textScalerOf(context).scale(fontSize) / fontSize;
          // Large text on a narrow screen needs the full card width, rather
          // than a tall, word-by-word column beside the image.
          if (constraints.maxWidth / scale < 220) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [image, const SizedBox(height: 12), description],
            );
          }
          return Row(
            children: [
              image,
              const SizedBox(width: 16),
              Expanded(child: description),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_settings, widget.otherSettings]),
      builder: (context, _) {
        final state = _settings.value;
        final prefix = _settings.target.name;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MiuixSmallTitle(
              _isDesktop ? tr('桌面图标') : tr('启动图案'),
              insideMargin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            ),
            _preview(state),
            MiuixArrowPreference(
              key: ValueKey('$prefix-icon-picker'),
              title: _isDesktop ? tr('选择桌面图标') : tr('选择启动图片'),
              summary: _busy
                  ? tr('正在处理图标…')
                  : state.asset == null
                  ? tr('选择照片')
                  : tr('更换照片'),
              enabled: !_busy,
              onClick: _choose,
            ),
            _note('图片会居中裁剪为正方形，原照片保持不变'),
            if (state.missing) _note('原图片已丢失，暂时显示默认图案，请重新选择', error: true),
            if (widget.otherSettings.value.imagePath != null)
              MiuixArrowPreference(
                key: ValueKey('$prefix-icon-copy'),
                title: _isDesktop ? tr('使用启动图案') : tr('使用桌面图标图片'),
                summary: tr('使用相同图片，之后仍可分别更换'),
                enabled: !_busy,
                onClick: _copyOther,
              ),
            if (state.asset != null)
              MiuixArrowPreference(
                key: ValueKey('$prefix-icon-reset'),
                title: _isDesktop ? tr('恢复默认图片') : tr('恢复默认图案'),
                summary: _isDesktop ? tr('恢复后请更新桌面图标，旧快捷方式可手动移除') : null,
                enabled: !_busy,
                onClick: _reset,
              ),
            if (_isDesktop) ...[
              MiuixArrowPreference(
                key: const ValueKey('app-icon-desktop'),
                title: _desktop.isIOS ? tr('导出桌面图标') : tr('添加或更新桌面图标'),
                summary: _busy
                    ? tr('正在处理图标…')
                    : _desktop.isIOS
                    ? tr('保存到“文件”，再通过快捷指令添加到主屏幕')
                    : tr('选中的照片会成为新的桌面图标，原来的应用图标仍会保留'),
                enabled:
                    !_busy &&
                    !state.missing &&
                    (_desktop.isAndroid || _desktop.isIOS),
                onClick: _applyDesktop,
              ),
              if (_desktop.isIOS)
                _note(
                  '1. 导出图标到“文件”。\n2. 打开“快捷指令”，新建“打开 App”操作并选择 BakaMusic。\n3. 选择“添加到主屏幕”，点图标 → 选取文件，使用刚导出的 PNG。\n4. 再次更换图片时，重复上述步骤；旧入口在主屏幕中手动移除。',
                )
              else if (_desktop.isAndroid)
                _note('首次添加时请按系统提示确认。更换照片后，再点一次即可更新桌面图标。')
              else
                _note('添加桌面图标适用于 Android 和 iOS。你仍可在这里更换启动图案与壁纸。'),
            ],
            if (_feedback case final feedback?)
              _note(feedback.$1, error: feedback.$2, live: true),
          ],
        );
      },
    );
  }
}
