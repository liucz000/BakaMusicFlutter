import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import '../core/app_log.dart';
import '../l10n/app_locale.dart';
import '../services/backup_file_service.dart';
import '../widgets/baka_card.dart';
import 'adaptive/app_page_transitions.dart';
import 'system_bars.dart';

typedef StartupReportSaver = Future<String?> Function(String name, String text);

/// Independent of restored preferences, playback and the workspace shell.
class BootstrapErrorApp extends StatelessWidget {
  const BootstrapErrorApp({
    super.key,
    required this.error,
    this.stack,
    this.service,
    this.saveReport,
  });

  final Object error;
  final StackTrace? stack;
  final AppLog? service;
  final StartupReportSaver? saveReport;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AppLocale.instance,
    builder: (context, _) {
      // Resolve translations even when bootstrap failed before locale restore.
      activeLanguage = AppLocale.instance.effectiveLocale.toLanguageTag();
      // Shared default palette, without preferences or dynamic-color channels.
      return MiuixThemeController(
        child: Builder(
          builder: (context) {
            final theme = MiuixTheme.of(context);
            return MaterialApp(
              title: 'BakaMusic',
              debugShowCheckedModeBanner: false,
              locale: AppLocale.instance.locale,
              supportedLocales: AppLocale.supportedLocales,
              localizationsDelegates: AppLocale.delegates,
              localeListResolutionCallback: AppLocale.resolve,
              theme: ThemeData(
                useMaterial3: true,
                brightness: theme.brightness,
                scaffoldBackgroundColor: theme.colors.surface,
                pageTransitionsTheme: appPageTransitionsTheme,
                colorScheme:
                    ColorScheme.fromSeed(
                      seedColor: theme.colors.primary,
                      brightness: theme.brightness,
                    ).copyWith(
                      primary: theme.colors.primary,
                      onPrimary: theme.colors.onPrimary,
                      surface: theme.colors.surface,
                      onSurface: theme.colors.onSurface,
                    ),
              ),
              builder: (context, child) =>
                  AnnotatedRegion<SystemUiOverlayStyle>(
                    value: bakaSystemBarStyle(theme.brightness),
                    child: child!,
                  ),
              home: _StartupFailurePage(
                error: error,
                stack: stack,
                service: service ?? AppLog.instance,
                saveReport: saveReport ?? _saveReport,
              ),
            );
          },
        ),
      );
    },
  );

  static Future<String?> _saveReport(String name, String text) =>
      BackupFileService.save(name, text, mimeType: 'text/plain');
}

class _StartupFailurePage extends StatefulWidget {
  const _StartupFailurePage({
    required this.error,
    required this.stack,
    required this.service,
    required this.saveReport,
  });

  final Object error;
  final StackTrace? stack;
  final AppLog service;
  final StartupReportSaver saveReport;

  @override
  State<_StartupFailurePage> createState() => _StartupFailurePageState();
}

class _StartupFailurePageState extends State<_StartupFailurePage> {
  final _occurredAt = DateTime.now();
  bool _expanded = false;
  bool _busy = false;
  String? _notice;

  String get _report => [
    'BakaMusic — Startup failure',
    '${tr('发生时间')}: ${_occurredAt.toIso8601String()}',
    '${tr('运行环境')}: ${widget.service.environment.isEmpty ? tr('未获取到运行环境') : widget.service.environment}',
    '',
    '${widget.error}',
    if (widget.stack != null) '\n${widget.stack}',
  ].join('\n');

  Future<void> _copy() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await Clipboard.setData(ClipboardData(text: _report));
      if (mounted) setState(() => _notice = tr('错误详情已复制'));
    } catch (_) {
      if (mounted) {
        setState(() {
          _expanded = true;
          _notice = tr('复制失败，请长按详情手动复制');
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = tr('正在导出日志…');
    });
    try {
      String? logs;
      try {
        // command() flushes pending entries first, including the startup catch.
        final result = await widget.service
            .command({
              'op': 'export',
              'environment': widget.service.environment,
            })
            .timeout(const Duration(seconds: 5));
        final text = result['text'];
        if (text is String && text.trim().isNotEmpty) logs = text;
      } catch (_) {
        // Native diagnostics can be the failed startup dependency itself.
      }
      if (!mounted) return;
      final payload = [_report, '', logs ?? tr('日志不可用，仅包含本次启动错误。')].join('\n');
      final destination = await widget.saveReport(
        'BakaMusic-startup-${_occurredAt.millisecondsSinceEpoch}.txt',
        payload,
      );
      if (!mounted) return;
      setState(() {
        _notice = destination == null
            ? tr('已取消导出')
            : [
                if (logs == null) tr('日志暂不可用，已改为导出本次错误详情。'),
                tr('日志已导出：{0}', [destination]),
              ].join('\n');
      });
    } catch (_) {
      if (mounted) {
        setState(() => _notice = tr('导出失败，请重试或复制错误详情'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Image.asset(
                        'assets/branding/logo.png',
                        width: 32,
                        height: 32,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          'BakaMusic',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 36),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Icon(
                      Icons.music_off_rounded,
                      size: 40,
                      color: colors.primary,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    tr('启动遇到了一点问题'),
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    tr('BakaMusic 暂时无法打开。请先保存错误信息，再关闭并重新打开应用。'),
                    style: theme.textTheme.bodyLarge?.copyWith(height: 1.6),
                  ),
                  const SizedBox(height: 24),
                  BakaCard(
                    insideMargin: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          tr('错误摘要'),
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 10),
                        SelectableText(
                          '${widget.error}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton.icon(
                            onPressed: () =>
                                setState(() => _expanded = !_expanded),
                            icon: Icon(
                              _expanded ? Icons.expand_less : Icons.expand_more,
                            ),
                            label: Text(tr(_expanded ? '收起错误详情' : '查看错误详情')),
                          ),
                        ),
                        if (_expanded) ...[
                          const Divider(),
                          const SizedBox(height: 8),
                          SelectableText(
                            _report,
                            key: const PageStorageKey('startup-error-details'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              height: 1.6,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      FilledButton.icon(
                        onPressed: _busy ? null : _copy,
                        icon: const Icon(Icons.copy_rounded, size: 20),
                        label: Text(tr('复制错误详情')),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 48),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _export,
                        icon: const Icon(Icons.file_upload_outlined, size: 20),
                        label: Text(tr('导出日志')),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                        ),
                      ),
                    ],
                  ),
                  if (_notice != null) ...[
                    const SizedBox(height: 16),
                    Semantics(
                      liveRegion: true,
                      child: Text(_notice!, style: theme.textTheme.bodyMedium),
                    ),
                  ],
                  const SizedBox(height: 24),
                  Text(
                    tr('如果问题仍然出现，请将错误详情和日志一并反馈。请勿急于清除应用数据。'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.6,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    tr('分享前请检查日志中是否包含个人信息。'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
