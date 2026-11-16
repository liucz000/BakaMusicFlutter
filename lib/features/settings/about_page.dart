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
import '../../services/workspace_application.dart';
import '../../services/workspace_runtime.dart';
import '../../widgets/workspace_version_preference.dart';
import '../../ui/adaptive/adaptive_dialog.dart';
import '../../widgets/baka_card.dart';
import 'about_background.dart';

const _usdtEvmAddress = '0xf8514927a34eac13ff7807a6428e20b7afd49e84';
const _usdtTronAddress = 'TPnm9KKrcS7u1v8AZxnxC2CZSPRtwWqFrK';

enum _UsdtNetwork {
  bep20('BNB Smart Chain', 'BEP20', _usdtEvmAddress, 'usdt-evm.png'),
  trc20('Tron', 'TRC20', _usdtTronAddress, 'usdt-tron.png'),
  erc20('Ethereum', 'ERC20', _usdtEvmAddress, 'usdt-evm.png');

  const _UsdtNetwork(this.name, this.standard, this.address, this.qrFile);
  final String name;
  final String standard;
  final String address;
  final String qrFile;
}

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
  bool _showUsdtSupport = false;
  bool _usdtAddressCopied = false;
  bool _usdtCopyFailed = false;
  _UsdtNetwork _usdtNetwork = _UsdtNetwork.bep20;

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

  Widget _link(String title, String? summary, String url) =>
      MiuixArrowPreference(
        title: tr(title),
        summary: summary == null ? null : tr(summary),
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

  Future<void> _copyUsdtAddress() async {
    try {
      final network = _usdtNetwork;
      await Clipboard.setData(ClipboardData(text: network.address));
      if (mounted) {
        setState(() {
          _usdtAddressCopied = network == _usdtNetwork;
          _usdtCopyFailed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _usdtCopyFailed = true);
    }
  }

  Widget _usdtDialog() {
    final theme = MiuixTheme.of(context);
    return AdaptiveOverlayDialog(
      show: _showUsdtSupport,
      title: tr('USDT 支持'),
      summary: tr('选择网络，再扫码或复制地址'),
      onDismissRequest: () => setState(() => _showUsdtSupport = false),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final network in _UsdtNetwork.values)
                ChoiceChip(
                  key: ValueKey('usdt-network-${network.standard}'),
                  label: Text(network.standard),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 8),
                  selected: network == _usdtNetwork,
                  selectedColor: theme.colors.primary,
                  backgroundColor: theme.colors.surfaceContainer,
                  labelStyle: theme.textStyles.body2.copyWith(
                    color: network == _usdtNetwork
                        ? theme.colors.onPrimary
                        : theme.colors.onSurfaceContainer,
                  ),
                  showCheckmark: false,
                  onSelected: (_) => setState(() {
                    _usdtNetwork = network;
                    _usdtAddressCopied = false;
                    _usdtCopyFailed = false;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            _usdtNetwork.name,
            textAlign: TextAlign.center,
            style: theme.textStyles.title4.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Image.asset(
                    'assets/about/${_usdtNetwork.qrFile}',
                    key: ValueKey('usdt-qr-${_usdtNetwork.standard}'),
                    fit: BoxFit.contain,
                    semanticLabel: tr('USDT 收款二维码，{0} 网络', [
                      '${_usdtNetwork.name} (${_usdtNetwork.standard})',
                    ]),
                    filterQuality: FilterQuality.none,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          SelectableText(
            _usdtNetwork.address,
            key: const ValueKey('usdt-address'),
            textAlign: TextAlign.center,
            style: theme.textStyles.body2.copyWith(
              fontSize: 12,
              color: theme.colors.onSurfaceVariantSummary,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            tr('转账时，请选择上方对应网络的 USDT。'),
            textAlign: TextAlign.center,
            style: theme.textStyles.body2.copyWith(
              fontSize: 12,
              color: theme.colors.onSurfaceVariantSummary,
            ),
          ),
          const SizedBox(height: 16),
          MiuixButton(
            onPressed: _copyUsdtAddress,
            child: Semantics(
              liveRegion: true,
              child: Text(tr(_usdtAddressCopied ? '地址已复制' : '复制收款地址')),
            ),
          ),
          if (_usdtCopyFailed)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(tr('复制失败，请长按地址手动复制。'), textAlign: TextAlign.center),
              ),
            ),
        ],
      ),
    );
  }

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
                                    tr('把日常，调到喜欢的频率'),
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
                            _group('应用信息', [
                              WorkspaceVersionPreference(
                                version: _version,
                                runtime:
                                    widget.runtime ??
                                    WorkspaceApplication.current?.runtime,
                              ),
                            ]),
                            _group('幕后 · GitHub', [
                              _link(
                                '@Zencok',
                                null,
                                'https://github.com/Zencok',
                              ),
                              _link(
                                '@Toskysun',
                                null,
                                'https://github.com/Toskysun',
                              ),
                            ]),
                            _group('保持联络', [
                              _link(
                                'Telegram 频道',
                                '更新与公告，订阅就能收到',
                                'https://t.me/bakaisu',
                              ),
                              _link(
                                'Telegram 群组',
                                '聊聊歌，也聊聊你的使用发现',
                                'https://t.me/mvscute',
                              ),
                              _link(
                                'QQ 群组',
                                '找到同好，让歌单多一点惊喜',
                                'https://qm.qq.com/q/VNyG9RoygE',
                              ),
                            ]),
                            _group('给开发加点动力', [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  16,
                                  16,
                                  4,
                                ),
                                child: Text(
                                  tr('如果听得开心，欢迎留下一份心意，陪我们打磨下一版。'),
                                  style: theme.textStyles.body2.copyWith(
                                    color: theme.colors.onSurfaceVariantSummary,
                                  ),
                                ),
                              ),
                              _link(
                                '爱发电',
                                '前往 Zencok 的主页',
                                'https://afdian.com/a/zencok',
                              ),
                              MiuixArrowPreference(
                                title: tr('USDT 支持'),
                                summary: tr('扫码支持 · 三种网络可选'),
                                onClick: () => setState(() {
                                  _usdtAddressCopied = false;
                                  _usdtCopyFailed = false;
                                  _showUsdtSupport = true;
                                }),
                              ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  4,
                                  16,
                                  16,
                                ),
                                child: Text(
                                  tr('支持完全自愿，不影响任何功能的使用。'),
                                  style: theme.textStyles.body2.copyWith(
                                    color: theme.colors.onSurfaceVariantSummary,
                                  ),
                                ),
                              ),
                            ]),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 20),
                              child: Text(
                                tr('下一首见。'),
                                textAlign: TextAlign.center,
                                style: theme.textStyles.body2.copyWith(
                                  color: theme.colors.onSurfaceVariantSummary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        _linkDialog(),
                        _usdtDialog(),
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
