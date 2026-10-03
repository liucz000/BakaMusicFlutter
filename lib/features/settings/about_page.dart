// Layout and scroll choreography ported from miuix example/AboutPage.kt.
// Copyright 2025-2026, compose-miuix-ui contributors
// SPDX-License-Identifier: Apache-2.0
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/app_locale.dart';
import '../../services/backup_file_service.dart';
import '../../services/workspace_application.dart';
import '../../services/workspace_runtime.dart';
import '../../widgets/workspace_version_preference.dart';
import '../../ui/adaptive/adaptive_page_route.dart';
import '../../ui/adaptive/adaptive_dialog.dart';
import '../../widgets/baka_card.dart';
import 'about_background.dart';

class AboutPage extends StatefulWidget {
  const AboutPage({super.key, this.runtime});
  final WorkspaceRuntime? runtime;

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  final _scroll = ScrollController();
  String _version = '';
  String? _failedLink;
  bool _openingLink = false;

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) setState(() => _version = info.version);
    } catch (_) {
      // Leave the product description visible if package metadata is absent.
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _open(String url) async {
    if (_openingLink) return;
    _openingLink = true;
    try {
      if (await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // Keep the address available when the system has no URL handler.
    } finally {
      _openingLink = false;
    }
    if (mounted) setState(() => _failedLink = url);
  }

  Widget _link(String title, String summary, String url) =>
      MiuixArrowPreference(
        title: tr(title),
        summary: tr(summary),
        onClick: () => _open(url),
      );

  Widget _group(String title, List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      MiuixSmallTitle(tr(title)),
      ClipPath(
        clipper: const ShapeBorderClipper(
          shape: MiuixSquircleBorder(cornerRadius: 16),
        ),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: BakaCard(
            cornerRadius: 16,
            insideMargin: EdgeInsets.zero,
            colors: MiuixCardColors(
              color: MiuixTheme.of(context).colors.surfaceContainer
                  .withValues(alpha: 0.86),
              contentColor: MiuixTheme.of(context).colors.onSurfaceContainer,
            ),
            child: Column(children: children),
          ),
        ),
      ),
      const SizedBox(height: 12),
    ],
  );

  Widget _linkDialog() => AdaptiveOverlayDialog(
    show: _failedLink != null,
    title: tr('链接未打开'),
    summary: tr('请复制链接后，在浏览器中打开。'),
    onDismissRequest: () => setState(() => _failedLink = null),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SelectableText(_failedLink ?? ''),
        const SizedBox(height: 16),
        MiuixButton(
          onPressed: () async {
            final link = _failedLink;
            if (link == null) return;
            await Clipboard.setData(ClipboardData(text: link));
            if (mounted) setState(() => _failedLink = null);
          },
          child: Text(tr('复制链接')),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final theme = MiuixTheme.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final heroExtent = 400.0 + (scale - 1).clamp(0, 2) * 100;
    return AnimatedBuilder(
      animation: _scroll,
      builder: (context, _) {
        final progress =
            (_scroll.hasClients ? _scroll.offset / heroExtent : 0.0).clamp(
              0.0,
              1.0,
            );
        Widget fade(double start, Widget child) {
          final value = ((progress - start) / 0.15).clamp(0.0, 1.0);
          return Opacity(
            opacity: 1 - value,
            child: Transform.scale(scale: 1 - value * 0.05, child: child),
          );
        }

        return Material(
          color: theme.colors.surface,
          child: Stack(
            children: [
              Positioned.fill(child: AboutBackground(opacity: 1 - progress)),
              MiuixScaffold(
                containerColor: Colors.transparent,
                topBar: ClipRect(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(
                      sigmaX: progress == 1 ? 20 : 0,
                      sigmaY: progress == 1 ? 20 : 0,
                    ),
                    child: MiuixSmallTopAppBar(
                      title: tr('关于'),
                      color: progress == 1
                          ? theme.colors.surface.withValues(alpha: 0.9)
                          : Colors.transparent,
                      titleColor: theme.colors.onSurface.withValues(
                        alpha: ((progress - 0.35) / 0.65).clamp(0.0, 1.0),
                      ),
                      navigationIcon: MiuixIconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        child: MiuixIcon(
                          icon: Icons.arrow_back_rounded,
                          contentDescription: tr('返回'),
                        ),
                      ),
                    ),
                  ),
                ),
                content: (padding) => LayoutBuilder(
                  builder: (context, bounds) {
                    final inset = ((bounds.maxWidth - 680) / 2).clamp(
                      12.0,
                      double.infinity,
                    );
                    return Stack(
                      children: [
                        Positioned(
                          top: padding.top + 92,
                          left: inset,
                          right: inset,
                          child: IgnorePointer(
                            child: Column(
                              children: [
                                fade(
                                  0.35,
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(24),
                                    child: ColoredBox(
                                      color: Colors.white,
                                      child: SizedBox.square(
                                        dimension: 88,
                                        child: Center(
                                          child: Image.asset(
                                            'assets/branding/logo.png',
                                            width: 74,
                                            height: 74,
                                            excludeFromSemantics: true,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                fade(
                                  0.20,
                                  Text(
                                    'BakaMusic',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 35,
                                      fontWeight: FontWeight.bold,
                                      color: theme.colors.onBackground,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 5),
                                fade(
                                  0,
                                  Text(
                                    tr('让喜欢的音乐，常伴左右'),
                                    textAlign: TextAlign.center,
                                    style: theme.textStyles.body2.copyWith(
                                      color: theme.colors.onBackground,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        ListView(
                          key: const PageStorageKey('about-scroll'),
                          controller: _scroll,
                          padding: EdgeInsets.fromLTRB(
                            inset + padding.left,
                            padding.top,
                            inset + padding.right,
                            padding.bottom + 24,
                          ),
                          children: [
                            SizedBox(height: heroExtent),
                            _group('关于 BakaMusic', [
                              WorkspaceVersionPreference(
                                version: _version,
                                runtime:
                                    widget.runtime ??
                                    WorkspaceApplication.current?.runtime,
                              ),
                            ]),
                            _group('软件作者', [
                              _link(
                                '@Zencok',
                                'GitHub',
                                'https://github.com/Zencok',
                              ),
                              _link(
                                '@Toskysun',
                                'GitHub',
                                'https://github.com/Toskysun',
                              ),
                            ]),
                            _group('一起听歌', [
                              _link(
                                'Telegram 群组',
                                '分享音乐，交流使用心得',
                                'https://t.me/mvscute',
                              ),
                              _link(
                                'QQ 群组',
                                '分享音乐，交流使用心得',
                                'https://qm.qq.com/q/VNyG9RoygE',
                              ),
                            ]),
                            _group('支持开发者', [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  16,
                                  16,
                                  4,
                                ),
                                child: Text(
                                  tr(
                                    '如果 BakaMusic 为你带来了好心情，欢迎请我们喝杯咖啡。你的支持会帮助我们继续维护和改进 BakaMusic。',
                                  ),
                                  style: theme.textStyles.body2.copyWith(
                                    color: theme.colors.onSurfaceVariantSummary,
                                  ),
                                ),
                              ),
                              for (final method in const ['wechat', 'alipay'])
                                MiuixArrowPreference(
                                  title: tr(
                                    method == 'wechat' ? '微信支持' : '支付宝支持',
                                  ),
                                  onClick: () => Navigator.of(context).push(
                                    AdaptivePageRoute<void>(
                                      settings: RouteSettings(
                                        name: '/about/support/$method',
                                      ),
                                      builder: (_) =>
                                          SponsorCodePage(method: method),
                                    ),
                                  ),
                                ),
                            ]),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 20),
                              child: Text(
                                tr('让喜欢的音乐，常伴左右'),
                                textAlign: TextAlign.center,
                                style: theme.textStyles.body2.copyWith(
                                  color: theme.colors.onSurfaceVariantSummary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        _linkDialog(),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class SponsorCodePage extends StatefulWidget {
  const SponsorCodePage({super.key, required this.method})
    : assert(method == 'wechat' || method == 'alipay');
  final String method;

  @override
  State<SponsorCodePage> createState() => _SponsorCodePageState();
}

class _SponsorCodePageState extends State<SponsorCodePage> {
  bool _saving = false;
  String? _message;

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      final data = await rootBundle.load('assets/about/${widget.method}.jpg');
      final destination = await BackupFileService.saveBytes(
        'BakaMusic-${widget.method}.jpg',
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        mimeType: 'image/jpeg',
      );
      if (mounted && destination != null) {
        setState(() => _message = tr('收款码已保存'));
      }
    } catch (_) {
      if (mounted) setState(() => _message = tr('保存失败，请重试'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final theme = MiuixTheme.of(context);
    return MiuixScaffold(
      topBar: MiuixSmallTopAppBar(
        title: tr(widget.method == 'wechat' ? '微信支持' : '支付宝支持'),
        navigationIcon: MiuixIconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: MiuixIcon(
            icon: Icons.arrow_back_rounded,
            contentDescription: tr('返回'),
          ),
        ),
      ),
      content: (padding) => LayoutBuilder(
        builder: (context, bounds) {
          final inset = ((bounds.maxWidth - 440) / 2).clamp(
            16.0,
            double.infinity,
          );
          return ListView(
            padding: padding + EdgeInsets.fromLTRB(inset, 16, inset, 24),
            children: [
              BakaCard(
                insideMargin: EdgeInsets.zero,
                child: AspectRatio(
                  // Reserve the original image geometry before async decoding.
                  aspectRatio: widget.method == 'wechat' ? 1461 / 1989 : 2 / 3,
                  child: Image.asset(
                    'assets/about/${widget.method}.jpg',
                    fit: BoxFit.contain,
                    semanticLabel: tr(
                      widget.method == 'wechat' ? '微信收款码' : '支付宝收款码',
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                tr('支持完全自愿，不会解锁任何额外功能，也不会影响 App 的正常使用。'),
                textAlign: TextAlign.center,
                style: theme.textStyles.body2.copyWith(
                  color: theme.colors.onSurfaceVariantSummary,
                ),
              ),
              const SizedBox(height: 16),
              MiuixButton(
                onPressed: _saving ? null : _save,
                child: Text(tr(_saving ? '正在保存' : '保存收款码')),
              ),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(_message!, textAlign: TextAlign.center),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
