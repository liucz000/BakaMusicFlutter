import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/widgets/baka_card.dart';
// BakaMusic - 设置页（M3：miuix Preference 落地）。
//
// 只放真实存在的设置项，不摆假条目（PLAN 纪律：空接口比缺接口更糟）。
// 音质偏好经 PlayerService 写入 QualityResolver 并持久化；
// 关于区的版本号来自 package_info_plus。

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../rust/webdav.dart';
import '../../services/keychain_storage.dart';
import '../../services/external_document_inbox.dart';
import '../../ui/adaptive/adaptive_dialog.dart';

import '../../data/backup/backup_v3.dart';
import '../../download/download_postprocess.dart';
import '../../download/embedded_lyric_options.dart';
import 'embedded_lyric_settings_page.dart';
import '../../download/download_service.dart';
import '../../rust/download_quality.dart';
import '../../download/download_directory.dart';
import '../../download/file_naming.dart';
import '../downloads/downloads_page.dart';
import '../plugins/plugins_page.dart';
import '../../rust/bridge.dart';
import '../../services/backup_file_service.dart';
import '../../services/library_service.dart';
import '../../services/player_service.dart';
import '../../services/quality_resolver.dart';
import 'background_playback_preferences.dart';
import 'hpx_preferences.dart';
import '../../services/hpx_settings.dart';
import 'player_screen_awake_preference.dart';
import 'player_status_bar_preference.dart';
import '../../player/player_status_bar.dart';
import '../../player/player_screen_awake.dart';
import 'sleep_timer_preference.dart';
import 'appearance_preferences.dart';
import 'workspace_preferences.dart';
import 'about_page.dart';
import 'log_page.dart';
import 'track_tap_preference.dart';
import 'audio_mixing_preference.dart';
import '../../services/audio_mixing_settings.dart';
import 'quality_preference.dart';
import '../../desktop_lyrics/desktop_lyric_preferences.dart';
import '../../desktop_lyrics/desktop_lyric_service.dart';
import '../../services/bluetooth_lyric_service.dart';
import 'bluetooth_lyric_preference.dart';

enum _BackupOperation { importing, exporting }

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.padding,
    required this.snackbarHost,
  });

  final EdgeInsets padding;
  final MiuixSnackbarHostState snackbarHost;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _webdavPasswordKey = 'backup.webdav.password';
  static const _iosRenewalDateKey = 'ios.lastRenewalDate';
  String _version = '';
  DateTime? _iosRenewalDate;
  _BackupOperation? _backupOperation;
  bool get _backupBusy =>
      _backupOperation != null || _webdavSaving || _externalImportBusy;
  bool _webdavSaving = false;
  bool _showFileTemplateDialog = false;
  bool _showDirectoryDialog = false;
  bool _directoryBusy = false;
  bool _postprocessBusy = false;
  final _directoryController = TextEditingController();
  late final TextEditingController _fileTemplateController;
  final _webdavUrl = TextEditingController();
  final _webdavUsername = TextEditingController();
  final _webdavPassword = TextEditingController();
  bool _webdavLoaded = false;
  bool _webdavPasswordVisible = false;
  bool _externalImportBusy = false;

  @override
  void initState() {
    super.initState();
    _loadWebdav();
    _loadIosRenewalDate();
    ExternalDocumentInbox.instance.revision.addListener(_drainExternalBackups);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _drainExternalBackups(),
    );
    _fileTemplateController = TextEditingController(
      text: DownloadService.instance.settingsNotifier.value.fileNameTemplate,
    );
    PackageInfo.fromPlatform()
        .then((info) => info.version)
        .then((version) {
          if (mounted) setState(() => _version = version);
        })
        .catchError((_) {});
  }

  Future<void> _loadIosRenewalDate() async {
    if (!Platform.isIOS) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_iosRenewalDateKey);
    final parsed = raw == null ? null : DateTime.tryParse(raw);
    final today = DateTime.now();
    final valid =
        parsed != null &&
        !parsed.isBefore(DateTime(2020)) &&
        !parsed.isAfter(DateTime(today.year, today.month, today.day + 1));
    if (mounted) setState(() => _iosRenewalDate = valid ? parsed : null);
  }

  String _formatIosDate(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  Future<void> _recordIosRenewalDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _iosRenewalDate ?? now,
      firstDate: DateTime(2020),
      lastDate: now.add(const Duration(days: 1)),
      helpText: tr('选择最近一次续签日期'),
      cancelText: tr('取消'),
      confirmText: tr('保存'),
    );
    if (picked == null || !mounted) return;
    final date = DateTime(picked.year, picked.month, picked.day);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_iosRenewalDateKey, date.toIso8601String())) {
        throw StateError(tr('设置未保存，请重试'));
      }
      if (mounted) setState(() => _iosRenewalDate = date);
    } catch (error) {
      if (mounted) widget.snackbarHost.showSnackbar(tr('保存失败：{0}', [error]));
    }
  }

  Future<void> _clearIosRenewalDate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.remove(_iosRenewalDateKey)) {
        throw StateError(tr('设置未保存，请重试'));
      }
      if (mounted) setState(() => _iosRenewalDate = null);
    } catch (error) {
      if (mounted) widget.snackbarHost.showSnackbar(tr('保存失败：{0}', [error]));
    }
  }

  @override
  void dispose() {
    _webdavUrl.dispose();
    _webdavUsername.dispose();
    _webdavPassword.dispose();
    _directoryController.dispose();
    _fileTemplateController.dispose();
    ExternalDocumentInbox.instance.revision.removeListener(
      _drainExternalBackups,
    );
    super.dispose();
  }

  Future<void> _drainExternalBackups() async {
    if (!mounted || _backupBusy) return;
    // takeWhere notifies listeners synchronously. Claim the operation before
    // taking documents so a reentrant notification cannot start another drain.
    _externalImportBusy = true;
    final documents = ExternalDocumentInbox.instance.takeWhere(
      (document) => document.extension == 'json',
    );
    if (documents.isEmpty) {
      _externalImportBusy = false;
      return;
    }
    setState(() {});
    var next = 0;
    try {
      while (mounted && next < documents.length) {
        final document = documents[next];
        if (document.error != null) {
          widget.snackbarHost.showSnackbar(tr("文件读取失败：{0}", [document.error!]));
          next++;
          continue;
        }
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tr("导入备份？")),
            content: Text(document.name),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(tr("取消")),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(tr("导入")),
              ),
            ],
          ),
        );
        if (!mounted) break;
        next++;
        if (confirmed != true) {
          await document.delete();
          continue;
        }
        try {
          final payload = await File(document.path).readAsString();
          await _importBackupPayload(payload);
          await document.delete();
        } catch (error) {
          widget.snackbarHost.showSnackbar(tr("导入失败：{0}", [error]));
        }
      }
    } finally {
      _externalImportBusy = false;
      if (!mounted) {
        ExternalDocumentInbox.instance.requeue(documents.skip(next));
      } else {
        setState(() {});
        unawaited(_drainExternalBackups());
      }
    }
  }

  void _openDownloads() {
    Navigator.of(context)
        .push(AdaptivePageRoute<void>(builder: (_) => const DownloadsPage()));
  }

  void _openFileTemplate() {
    _fileTemplateController.text =
        DownloadService.instance.settingsNotifier.value.fileNameTemplate;
    setState(() => _showFileTemplateDialog = true);
  }

  Future<void> _pickDirectory() async {
    if (_directoryBusy) return;
    setState(() => _directoryBusy = true);
    try {
      final path = await DownloadDirectory.pick();
      if (!mounted || path == null) return;
      _directoryController.text = path;
    } catch (error) {
      if (mounted) widget.snackbarHost.showSnackbar(tr("选择目录失败：{0}", [error]));
    } finally {
      if (mounted) setState(() => _directoryBusy = false);
    }
  }

  Future<void> _saveDirectory({bool reset = false}) async {
    if (_directoryBusy) return;
    setState(() => _directoryBusy = true);
    try {
      final path = reset
          ? await DownloadDirectory.defaultPath()
          : _directoryController.text;
      await DownloadService.instance.setDirectory(path);
      if (mounted) setState(() => _showDirectoryDialog = false);
      widget.snackbarHost.showSnackbar(tr("下载路径已更新"));
    } catch (error) {
      widget.snackbarHost.showSnackbar(tr("无法设置下载路径：{0}", [error]));
    } finally {
      if (mounted) setState(() => _directoryBusy = false);
    }
  }

  Future<void> _saveFileTemplate() async {
    final template = _fileTemplateController.text.trim();
    final validation = validateDownloadFileTemplate(template);
    if (!validation.valid) {
      widget.snackbarHost.showSnackbar(validation.error ?? tr("模板格式错误"));
      return;
    }
    await DownloadService.instance.setFileNameTemplate(template);
    if (!mounted) return;
    setState(() => _showFileTemplateDialog = false);
    widget.snackbarHost.showSnackbar(
      tr("文件名示例：{0}", [previewDownloadFileName(template)]),
    );
  }

  Future<void> _setPostprocessOptions(
    DownloadPostprocessOptions options,
  ) async {
    if (_postprocessBusy) return;
    try {
      await _persistPostprocessOptions(options);
    } catch (error) {
      if (mounted) widget.snackbarHost.showSnackbar(tr('保存失败：{0}', [error]));
    }
  }

  Future<void> _persistPostprocessOptions(
    DownloadPostprocessOptions options,
  ) async {
    if (_postprocessBusy) throw StateError('Settings save in progress');
    if (mounted) setState(() => _postprocessBusy = true);
    try {
      await DownloadService.instance.setPostprocessOptions(options);
    } finally {
      if (mounted) setState(() => _postprocessBusy = false);
    }
  }

  Future<void> _loadWebdav() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      _webdavUrl.text = prefs.getString('backup.webdav.url') ?? '';
      _webdavUsername.text = prefs.getString('backup.webdav.username') ?? '';
      final legacyPassword = prefs.getString(_webdavPasswordKey) ?? '';
      if (KeychainStorage.instance.isSupported) {
        try {
          final stored = await KeychainStorage.instance.read(
            _webdavPasswordKey,
          );
          if (!mounted) return;
          if (stored != null) {
            _webdavPassword.text = stored;
          } else if (legacyPassword.isNotEmpty &&
              await KeychainStorage.instance.write(
                _webdavPasswordKey,
                legacyPassword,
              )) {
            await prefs.remove(_webdavPasswordKey);
            _webdavPassword.text = legacyPassword;
          } else {
            _webdavPassword.text = legacyPassword;
          }
        } catch (_) {
          _webdavPassword.text = legacyPassword;
        }
      } else {
        _webdavPassword.text = legacyPassword;
      }
    } catch (_) {
      if (mounted) widget.snackbarHost.showSnackbar(tr("WebDAV 配置读取失败"));
    } finally {
      if (mounted) setState(() => _webdavLoaded = true);
    }
  }

  Future<void> _saveWebdav() async {
    if (_webdavUrl.text.trim().isEmpty ||
        _webdavUsername.text.trim().isEmpty ||
        _webdavPassword.text.isEmpty) {
      throw StateError(tr("URL、账号、密码不可为空"));
    }
    final prefs = await SharedPreferences.getInstance();
    for (final entry in {
      'backup.webdav.url': _webdavUrl.text.trim(),
      'backup.webdav.username': _webdavUsername.text.trim(),
      if (!KeychainStorage.instance.isSupported)
        _webdavPasswordKey: _webdavPassword.text,
    }.entries) {
      if (!await prefs.setString(entry.key, entry.value)) {
        throw StateError(tr("WebDAV 配置保存失败"));
      }
    }
    if (KeychainStorage.instance.isSupported) {
      final saved = await KeychainStorage.instance.write(
        _webdavPasswordKey,
        _webdavPassword.text,
      );
      if (!saved) throw StateError(tr("WebDAV 配置保存失败"));
      await prefs.remove(_webdavPasswordKey);
    }
  }

  Future<String?> _webdavTransfer(
    Map<String, dynamic>? permit, [
    String? payload,
  ]) => NativeWebDav.transfer(
    url: _webdavUrl.text.trim(),
    username: _webdavUsername.text.trim(),
    password: _webdavPassword.text,
    workspacePermit: permit,
    payload: payload,
  );

  Future<void> _saveWebdavSettings() async {
    if (_backupBusy) return;
    setState(() => _webdavSaving = true);
    try {
      await _saveWebdav();
      if (mounted) widget.snackbarHost.showSnackbar(tr("WebDAV 配置已保存"));
    } catch (error) {
      if (mounted) widget.snackbarHost.showSnackbar(tr("保存失败：{0}", [error]));
    } finally {
      if (mounted) setState(() => _webdavSaving = false);
      unawaited(_drainExternalBackups());
    }
  }

  Future<void> _exportBackup({bool webdav = false}) async {
    if (_backupBusy) return;
    setState(() => _backupOperation = _BackupOperation.exporting);
    try {
      final permit = webdav
          ? await RustBridge.instance.captureCloudLibraryPermit()
          : null;
      if (webdav) await _saveWebdav();
      final payload = await LibraryService.instance.exportBackup(
        plugins: [
          for (final p in RustBridge.instance.installedPlugins)
            if (p['srcUrl'] case final srcUrl? when srcUrl.isNotEmpty)
              BackupPlugin(
                srcUrl: srcUrl,
                version:
                    RustBridge.instance
                        .installedPluginInfo(p['id']!)
                        ?.version ??
                    '0.0.0',
              ),
        ],
      );
      if (webdav) {
        await _webdavTransfer(permit, payload);
        if (mounted) widget.snackbarHost.showSnackbar(tr("WebDAV 备份成功"));
        return;
      }
      final fileName = createBackupFileName();
      final location = await BackupFileService.save(fileName, payload);
      if (location != null) widget.snackbarHost.showSnackbar(tr("备份已导出"));
    } catch (error) {
      widget.snackbarHost.showSnackbar(
        tr("导出失败：{0}", [webdav ? NativeWebDav.failureMessage(error) : error]),
      );
    } finally {
      if (mounted) setState(() => _backupOperation = null);
      unawaited(_drainExternalBackups());
    }
  }

  Future<void> _importBackup({bool webdav = false}) async {
    if (_backupBusy) return;
    setState(() => _backupOperation = _BackupOperation.importing);
    try {
      final permit = webdav
          ? await RustBridge.instance.captureCloudLibraryPermit()
          : null;
      final pluginPermit = webdav
          ? await RustBridge.instance.capturePluginPermit()
          : null;
      if (webdav) await _saveWebdav();
      final payload = webdav
          ? await _webdavTransfer(permit)
          : (await BackupFileService.pick())?.payload;
      if (payload == null) return;
      await _importBackupPayload(
        payload,
        cloud: webdav,
        cloudPermit: permit,
        pluginPermit: pluginPermit,
      );
    } catch (error) {
      widget.snackbarHost.showSnackbar(
        tr("导入失败：{0}", [webdav ? NativeWebDav.failureMessage(error) : error]),
      );
    } finally {
      if (mounted) setState(() => _backupOperation = null);
      unawaited(_drainExternalBackups());
    }
  }

  Future<void> _importBackupPayload(
    String payload, {
    bool cloud = false,
    Map<String, dynamic>? cloudPermit,
    Map<String, dynamic>? pluginPermit,
  }) async {
    final result = cloud
        ? await LibraryService.instance.importCloudBackup(
            payload,
            workspacePermit: cloudPermit,
          )
        : await LibraryService.instance.importBackup(payload);
    var restoredPlugins = 0;
    if (result.plugins.isNotEmpty) {
      final reload = await RustBridge.instance.reloadPluginsFromUrls(
        result.plugins.map((plugin) => plugin.srcUrl),
        workspacePermit: pluginPermit,
        acquirePermit: !cloud,
      );
      final restoredCatalog = reload.catalog
          .where((plugin) => reload.restoredUrls.contains(plugin.srcUrl))
          .toList(growable: false);
      final plugins = restoredCatalog.map(
        (plugin) =>
            BackupPlugin(srcUrl: plugin.srcUrl, version: plugin.version),
      );
      if (cloud) {
        await LibraryService.instance.updateCloudBackupPlugins(
          plugins,
          workspacePermit: cloudPermit,
        );
      } else {
        await LibraryService.instance.upsertPlugins(plugins);
      }
      restoredPlugins = restoredCatalog.length;
      if (reload.failures.isNotEmpty) {
        widget.snackbarHost.showSnackbar(
          tr("{0} 个插件本次拉取失败", [reload.failures.length]),
        );
      }
    }
    widget.snackbarHost.showSnackbar(
      tr("已导入 {0} 个歌单、恢复 {1} 个插件", [result.playlistCount, restoredPlugins]),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final player = PlayerService.instance;
    final pluginCatalog = RustBridge.instance.pluginCatalog;

    final list = ListView(
      primary: false,
      padding: widget.padding.copyWith(
        left: 16,
        right: 16,
        bottom: widget.padding.bottom + 32,
      ),
      children: [
        const WorkspacePreferences(),
        MiuixSmallTitle(tr("外观")),
        AppearancePreferences(
          onError: () => widget.snackbarHost.showSnackbar(tr("外观设置保存失败")),
        ),
        MiuixSmallTitle(tr("播放")),
        BakaCard(
          insideMargin: EdgeInsets.zero,
          child: Column(
            children: [
              BackgroundPlaybackPreferences(
                onError: widget.snackbarHost.showSnackbar,
              ),
              if (HpxSettings.supported)
                HpxPreferences(onError: widget.snackbarHost.showSnackbar),
              ValueListenableBuilder(
                valueListenable: player.preferredQualityNotifier,
                builder: (context, quality, _) => QualityPreference(
                  quality: quality,
                  onChanged: player.setPreferredQuality,
                ),
              ),
              TrackTapPreference(
                behavior: player.trackTapBehaviorNotifier,
                onChanged: player.setTrackTapBehavior,
                onError: (error) =>
                    widget.snackbarHost.showSnackbar(tr("保存失败：{0}", [error])),
              ),
              if (BluetoothLyricService.supported)
                BluetoothLyricPreference(
                  enabled: BluetoothLyricService.instance.enabled,
                  onChanged: BluetoothLyricService.instance.setEnabled,
                  onError: (error) =>
                      widget.snackbarHost.showSnackbar(tr("保存失败：{0}", [error])),
                ),
              ValueListenableBuilder<bool>(
                valueListenable: player.autoPlayOnStartupNotifier,
                builder: (context, enabled, _) => MiuixSwitchPreference(
                  title: tr("软件启动时自动播放歌曲"),
                  summary: tr("从退出前保存的播放进度继续播放"),
                  value: enabled,
                  onChanged: (value) async {
                    try {
                      await player.setAutoPlayOnStartup(value);
                    } catch (error) {
                      if (mounted) {
                        widget.snackbarHost.showSnackbar(
                          tr("保存失败：{0}", [error]),
                        );
                      }
                    }
                  },
                ),
              ),
              if (AudioMixingSettings.supported)
                AudioMixingPreference(
                  enabled: AudioMixingSettings.instance.enabled,
                  onChanged: AudioMixingSettings.instance.setEnabled,
                  onError: () =>
                      widget.snackbarHost.showSnackbar(tr('设置未保存，请重试')),
                ),
              if (PlayerScreenAwakeSettings.supported)
                PlayerScreenAwakePreference(
                  onError: widget.snackbarHost.showSnackbar,
                ),
              if (PlayerStatusBarSettings.supported)
                PlayerStatusBarPreference(
                  onError: widget.snackbarHost.showSnackbar,
                ),
            ],
          ),
        ),
        const SleepTimerSettingsSection(),
        if (Platform.isIOS) ...[
          MiuixSmallTitle(tr('安装与续签')),
          BakaCard(
            insideMargin: EdgeInsets.zero,
            child: Column(
              children: [
                MiuixArrowPreference(
                  title: tr('记录最近一次续签'),
                  summary: _iosRenewalDate == null
                      ? tr('尚未记录；有效期请以签名工具为准')
                      : tr('最近记录：{0}', [_formatIosDate(_iosRenewalDate!)]),
                  onClick: _recordIosRenewalDate,
                ),
                if (_iosRenewalDate != null)
                  MiuixArrowPreference(
                    title: tr('清除续签记录'),
                    summary: tr('不会影响当前应用或签名状态'),
                    onClick: _clearIosRenewalDate,
                  ),
              ],
            ),
          ),
        ],
        MiuixSmallTitle(tr("插件")),
        BakaCard(
          insideMargin: EdgeInsets.zero,
          child: Column(
            children: [
              MiuixArrowPreference(
                title: tr("插件管理"),
                summary: pluginCatalog.isEmpty
                    ? tr("管理搜索和播放音源")
                    : tr("已启用 {0} 个音源", [pluginCatalog.length]),
                onClick: () async {
                  await Navigator.of(context).push(
                    AdaptivePageRoute<void>(
                      builder: (_) => const PluginsPage(),
                    ),
                  );
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
        ),
        if (DesktopLyricService.supported) ...[
          MiuixSmallTitle(tr("桌面歌词")),
          const DesktopLyricPreferences(),
        ],
        MiuixSmallTitle(tr("下载")),
        BakaCard(
          insideMargin: EdgeInsets.zero,
          child: Column(
            children: [
              ValueListenableBuilder<String>(
                valueListenable: DownloadService.instance.directoryNotifier,
                builder: (context, path, _) => MiuixArrowPreference(
                  title: tr("下载路径"),
                  summary: path,
                  onClick: () {
                    _directoryController.text = path;
                    setState(() => _showDirectoryDialog = true);
                  },
                ),
              ),
              ValueListenableBuilder<List<DownloadTask>>(
                valueListenable: DownloadService.instance.tasksNotifier,
                builder: (context, tasks, _) {
                  final active = tasks
                      .where(
                        (task) =>
                            task.state == DownloadTaskState.queued ||
                            task.state == DownloadTaskState.downloading,
                      )
                      .length;
                  final finished = tasks
                      .where(
                        (task) => task.state == DownloadTaskState.completed,
                      )
                      .length;
                  return MiuixArrowPreference(
                    title: tr("下载管理"),
                    summary: active == 0 && finished == 0
                        ? tr("暂无下载任务")
                        : tr("{0} 个下载中 · {1} 个已完成", [active, finished]),
                    onClick: _openDownloads,
                  );
                },
              ),
              ValueListenableBuilder<DownloadSettings>(
                valueListenable: DownloadService.instance.settingsNotifier,
                builder: (context, settings, _) => Column(
                  children: [
                    MiuixOverlayDropdownPreference(
                      title: tr('默认下载音质'),
                      summary: tr('每次批量下载默认使用此音质，可在下载前临时调整'),
                      items: QualityResolver.qualityChoices.values.toList(),
                      selectedIndex: QualityResolver.qualityChoices.keys
                          .toList()
                          .indexOf(settings.preferredQuality),
                      onSelectedIndexChange: (index) async {
                        final quality = QualityResolver.qualityChoices.keys
                            .elementAt(index);
                        try {
                          await DownloadService.instance.setPreferredQuality(
                            quality,
                          );
                        } catch (error) {
                          if (mounted) {
                            widget.snackbarHost.showSnackbar(
                              tr('保存失败：{0}', [error]),
                            );
                          }
                        }
                      },
                    ),
                    MiuixOverlayDropdownPreference(
                      title: tr('下载格式转换'),
                      enabled: !_postprocessBusy,
                      summary: tr(
                        '自动将 MP4/M4A 音频转为常用格式：无损音频转 FLAC，有损音频转 MP3；杜比等环绕音频保留原格式。',
                      ),
                      items: [tr('保持原格式'), tr('自动转换')],
                      selectedIndex: settings.postprocess.conversion.index,
                      onSelectedIndexChange: (index) => _setPostprocessOptions(
                        settings.postprocess.copyWith(
                          conversion: DownloadConversion.values[index],
                        ),
                      ),
                    ),
                    if (settings.postprocess.conversion ==
                        DownloadConversion.auto)
                      MiuixOverlayDropdownPreference(
                        title: tr('MP3 比特率'),
                        enabled: !_postprocessBusy,
                        summary: tr('仅用于有损音频转 MP3，默认 V0 动态码率。'),
                        items: [
                          '192 kbps',
                          '256 kbps',
                          '320 kbps',
                          tr('V0 动态码率（推荐）'),
                        ],
                        selectedIndex: settings.postprocess.mp3Bitrate.index,
                        onSelectedIndexChange: (index) =>
                            _setPostprocessOptions(
                              settings.postprocess.copyWith(
                                mp3Bitrate: DownloadMp3Bitrate.values[index],
                              ),
                            ),
                      ),
                    MiuixOverlayDropdownPreference(
                      title: tr("下载音质不可用时"),
                      items: [
                        for (final policy in DownloadQualityPolicy.values)
                          policy.label,
                      ],
                      selectedIndex: DownloadQualityPolicy.values.indexOf(
                        settings.qualityPolicy,
                      ),
                      onSelectedIndexChange: (index) async {
                        final policy = DownloadQualityPolicy.values[index];
                        try {
                          await DownloadService.instance.setQualityPolicy(
                            policy,
                          );
                        } catch (error) {
                          if (mounted) {
                            widget.snackbarHost.showSnackbar(
                              tr("保存失败：{0}", [error]),
                            );
                          }
                        }
                      },
                    ),
                    MiuixArrowPreference(
                      title: tr("文件命名模板"),
                      summary:
                          '${settings.fileNameTemplate}\n'
                          '${tr("示例：{0}", [previewDownloadFileName(settings.fileNameTemplate)])}',
                      onClick: _openFileTemplate,
                    ),
                    MiuixSwitchPreference(
                      title: tr("写入音乐标签"),
                      enabled: !_postprocessBusy,
                      summary: tr("保存标题、歌手和专辑信息"),
                      value: settings.postprocess.writeMetadata,
                      onChanged: (value) => _setPostprocessOptions(
                        settings.postprocess.copyWith(writeMetadata: value),
                      ),
                    ),
                    MiuixSwitchPreference(
                      title: tr("嵌入封面"),
                      summary: tr("将专辑封面保存到音频文件"),
                      value: settings.postprocess.writeCover,
                      enabled:
                          !_postprocessBusy &&
                          settings.postprocess.writeMetadata,
                      onChanged: (value) => _setPostprocessOptions(
                        settings.postprocess.copyWith(writeCover: value),
                      ),
                    ),
                    MiuixSwitchPreference(
                      title: tr("嵌入歌词"),
                      summary: settings.postprocess.writeMetadata
                          ? tr("将歌词保存到音频文件")
                          : tr('开启「写入音乐标签」后可用'),
                      value: settings.postprocess.writeLyrics,
                      enabled:
                          !_postprocessBusy &&
                          settings.postprocess.writeMetadata,
                      onChanged: (value) => _setPostprocessOptions(
                        settings.postprocess.copyWith(writeLyrics: value),
                      ),
                    ),
                    if (settings.postprocess.writeLyrics)
                      MiuixArrowPreference(
                        key: const ValueKey('embedded-lyric-settings-entry'),
                        title: tr('歌词内容与顺序'),
                        summary: settings.postprocess.writeMetadata
                            ? embeddedLyricSummary(
                                settings.postprocess.embeddedLyrics ??
                                    EmbeddedLyricOptions.legacy,
                              )
                            : tr('开启「写入音乐标签」后可用'),
                        enabled:
                            !_postprocessBusy &&
                            settings.postprocess.writeMetadata,
                        onClick: () => Navigator.of(context).push(
                          AdaptivePageRoute<void>(
                            builder: (_) => EmbeddedLyricSettingsPage(
                              initialOptions:
                                  settings.postprocess.embeddedLyrics ??
                                  EmbeddedLyricOptions.legacy,
                              onSave: (options) => _persistPostprocessOptions(
                                DownloadService
                                    .instance
                                    .settingsNotifier
                                    .value
                                    .postprocess
                                    .copyWith(embeddedLyrics: options),
                              ),
                            ),
                          ),
                        ),
                      ),
                    MiuixSwitchPreference(
                      title: tr("保存 LRC 歌词文件"),
                      enabled: !_postprocessBusy,
                      summary: tr("同时保存为独立歌词文件"),
                      value: settings.postprocess.writeLyricFile,
                      onChanged: (value) => _setPostprocessOptions(
                        settings.postprocess.copyWith(writeLyricFile: value),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        MiuixSmallTitle(tr("备份")),
        BakaCard(
          insideMargin: EdgeInsets.zero,
          child: Column(
            children: [
              MiuixArrowPreference(
                title: tr("导出备份"),
                summary: _backupOperation == _BackupOperation.exporting
                    ? tr("正在导出…")
                    : tr("保存歌单、收藏和音源设置"),
                enabled: !_backupBusy,
                onClick: _exportBackup,
              ),
              MiuixArrowPreference(
                title: tr("导入备份"),
                summary: _backupOperation == _BackupOperation.importing
                    ? tr("正在导入…")
                    : tr("从备份文件恢复歌单、收藏和音源设置"),
                enabled: !_backupBusy,
                onClick: _importBackup,
              ),
            ],
          ),
        ),
        const MiuixSmallTitle('WebDAV'),
        BakaCard(
          insideMargin: EdgeInsets.zero,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    MiuixTextField(
                      controller: _webdavUrl,
                      insideMargin: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      trailingIcon: const SizedBox(width: 48, height: 48),
                      label: tr("服务器 URL"),
                      singleLine: true,
                      enabled: _webdavLoaded && !_backupBusy,
                      keyboardType: TextInputType.url,
                    ),
                    const SizedBox(height: 12),
                    MiuixTextField(
                      controller: _webdavUsername,
                      insideMargin: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      trailingIcon: const SizedBox(width: 48, height: 48),
                      label: tr("账号"),
                      singleLine: true,
                      enabled: _webdavLoaded && !_backupBusy,
                    ),
                    const SizedBox(height: 12),
                    MiuixTextField(
                      controller: _webdavPassword,
                      insideMargin: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      label: tr("密码"),
                      singleLine: true,
                      enabled: _webdavLoaded && !_backupBusy,
                      obscureText: !_webdavPasswordVisible,
                      trailingIcon: SizedBox.square(
                        dimension: 48,
                        child: IconButton(
                          tooltip: _webdavPasswordVisible
                              ? tr("隐藏密码")
                              : tr("显示密码"),
                          onPressed: _webdavLoaded && !_backupBusy
                              ? () => setState(
                                  () => _webdavPasswordVisible =
                                      !_webdavPasswordVisible,
                                )
                              : null,
                          icon: Icon(
                            _webdavPasswordVisible
                                ? Icons.visibility
                                : Icons.visibility_off,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              MiuixArrowPreference(
                title: tr("备份到 WebDAV"),
                summary: _backupOperation == _BackupOperation.exporting
                    ? tr("正在备份…")
                    : null,
                enabled: _webdavLoaded && !_backupBusy,
                onClick: () => _exportBackup(webdav: true),
              ),
              MiuixArrowPreference(
                title: tr("从 WebDAV 恢复"),
                summary: _backupOperation == _BackupOperation.importing
                    ? tr("正在恢复…")
                    : null,
                enabled: _webdavLoaded && !_backupBusy,
                onClick: () => _importBackup(webdav: true),
              ),
              MiuixArrowPreference(
                title: tr("保存连接配置"),
                enabled: _webdavLoaded && !_backupBusy,
                onClick: _saveWebdavSettings,
              ),
            ],
          ),
        ),
        MiuixSmallTitle(tr("关于")),
        BakaCard(
          insideMargin: EdgeInsets.zero,
          child: Column(
            children: [
              const LogPreference(),
              MiuixArrowPreference(
                title: 'BakaMusic',
                summary: _version.isEmpty
                    ? tr("音乐播放器")
                    : tr("版本 {0}", [_version]),
                onClick: () => Navigator.of(context).push(
                  AdaptivePageRoute<void>(
                    settings: const RouteSettings(name: '/about'),
                    builder: (_) => const AboutPage(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        fit: StackFit.expand,
        children: [
          list,
          Positioned.fill(
            child: AdaptiveOverlayDialog(
              show: _showDirectoryDialog,
              title: tr("下载路径"),
              onDismissRequest: () {
                if (!_directoryBusy) {
                  setState(() => _showDirectoryDialog = false);
                }
              },
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MiuixTextField(
                    controller: _directoryController,
                    label: tr("文件夹绝对路径"),
                    singleLine: true,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _saveDirectory(),
                    trailingIcon: DownloadDirectory.supportsPicker
                        ? Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Tooltip(
                              message: tr("选择文件夹"),
                              child: MiuixIconButton(
                                onPressed: _directoryBusy
                                    ? null
                                    : _pickDirectory,
                                child: MiuixIcon(
                                  icon: Icons.folder_open_rounded,
                                  size: 22,
                                  contentDescription: tr("选择文件夹"),
                                ),
                              ),
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      MiuixTextButton(
                        tr("恢复默认"),
                        onPressed: _directoryBusy
                            ? null
                            : () => _saveDirectory(reset: true),
                        insideMargin: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 13,
                        ),
                      ),
                      MiuixTextButton(
                        tr("取消"),
                        onPressed: _directoryBusy
                            ? null
                            : () =>
                                  setState(() => _showDirectoryDialog = false),
                      ),
                      MiuixButton(
                        onPressed: _directoryBusy ? null : _saveDirectory,
                        colors: MiuixButtonDefaults.buttonColorsPrimary(
                          context,
                        ),
                        child: Text(_directoryBusy ? tr("正在保存") : tr("保存")),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Positioned.fill(
            child: AdaptiveOverlayDialog(
              show: _showFileTemplateDialog,
              title: tr("文件命名模板"),
              summary: tr(
                "变量：{title} {artist} {album} {quality} {platform} {id}",
              ),
              onDismissRequest: () =>
                  setState(() => _showFileTemplateDialog = false),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MiuixOverlayDropdownPreference(
                    title: tr("常用模板"),
                    items: downloadFileTemplatePresets.keys.map(tr).toList(),
                    selectedIndex: downloadFileTemplatePresets.values
                        .toList()
                        .indexOf(_fileTemplateController.text)
                        .clamp(0, downloadFileTemplatePresets.length - 1),
                    onSelectedIndexChange: (index) {
                      setState(() {
                        _fileTemplateController.text =
                            downloadFileTemplatePresets.values.elementAt(index);
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  MiuixTextField(
                    controller: _fileTemplateController,
                    label: tr("自定义模板"),
                    singleLine: true,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _saveFileTemplate(),
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      MiuixTextButton(
                        tr("取消"),
                        onPressed: () =>
                            setState(() => _showFileTemplateDialog = false),
                      ),
                      MiuixButton(
                        onPressed: _saveFileTemplate,
                        colors: MiuixButtonDefaults.buttonColorsPrimary(
                          context,
                        ),
                        child: Text(tr("保存")),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
