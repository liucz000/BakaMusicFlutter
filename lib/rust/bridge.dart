import 'package:baka_music/l10n/strings.dart';

import '../data/lyric/lyric_line.dart';
// dart:ffi 绑定到 libbaka_ffi / baka_ffi.dll。
//
// 边界契约（见 rust/crates/baka-ffi/src/lib.rs）：
// - 纯 JSON 字符串进出；错误返回 null，消息在 baka_last_error。
// - 返回的 C 字符串归调用方所有，用完必须 baka_string_free。
// - baka_call 会阻塞到插件入口返回（插件内部 await HTTP），绝不能在 UI
//   isolate 上直接调——本类所有公开方法都经 Isolate.run 执行。
//
// isolate 模型：Dart 的静态状态不跨 isolate。每个 isolate 首次用到 FFI 时
// 各自 open 一次动态库并做函数查找（_BakaFfi.instance 是 per-isolate 的
// lazy static）；引擎指针以地址（int）跨 isolate 传递——它指向进程堆，
// 进程内有效。

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

import '../data/model/models.dart';
import '../data/model/music_video.dart';
import '../data/model/music_comment.dart';
import 'native_library.dart';

Future<String?> _pluginStorageRoot() async {
  try {
    return p.join(
      (await getApplicationSupportDirectory()).path,
      'plugin-storage',
    );
  } on MissingPluginException {
    return null;
  }
}

/// 每个 isolate 各自持有一份：平台库句柄 + 函数签名查找。
class _BakaFfi {
  _BakaFfi._() {
    final lib = bakaNativeLibrary;
    _engineNew = lib.lookupFunction<EngineNewNative, EngineNewDart>(
      'baka_engine_new',
    );
    _engineFree = lib.lookupFunction<EngineFreeNative, EngineFreeDart>(
      'baka_engine_free',
    );
    _pluginCatalog = lib.lookupFunction<PluginCatalogNative, PluginCatalogDart>(
      'baka_plugin_catalog',
    );
    _restorePlugins = lib
        .lookupFunction<ReloadPluginsNative, ReloadPluginsDart>(
          'baka_restore_plugins',
        );
    _reorderPlugins = lib
        .lookupFunction<ReloadPluginsNative, ReloadPluginsDart>(
          'baka_reorder_plugins',
        );
    _call = lib.lookupFunction<CallNative, CallDart>('baka_call');
    _stringFree = lib.lookupFunction<StringFreeNative, StringFreeDart>(
      'baka_string_free',
    );
    _lastError = lib.lookupFunction<LastErrorNative, LastErrorDart>(
      'baka_last_error',
    );
  }

  static final _BakaFfi instance = _BakaFfi._();

  late final EngineNewDart _engineNew;
  late final EngineFreeDart _engineFree;
  late final PluginCatalogDart _pluginCatalog;
  late final ReloadPluginsDart _restorePlugins;
  late final ReloadPluginsDart _reorderPlugins;
  late final CallDart _call;
  late final StringFreeDart _stringFree;
  late final LastErrorDart _lastError;

  Pointer<Utf8> _toNative(String s) => s.toNativeUtf8();

  /// 创建引擎。失败抛 [RustBridgeException]。
  int engineNew(Map<String, String> sources) {
    final jsonPtr = _toNative(jsonEncode(sources));
    final engine = _engineNew(jsonPtr);
    malloc.free(jsonPtr);
    if (engine == nullptr) throw RustBridgeException(_takeLastError());
    return engine.address;
  }

  void engineFree(int engineAddress) {
    _engineFree(Pointer<Void>.fromAddress(engineAddress));
  }

  String pluginCatalog(int engineAddress) {
    final result = _pluginCatalog(Pointer<Void>.fromAddress(engineAddress));
    if (result == nullptr) throw RustBridgeException(_takeLastError());
    final text = result.toDartString();
    _stringFree(result);
    return text;
  }

  String reloadPlugins(
    int engineAddress,
    List<Map<String, String>> plugins, {
    bool reorderOnly = false,
    Map<String, Object?> activation = const {},
    Map<String, dynamic>? workspacePermit,
  }) {
    final pluginsPtr = _toNative(
      jsonEncode(
        reorderOnly
            ? {
                'ids': plugins.map((p) => p['platform']).toList(),
                'workspacePermit': ?workspacePermit,
              }
            : {
                'plugins': plugins,
                'activation': activation,
                'workspacePermit': ?workspacePermit,
              },
      ),
    );
    final result = (reorderOnly ? _reorderPlugins : _restorePlugins)(
      Pointer<Void>.fromAddress(engineAddress),
      pluginsPtr,
    );
    malloc.free(pluginsPtr);
    if (result == nullptr) throw RustBridgeException(_takeLastError());
    final text = result.toDartString();
    _stringFree(result);
    return text;
  }

  String call(
    int engineAddress,
    String platform,
    String entry,
    List<Object?> args, {
    Map<String, dynamic>? workspacePermit,
  }) {
    final platformPtr = _toNative(platform);
    final entryPtr = _toNative(entry);
    final argsPtr = _toNative(
      jsonEncode(
        workspacePermit == null || platform.isEmpty
            ? args
            : {'args': args, 'workspacePermit': workspacePermit},
      ),
    );
    final result = _call(
      Pointer<Void>.fromAddress(engineAddress),
      platformPtr,
      entryPtr,
      argsPtr,
    );
    malloc
      ..free(platformPtr)
      ..free(entryPtr)
      ..free(argsPtr);
    if (result == nullptr) throw RustBridgeException(_takeLastError());
    final text = result.toDartString();
    _stringFree(result);
    return text;
  }

  String _takeLastError() {
    final ptr = _lastError();
    if (ptr == nullptr) return 'unknown rust error';
    final message = ptr.toDartString();
    _stringFree(ptr);
    return message;
  }
}

typedef EngineNewNative = Pointer<Void> Function(Pointer<Utf8>);
typedef EngineNewDart = Pointer<Void> Function(Pointer<Utf8>);
typedef EngineFreeNative = Void Function(Pointer<Void>);
typedef EngineFreeDart = void Function(Pointer<Void>);
typedef PluginCatalogNative = Pointer<Utf8> Function(Pointer<Void>);
typedef PluginCatalogDart = Pointer<Utf8> Function(Pointer<Void>);
typedef ReloadPluginsNative = Pointer<Utf8> Function(
  Pointer<Void>,
  Pointer<Utf8>,
);
typedef ReloadPluginsDart = Pointer<Utf8> Function(
  Pointer<Void>,
  Pointer<Utf8>,
);
typedef CallNative = Pointer<Utf8> Function(
  Pointer<Void>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
);
typedef CallDart = Pointer<Utf8> Function(
  Pointer<Void>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
);
typedef StringFreeNative = Void Function(Pointer<Utf8>);
typedef StringFreeDart = void Function(Pointer<Utf8>);
typedef LastErrorNative = Pointer<Utf8> Function();
typedef LastErrorDart = Pointer<Utf8> Function();

/// Worker result; the notifier-owning facade stays on the UI isolate.
class _WarmedEngine {
  const _WarmedEngine(this.address, this.registryJson);
  final int address;
  // Null means bulk restore failed; success includes registry and catalog.
  final String? registryJson;
}

/// 插件引擎的 Dart 侧门面。在主 isolate 持有引擎地址，所有调用下沉到
/// worker isolate。
class RustBridge {
  RustBridge._(this._engineAddress);

  final int _engineAddress;
  String _lxProxyUrl = '';
  bool _lxProbeMedia = false;
  bool _lxConfiguring = false;
  String get lxProxyUrl => _lxProxyUrl;
  bool get lxProbeMedia => _lxProbeMedia;

  static Map<String, Object?> _savedLxNetwork(SharedPreferences prefs) {
    var network = <String, Object?>{'proxyUrl': '', 'probeMedia': false};
    try {
      final saved = jsonDecode(prefs.getString('lx.network.v1') ?? '{}');
      if (saved is Map) {
        network = {
          'proxyUrl': saved['proxyUrl'] is String ? saved['proxyUrl'] : '',
          'probeMedia': saved['probeMedia'] == true,
        };
      }
    } catch (_) {
      /* Keep mobile defaults for malformed preferences. */
    }
    // A damaged preference must not prevent opening the settings that repair it.
    final proxy = (network['proxyUrl'] as String).trim();
    final proxyUri = Uri.tryParse(proxy);
    if (proxy.isNotEmpty &&
        (proxyUri == null ||
            !const ['http', 'https'].contains(proxyUri.scheme) ||
            proxyUri.host.isEmpty)) {
      network['proxyUrl'] = '';
    }
    return network;
  }

  /// Restore only after explicit online entry, using its original permit.
  /// Does not rewrite damaged preferences or create a transport client.
  Future<void> restoreLxNetwork({
    required Map<String, dynamic> workspacePermit,
  }) async {
    final permit = Map<String, dynamic>.unmodifiable(workspacePermit);
    _requirePluginPermit(permit);
    final prefs = await SharedPreferences.getInstance();
    _requirePluginPermit(permit);
    final network = _savedLxNetwork(prefs);
    await callEntry('', '__lxNetwork', [
      {...network, 'workspacePermit': permit},
    ]);
    _requirePluginPermit(permit);
    _lxProxyUrl = network['proxyUrl'] as String;
    _lxProbeMedia = network['probeMedia'] == true;
  }

  Future<void> configureLxNetwork({
    required String proxyUrl,
    required bool probeMedia,
  }) async {
    if (_lxConfiguring) throw StateError(tr('插件操作正在进行'));
    _lxConfiguring = true;
    final previous = {'proxyUrl': _lxProxyUrl, 'probeMedia': _lxProbeMedia};
    Map<String, dynamic>? permit;
    final next = {'proxyUrl': proxyUrl.trim(), 'probeMedia': probeMedia};
    try {
      permit = await _capturePluginPermit();
      _requirePluginPermit(permit);
      await callEntry('', '__lxNetwork', [
        {...next, 'workspacePermit': ?permit},
      ]);
      _requirePluginPermit(permit);
      final prefs = await SharedPreferences.getInstance();
      _requirePluginPermit(permit);
      try {
        if (!await prefs.setString('lx.network.v1', jsonEncode(next))) {
          throw StateError(tr('插件保存失败'));
        }
      } catch (_) {
        await prefs.reload();
        rethrow;
      }
      _requirePluginPermit(permit);
      _lxProxyUrl = proxyUrl.trim();
      _lxProbeMedia = probeMedia;
    } catch (error) {
      if (!_workspacePluginError(error)) {
        _requirePluginPermit(permit);
        await callEntry('', '__lxNetwork', [
          {...previous, 'workspacePermit': ?permit},
        ]);
      }
      rethrow;
    } finally {
      _lxConfiguring = false;
    }
  }

  Timer? _lxUpdateTimer;
  bool _checkingLxUpdates = false;
  bool _lxUpdatesStopped = false;
  int _lxUpdateGeneration = 0;
  final List<Map<String, dynamic>> _pendingLxUpdates = [];
  final ValueNotifier<String?> lxUpdateError = ValueNotifier(null);

  Future<bool> Function()? _lxUpdateAdmission;
  Map<String, dynamic>? _lxUpdatePermit;

  /// Production lifecycle hook; tests can call processLxUpdates explicitly.
  void startLxUpdates({
    Future<bool> Function()? admission,
    Map<String, dynamic>? workspacePermit,
  }) {
    _lxUpdateGeneration++;
    _pendingLxUpdates.clear();
    _lxUpdatePermit = workspacePermit == null
        ? null
        : Map<String, dynamic>.unmodifiable(workspacePermit);
    _lxUpdateAdmission = admission;
    _lxUpdatesStopped = false;
    _lxUpdateTimer ??= Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(processLxUpdates());
    });
  }

  void stopLxUpdates() {
    _lxUpdatesStopped = true;
    _lxUpdateAdmission = null;
    _lxUpdatePermit = null;
    _lxUpdateGeneration++;
    _pendingLxUpdates.clear();
    _lxUpdateTimer?.cancel();
    _lxUpdateTimer = null;
  }

  Future<void> processLxUpdates() async {
    if (_lxUpdatesStopped || _checkingLxUpdates || _mutating) return;
    final admission = _lxUpdateAdmission;
    final generation = _lxUpdateGeneration;
    final updatePermit = _lxUpdatePermit;
    bool isCurrent() => !_lxUpdatesStopped && generation == _lxUpdateGeneration;
    _checkingLxUpdates = true;
    try {
      if (admission != null && !await admission()) return;
      if (!isCurrent()) return;
      final pluginPermit = await _capturePluginPermit();
      if (!isCurrent()) return;
      _requireWorkspacePermit(updatePermit, 'update');
      final events = await callEntry('', '__lxUpdates', [
        {'permit': ?updatePermit},
      ]);
      _requireWorkspacePermit(updatePermit, 'update');
      if (!isCurrent()) return;
      if (admission != null && !await admission()) return;
      if (!isCurrent()) return;
      _pendingLxUpdates.addAll(
        (events as List).cast<Map<String, dynamic>>().map(
          (event) => {
            ...event,
            '_pluginPermit': pluginPermit,
            '_updatePermit': updatePermit,
          },
        ),
      );
      while (isCurrent() && _pendingLxUpdates.isNotEmpty && !_mutating) {
        if (admission != null && !await admission()) return;
        if (!isCurrent()) return;
        final event = _pendingLxUpdates.removeAt(0);
        _requireWorkspacePermit(
          event['_updatePermit'] as Map<String, dynamic>?,
          'update',
        );
        final id = event['id'] as String;
        final current = _installed
            .where((p) => p['platform'] == id)
            .firstOrNull;
        if (current == null || current['lazySnapshot'] != event['snapshot']) {
          continue;
        }
        if (event['error'] != null) {
          lxUpdateError.value = '${current['name']}: ${event['error']}';
          continue;
        }
        if (event['source'] == null) continue;
        final replacement = <String, String>{
          ...current,
          'source': event['source'] as String,
          'srcUrl': event['srcUrl'] as String,
          'kind': 'lx',
          'error': '',
        }..remove('lazySnapshot');
        try {
          await _commit(
            [
              for (final plugin in _installed)
                if (plugin['platform'] == id) replacement else plugin,
            ],
            activation: {
              'import': {
                'id': id,
                'isNew': false,
                'expectedLxName': event['expectedName'],
              },
            },
            workspacePermit: event['_pluginPermit'] as Map<String, dynamic>?,
            acquirePermit: false,
          );
          if (isCurrent()) {
            lxUpdateError.value = null;
          }
        } catch (error) {
          if (!isCurrent() || _workspacePluginError(error)) return;
          lxUpdateError.value = '${current['name']}: $error';
        }
      }
    } catch (error) {
      if (!isCurrent() || _workspacePluginError(error)) return;
      lxUpdateError.value = '$error';
    } finally {
      _checkingLxUpdates = false;
    }
  }

  static RustBridge? _instance;

  /// 已启用且声明 search 方法的普通插件平台名称。
  List<String> platforms = const [];
  List<PluginCatalogItem> pluginCatalog = const [];
  bool get pluginMutationInProgress => _mutating;
  int _pluginContextRevision = 0;
  int get pluginContextRevision => _pluginContextRevision;
  final Map<String, PluginCatalogItem> _pluginMetadata = {};
  final Map<String, String> _lazySnapshots = {};
  final catalogRevision = ValueNotifier<int>(0);
  List<Map<String, String>> _installed = [];
  bool _mutating = false;
  List<Map<String, String>> get installedPlugins =>
      _installed.map((p) => Map<String, String>.unmodifiable(p)).toList();

  /// Enabled LX is the playback source; there is no separate selection state.
  String? get selectedLxId =>
      pluginCatalog.where((plugin) => plugin.kind == 'lx').firstOrNull?.id;
  String? startupPluginError;

  Future<Map<String, dynamic>> Function()? libraryPermitProvider;
  String? Function()? libraryEpochProvider;

  /// Pending refreshes coalesce only within the exact original binding/epoch.
  Object get playlistSyncScope => (
    libraryPermitProvider,
    libraryEpochProvider?.call(),
    pluginPermitProvider,
    catalogRevision.value,
    pluginContextRevision,
  );

  Future<Map<String, dynamic>?> _captureLibraryPermit() async {
    final provider = libraryPermitProvider;
    final permit = await provider?.call();
    if (!identical(provider, libraryPermitProvider)) {
      throw StateError('workspace_library_binding_changed');
    }
    return permit == null ? null : Map<String, dynamic>.unmodifiable(permit);
  }

  /// Capture cloud admission before configuration/database waits.
  Future<Map<String, dynamic>?> captureCloudLibraryPermit() async {
    final permit = await _captureLibraryPermit();
    _requireWorkspacePermit(permit, 'cloudLibrary');
    return permit;
  }

  Future<Map<String, dynamic>> commitCloudBackup({
    required String database,
    required List<Map<String, dynamic>> sheets,
    required List<Map<String, String>> plugins,
    required Map<String, dynamic>? workspacePermit,
  }) async {
    _requireWorkspacePermit(workspacePermit, 'cloudLibrary');
    final result = await callEntry('', '__cloudBackupCommit', [
      {
        'version': 1,
        'database': database,
        'sheets': sheets,
        'plugins': plugins,
        'workspacePermit': workspacePermit,
      },
    ]) as Map;
    return Map<String, dynamic>.from(result);
  }

  Future<String?> transferWebDav(
    Map<String, Object?> request, {
    required Map<String, dynamic>? workspacePermit,
  }) async {
    _requireWorkspacePermit(workspacePermit, 'cloudLibrary');
    final result = await callEntry('', '__webdav', [
      {...request, 'workspacePermit': workspacePermit},
    ]) as Map;
    _requireWorkspacePermit(workspacePermit, 'cloudLibrary');
    return result['payload'] as String?;
  }

  Future<PlaylistSyncSession> beginPlaylistSync() async {
    final scope = playlistSyncScope;
    final tokens = await Future.wait([
      capturePluginPermit(),
      _captureLibraryPermit(),
    ]);
    _requirePluginPermit(tokens[0]);
    _requireWorkspacePermit(tokens[1], 'cloudLibrary');
    if (scope != playlistSyncScope) {
      throw StateError('workspace_library_context_changed');
    }
    final value = await callEntry('', '__playlistSyncBegin', [
      {'version': 1, 'permit': tokens[1], 'pluginPermit': tokens[0]},
    ]) as Map;
    final session = PlaylistSyncSession._(
      this,
      value['session'] as String,
      value['context'] as String,
      scope,
      tokens[0],
      tokens[1],
    );
    try {
      session.check();
      return session;
    } catch (_) {
      await session.close();
      rethrow;
    }
  }

  /// Volatile permit captured before dispatch, never stored with plugin prefs.
  Future<Map<String, dynamic>> Function()? pluginPermitProvider;

  /// Begin admission before caller-owned asynchronous work. Never persist it.
  Future<Map<String, dynamic>?> capturePluginPermit() => _capturePluginPermit();

  Future<Map<String, dynamic>?> _capturePluginPermit() async {
    final provider = pluginPermitProvider;
    final permit = await provider?.call();
    if (!identical(provider, pluginPermitProvider)) {
      throw StateError('workspace_plugin_binding_changed');
    }
    return permit == null ? null : Map<String, dynamic>.unmodifiable(permit);
  }

  void _requirePluginPermit(Map<String, dynamic>? permit) =>
      _requireWorkspacePermit(permit, 'plugin');

  void _requireWorkspacePermit(
    Map<String, dynamic>? permit,
    String capability,
  ) {
    if (permit == null) return;
    final current = jsonDecode(
      _BakaFfi.instance.call(_engineAddress, '', '__workspace', [
        {
          'version': 1,
          'command': {
            'op': 'check',
            'permit': permit,
            'capability': capability,
          },
        },
      ]),
    );
    if (current != true) {
      throw StateError('workspace_${capability}_permit_expired');
    }
  }

  static bool _workspacePluginError(Object error) =>
      error is RustBridgeException && error.message.startsWith('workspace_') ||
      error is StateError && error.message.toString().startsWith('workspace_');

  Future<void> restorePlugins({Map<String, dynamic>? workspacePermit}) async {
    final permit = workspacePermit ?? await _capturePluginPermit();
    final prefs = await SharedPreferences.getInstance();
    _requirePluginPermit(permit);
    final raw = prefs.getString('plugins.sources.v1');
    if (raw == null) return;
    try {
      final list = _decodeInstalled(raw);
      try {
        final restored = await _activate(
          list,
          activation: _legacyLxActivation(prefs),
          workspacePermit: permit,
          acquirePermit: false,
        );
        await _persistRestoredSnapshots(prefs, restored);
        startupPluginError = null;
        return;
      } catch (error) {
        if (_workspacePluginError(error)) rethrow;
        /* Identify individual failures below. */
      }
      _installed = list;
      _restorePluginMetadata(list);
      await _identifyBrokenPlugins(list, prefs, workspacePermit: permit);
    } catch (e) {
      if (_workspacePluginError(e)) rethrow;
      startupPluginError = e.toString();
    }
  }

  /// 整批加载失败后，按索引序逐个并入以定位坏插件。
  ///
  /// 一个坏插件不应该挡住插件管理页：坏的那个标记为 `enabled=false` 并记下
  /// `error`，其余照常生效。合并后的清单写回 prefs，`startupPluginError`
  /// 汇总成一行。
  Future<void> _identifyBrokenPlugins(
    List<Map<String, String>> list,
    SharedPreferences prefs, {
    Map<String, dynamic>? workspacePermit,
  }) async {
    var accepted = <Map<String, String>>[];
    final errors = <String>[];
    for (final plugin in list) {
      try {
        accepted = await _activate(
          [...accepted, plugin],
          activation: _legacyLxActivation(prefs),
          workspacePermit: workspacePermit,
          acquirePermit: false,
        );
      } catch (e) {
        if (_workspacePluginError(e)) rethrow;
        plugin['enabled'] = 'false';
        plugin['error'] = e.toString();
        accepted.add(plugin);
        errors.add('${plugin['name']}: $e');
      }
    }
    _requirePluginPermit(workspacePermit);
    _installed = _withPluginMetadata(accepted);
    if (await prefs.setString('plugins.sources.v1', jsonEncode(_installed))) {
      await prefs.remove('plugins.selectedLx');
    }
    startupPluginError = errors.isEmpty ? null : errors.join('\n');
  }

  Future<List<Map<String, String>>> _activate(
    List<Map<String, String>> plugins, {
    bool reorderOnly = false,
    bool notify = true,
    Map<String, Object?> activation = const {},
    Map<String, dynamic>? workspacePermit,
    bool acquirePermit = true,
  }) async {
    final permit =
        workspacePermit ??
        (acquirePermit ? await _capturePluginPermit() : null);
    final storageRoot = await _pluginStorageRoot();
    final payload =
        (reorderOnly
                ? plugins.where((plugin) => plugin['enabled'] != 'false')
                : plugins)
            .map(
              (plugin) => storageRoot == null
                  ? {...plugin}
                  : {...plugin, 'storageRoot': storageRoot},
            )
            .toList();
    final engine = _engineAddress;
    final catalogJson = await Isolate.run(
      () => _BakaFfi.instance.reloadPlugins(
        engine,
        payload,
        reorderOnly: reorderOnly,
        activation: activation,
        workspacePermit: permit,
      ),
    );
    _requirePluginPermit(permit);
    final restored = reorderOnly ? plugins : _adoptRegistry(catalogJson);
    if (reorderOnly) _adoptCatalog(catalogJson);
    if (notify) catalogRevision.value++;
    return restored;
  }

  Future<void> _commit(
    List<Map<String, String>> plugins, {
    bool reorderOnly = false,
    Map<String, Object?> activation = const {},
    Map<String, dynamic>? workspacePermit,
    bool acquirePermit = true,
  }) async {
    if (_mutating) throw StateError(tr("插件操作正在进行"));
    _mutating = true;
    _pluginContextRevision++;
    final previous = _installed;
    Map<String, dynamic>? permit;
    try {
      permit =
          workspacePermit ??
          (acquirePermit ? await _capturePluginPermit() : null);
      final restored = await _activate(
        plugins,
        reorderOnly: reorderOnly,
        notify: false,
        activation: activation,
        workspacePermit: permit,
        acquirePermit: false,
      );
      final prefs = await SharedPreferences.getInstance();
      _requirePluginPermit(permit);
      final persisted = _withPluginMetadata(restored);
      await _saveRegistry(prefs, persisted);
      _installed = persisted;
      catalogRevision.value++;
    } catch (error) {
      if (!_workspacePluginError(error)) {
        await _activate(
          previous,
          reorderOnly: reorderOnly,
          notify: false,
          workspacePermit: permit,
          acquirePermit: false,
        );
      }
      rethrow;
    } finally {
      _mutating = false;
    }
  }

  Future<void> _saveRegistry(
    SharedPreferences prefs,
    List<Map<String, String>> plugins,
  ) async {
    try {
      if (!await prefs.setString('plugins.sources.v1', jsonEncode(plugins))) {
        throw StateError(tr("插件保存失败"));
      }
    } catch (_) {
      // SharedPreferences updates its cache before the platform write. Reload
      // the durable value so a later restore cannot apply the failed switch.
      await prefs.reload();
      rethrow;
    }
  }

  Future<void> importPlugin(
    String name,
    String source, {
    String srcUrl = '',
    String kind = 'auto',
    Map<String, dynamic>? workspacePermit,
    bool acquirePermit = true,
  }) async {
    if (source.trim().isEmpty || utf8.encode(source).length > 5 * 1024 * 1024) {
      throw FormatException(tr("插件为空或超过 5 MB"));
    }
    if (!const ['auto', 'native', 'lx'].contains(kind)) {
      throw ArgumentError.value(kind, 'kind');
    }
    final locator = srcUrl.isEmpty ? name : srcUrl;
    String identityId(String candidateKind) => base64Url
        .encode(utf8.encode('$candidateKind:$locator'))
        .replaceAll('=', '');
    final candidateIds = kind == 'auto'
        ? ['auto', 'native', 'lx'].map(identityId).toSet()
        : {identityId(kind)};
    // Reuse IDs created by the former Dart-side detector when an existing
    // import is updated in automatic mode.
    var old = _installed.where((plugin) {
      if (candidateIds.contains(plugin['platform'])) return true;
      // Stable V2 IDs survive an import from a renamed file or new URL. Match
      // the latest locator too, so its next update retains identity checks.
      if (installedPluginInfo(plugin['platform']!)?.apiVersion != 2) {
        return false;
      }
      return (kind == 'auto' || kind == plugin['kind']) &&
          (srcUrl.isNotEmpty
              ? plugin['srcUrl'] == srcUrl
              : (plugin['srcUrl'] ?? '').isEmpty && plugin['name'] == name);
    }).firstOrNull;
    final lxName = _lxPluginName(source, name, kind);
    old ??= lxName == null
        ? null
        : _installed.where((plugin) {
            final metadata = installedPluginInfo(plugin['platform']!);
            return metadata?.kind == 'lx' && metadata?.platform == lxName;
          }).firstOrNull;

    Future<void> commitReplacing(Map<String, String>? existing) {
      final id = existing?['platform'] ?? identityId(kind);
      final previousInfo = existing == null ? null : installedPluginInfo(id);
      final plugin = <String, String>{
        ...?existing,
        'platform': id,
        'name': name,
        'source': source,
        'srcUrl': srcUrl,
        'kind': kind,
        'enabled': existing?['enabled'] ?? 'true',
        'error': '',
      };
      // Explicit re-import/update validates a fresh runtime even when the
      // downloaded bytes match. Other plugins retain their lazy snapshots.
      plugin.remove('lazySnapshot');
      return _commit(
        [
          for (final p in _installed)
            if (p['platform'] == id) plugin else p,
          if (existing == null) plugin,
        ],
        workspacePermit: workspacePermit,
        acquirePermit: acquirePermit,
        activation: {
          'import': {
            'id': id,
            'isNew': existing == null,
            if (previousInfo?.kind == 'lx')
              'expectedLxName': previousInfo!.platform,
            if (previousInfo?.apiVersion == 2)
              'expectedProviderId': previousInfo!.providerId,
          },
        },
      );
    }

    try {
      await commitReplacing(old);
    } on RustBridgeException catch (error) {
      final duplicatePlatform = _duplicateNativePlatform(error.message);
      final existing = duplicatePlatform == null
          ? null
          : _installed.where((plugin) {
              final metadata = installedPluginInfo(plugin['platform']!);
              return metadata?.kind != 'lx' &&
                  metadata?.platform == duplicatePlatform;
            }).firstOrNull;
      if (existing != null && existing['platform'] != old?['platform']) {
        await commitReplacing(existing);
        return;
      }
      if (kind == 'auto' && error.message.contains('[plugin-kind:auto]')) {
        throw PluginKindDetectionException(error.message);
      }
      rethrow;
    }
  }

  static String? _duplicateNativePlatform(String message) {
    const marker = 'Duplicate native plugin platform: ';
    final start = message.indexOf(marker);
    if (start < 0) return null;
    final encoded = message.substring(start + marker.length).trim();
    try {
      final value = jsonDecode(encoded);
      return value is String && value.trim().isNotEmpty ? value : null;
    } catch (_) {
      return encoded.isEmpty ? null : encoded.replaceAll('"', '');
    }
  }

  static String? _lxPluginName(
    String source,
    String fallbackName,
    String kind,
  ) {
    final looksLikeLx =
        kind == 'lx' ||
        (kind == 'auto' &&
            const [
              'lx.',
              'window.lx',
              'globalThis.lx',
              'EVENT_NAMES',
              'currentScriptInfo',
            ].any(source.contains));
    if (!looksLikeLx) return null;
    final header = RegExp(r'^\uFEFF?\s*/\*[\s\S]*?\*/')
        .firstMatch(source)
        ?.group(0);
    final declared = header == null
        ? null
        : RegExp(
            r'^\s*\*?\s*@name\s+(.+?)\s*$',
            caseSensitive: false,
            multiLine: true,
          ).firstMatch(header)?.group(1)?.trim();
    final value = (declared?.isNotEmpty ?? false)
        ? declared!
        : fallbackName.trim();
    return value.isEmpty
        ? 'LX Source'
        : value.substring(0, value.length.clamp(0, 128));
  }

  Future<void> setPluginVariables(String id, Map<String, String> values) =>
      _commit([
        for (final p in _installed)
          p['platform'] == id ? {...p, 'variables': jsonEncode(values)} : p,
      ]);

  /// IDs include disabled plugins, preserving their place when re-enabled.
  Future<void> reorderPlugins(List<String> ids) async {
    final byId = {for (final p in _installed) p['platform']!: p};
    if (ids.length != byId.length ||
        ids.toSet().length != ids.length ||
        ids.any((id) => !byId.containsKey(id))) {
      throw ArgumentError(tr("插件排序列表已变化"));
    }
    if (_mutating) throw StateError(tr("插件操作正在进行"));
    final previous = _installed;
    final previousCatalog = pluginCatalog;
    final previousPlatforms = platforms;
    final next = [for (final id in ids) byId[id]!];
    final catalogById = {for (final p in pluginCatalog) p.id: p};
    final engine = _engineAddress;
    _mutating = true;
    _pluginContextRevision++;
    // ReorderableList requires the new order before its drop animation finishes.
    // Publish once using existing metadata; saving must not rebuild the list again.
    _installed = next;
    pluginCatalog = [
      for (final id in ids)
        if (catalogById.containsKey(id)) catalogById[id]!,
    ];
    platforms = pluginCatalog
        .where((p) => p.kind != 'lx' && p.methods.contains('search'))
        .map((p) => p.platform)
        .toList();
    catalogRevision.value++;
    Map<String, dynamic>? permit;
    try {
      permit = await _capturePluginPermit();
      final payload = next.where((p) => p['enabled'] != 'false').toList();
      await Isolate.run(
        () => _BakaFfi.instance.reloadPlugins(
          engine,
          payload,
          reorderOnly: true,
          workspacePermit: permit,
        ),
      );
      final prefs = await SharedPreferences.getInstance();
      _requirePluginPermit(permit);
      await _saveRegistry(prefs, next);
    } catch (error) {
      _installed = previous;
      pluginCatalog = previousCatalog;
      platforms = previousPlatforms;
      catalogRevision.value++;
      if (!_workspacePluginError(error)) {
        final payload = previous.where((p) => p['enabled'] != 'false').toList();
        await Isolate.run(
          () => _BakaFfi.instance.reloadPlugins(
            engine,
            payload,
            reorderOnly: true,
            workspacePermit: permit,
          ),
        );
      }
      rethrow;
    } finally {
      _mutating = false;
    }
  }

  Future<void> setPluginEnabled(String id, bool enabled) => _commit(
    _installed,
    activation: {
      'toggle': {'id': id, 'enabled': enabled},
    },
  );
  Future<void> removePlugin(String id) async {
    await removePlugins([id]);
  }

  /// Commit the selected removals together through the native registry loader.
  Future<void> removePlugins(Iterable<String> ids) async {
    final selected = ids.toSet();
    if (selected.isEmpty) return;
    await _commit(
      _installed.where((p) => !selected.contains(p['platform'])).toList(),
    );
    for (final id in selected) {
      _pluginMetadata.remove(id);
      _lazySnapshots.remove(id);
    }
  }

  /// Installation identity wins over provider names and compatibility aliases.
  /// A shared old name cannot safely identify one of several active providers.
  PluginCatalogItem? pluginFor(String id) {
    final matches = _pluginMatches(id);
    return matches.length == 1 ? matches.single : null;
  }

  List<PluginCatalogItem> _pluginMatches(String id) {
    if (id.isEmpty) return const [];
    final exact = pluginCatalog.where((plugin) => plugin.id == id).toList();
    if (exact.isNotEmpty) return exact;
    return pluginCatalog.where((plugin) {
      return plugin.platform == id ||
          plugin.providerId == id ||
          (plugin.apiVersion == 2 &&
              (plugin.displayName == id ||
                  plugin.legacyPlatforms.contains(id)));
    }).toList();
  }

  /// Display metadata for an installed plugin, including disabled plugins.
  /// Runtime routing must keep using [pluginFor], which only sees active hosts.
  PluginCatalogItem? installedPluginInfo(String id) =>
      pluginFor(id) ?? _pluginMetadata[id];

  void _restorePluginMetadata(List<Map<String, String>> plugins) {
    for (final plugin in plugins) {
      if (plugin['lazySnapshot'] case final snapshot?) {
        _lazySnapshots[plugin['platform']!] = snapshot;
      }
      final raw = plugin['metadata'];
      if (raw == null || raw.isEmpty) continue;
      try {
        final metadata = PluginCatalogItem.fromJson(
          (jsonDecode(raw) as Map).cast<String, dynamic>(),
        );
        _pluginMetadata[metadata.id] = metadata;
      } catch (_) {
        // Old or corrupt snapshots are refreshed next time the plugin starts.
      }
    }
  }

  List<Map<String, String>> _withPluginMetadata(
    List<Map<String, String>> plugins,
  ) => [
    for (final plugin in plugins)
      if (_pluginMetadata[plugin['platform']] case final metadata?)
        {
          ...plugin,
          'kind': metadata.kind,
          'metadata': jsonEncode(metadata.toJson()),
          'lazySnapshot': ?_lazySnapshots[plugin['platform']],
        }
      else
        {...plugin},
  ];

  String? lxSourceFor(Track track) {
    final matches = _pluginMatches(track.platform);
    if (matches.length > 1) return null;
    final plugin = matches.firstOrNull;
    if (plugin?.kind == 'lx') return null;
    // Stable provider identity remains valid after a display-name change.
    if (plugin?.apiVersion == 2) {
      final source = const {
        'org.lyramesh.qq.l1': 'tx',
        'org.lyramesh.qq.l2': 'tx',
        'org.lyramesh.wy': 'wy',
        'org.lyramesh.kg': 'kg',
        'org.lyramesh.kw': 'kw',
      }[plugin!.providerId];
      if (source != null) return source;
    }
    const names = {
      'qq音乐': 'tx',
      'qq音乐[t]': 'tx',
      'qq音乐[h]': 'tx',
      '网易云音乐': 'wy',
      '网易云音乐[t]': 'wy',
      '酷狗音乐': 'kg',
      '酷狗音乐[t]': 'kg',
      '酷我音乐': 'kw',
      '酷我音乐[t]': 'kw',
      '咪咕音乐': 'mg',
    };
    final labels = plugin == null
        ? [track.platform]
        : [
            plugin.platform,
            if (plugin.apiVersion == 2) ...[
              plugin.displayName,
              ...plugin.legacyPlatforms,
            ],
          ];
    final sources = labels
        .map((name) => names[name.trim().toLowerCase()])
        .whereType<String>()
        .toSet();
    return sources.length == 1 ? sources.single : null;
  }

  List<String> qualitiesFor(Track track) {
    final lx = pluginFor(selectedLxId ?? '');
    final source = lxSourceFor(track);
    final declared = _declaredQualitiesFor(track);
    if (lx?.kind == 'lx' && source != null && lx!.sources[source] is Map) {
      final supported = ((lx.sources[source] as Map)['qualities'] as List)
          .cast<String>()
          .toSet();
      return declared.where(supported.contains).toList();
    }
    if (declared.isNotEmpty) return declared;
    return pluginFor(track.platform)?.supportedQualities ?? const [];
  }

  List<String> _declaredQualitiesFor(Track track) {
    final declared = track.raw['qualities'] ?? track.raw['qualitys'];
    if (declared is Map && declared.isNotEmpty) {
      return declared.entries
          .where((entry) => entry.value != null)
          .map((entry) => entry.key.toString())
          .toList();
    }
    final sourceQualities = track.raw['source'];
    if (sourceQualities is! Map) return const [];
    return sourceQualities.entries
        .where(
          (entry) =>
              entry.value is Map &&
              ((entry.value as Map)['url'] != null ||
                  (entry.value as Map)['size'] != null),
        )
        .map((entry) => entry.key.toString())
        .toList();
  }

  bool canPlayMusicVideo(Track track) =>
      hasMusicVideo(track) &&
      (pluginFor(track.platform)?.methods.contains('getMvSource') ?? false);

  bool canGetMusicComments(Track track) =>
      pluginFor(track.platform)?.methods.contains('getMusicComments') ?? false;

  Future<MusicCommentPage> getMusicComments(Track track, int page) async {
    final result = await callEntry(track.platform, 'getMusicComments', [
      track.toPluginJson(),
      page,
    ]).timeout(const Duration(seconds: 30));
    final json = result as Map;
    return MusicCommentPage(
      (json['items'] as List)
          .map(
            (v) => MusicComment.fromJson(Map<String, dynamic>.from(v as Map)),
          )
          .toList(),
      json['isEnd'] as bool,
    );
  }

  Future<VideoSource> getMvSource(Track track, {String? quality}) async {
    final result = await callEntry(track.platform, 'getMvSource', [
      track.toPluginJson(),
      quality,
    ]).timeout(const Duration(seconds: 30));
    return VideoSource.fromJson(Map<String, dynamic>.from(result as Map));
  }

  Future<VideoSource> getMvDownloadSource(
    Track track, {
    required String quality,
    String? taskLease,
  }) async {
    if (taskLease != null) {
      final result = await callEntry('', '__downloadSource', [
        {
          'taskLease': taskLease,
          'platform': pluginFor(track.platform)?.id ?? track.platform,
          'kind': 'video',
          'args': [track.toPluginJson(), quality],
        },
      ]);
      return VideoSource.fromJson(Map<String, dynamic>.from(result as Map));
    }
    final result = await callEntry(track.platform, '__mvDownloadSource', [
      track.toPluginJson(),
      quality,
    ]);
    return VideoSource.fromJson(Map<String, dynamic>.from(result as Map));
  }

  Future<VideoSource> discoverVideoQualities(
    Track track,
    VideoSource source,
  ) async {
    final choices = await callEntry(track.platform, '__mvQualityChoices', [
      track.toPluginJson(),
      source.json,
    ]);
    return VideoSource.fromJson({
      ...source.json,
      'availableVideoQualities': choices,
    });
  }

  Future<String> videoSizeText(Track track, VideoSource source) async {
    final result = await callEntry(track.platform, '__mvProbeSize', [
      source.json,
    ]);
    final json = result as Map;
    if (json['state'] == 'stream') return tr("流媒体");
    return (json['sizeText'] as String).isEmpty
        ? tr("大小未知")
        : json['sizeText'] as String;
  }

  Future<(Track, List<TrackQualityChoice>)> qualityChoicesFor(
    Track track,
  ) async {
    final lx = pluginFor(selectedLxId ?? '');
    final source = lxSourceFor(track);
    final allowed =
        lx?.kind == 'lx' && source != null && lx!.sources[source] is Map
        ? ((lx.sources[source] as Map)['qualities'] as List).cast<String>()
        : pluginFor(track.platform)?.supportedQualities ?? const <String>[];
    final result = await callEntry(track.platform, '__qualityChoices', [
      track.toPluginJson(),
      allowed,
      lx?.kind == 'lx' && source != null && lx!.sources[source] is Map,
    ]).timeout(const Duration(seconds: 15));
    final json = result as Map<String, dynamic>;
    return (
      Track.fromJson(
        Map<String, dynamic>.from(json['track'] as Map),
        platform: track.platform,
      ),
      (json['choices'] as List)
          .map(
            (item) => TrackQualityChoice(
              item['value'] as String,
              item['sizeText'] as String,
            ),
          )
          .toList(),
    );
  }

  static RustBridge get instance {
    final bridge = _instance;
    if (bridge == null) {
      throw StateError('RustBridge.ensure() has not completed');
    }
    return bridge;
  }

  static bool get isReady => _instance != null;

  /// Create the engine and restore its registry in a single worker isolate.
  static Future<RustBridge> ensure(Map<String, String> sources) {
    return _ensure(sources, coreOnly: false);
  }

  /// Create an empty engine without reading/restoring plugin or network prefs.
  /// Workspace startup must restore device policy before activating producers.
  /// Only native transports wired to workspace policy are guarded; other
  /// producers and plugin lifecycle operations still require integration.
  static Future<RustBridge> ensureCore() => _ensure(const {}, coreOnly: true);

  static bool? _coreOnly;

  static Future<RustBridge> _ensure(
    Map<String, String> sources, {
    required bool coreOnly,
  }) {
    // Never silently reuse a legacy engine whose scripts may have run already.
    // Also reject a legacy caller that would assume a core engine is warmed.
    if (_coreOnly != null && _coreOnly != coreOnly) {
      return Future.error(StateError('bridge_startup_mode_conflict'));
    }
    if (_instance != null) return Future.value(_instance!);
    _coreOnly = coreOnly;
    return _initializing ??=
        (coreOnly ? _initializeCore() : _initialize(sources)).whenComplete(() {
          _initializing = null;
          if (_instance == null) _coreOnly = null;
        });
  }

  static Future<RustBridge>? _initializing;

  static Future<RustBridge> _initializeCore() async {
    final address = await Isolate.run(() {
      final address = _BakaFfi.instance.engineNew({});
      try {
        // Close native admission before publishing the bridge, even before
        // the device owner starts reading preferences.
        _BakaFfi.instance.call(address, '', '__workspace', [
          {
            'version': 1,
            'command': {'op': 'snapshot'},
          },
        ]);
        return address;
      } catch (_) {
        _BakaFfi.instance.engineFree(address);
        rethrow;
      }
    });
    final bridge = RustBridge._(address);
    _instance = bridge;
    return bridge;
  }

  static Future<RustBridge> _initialize(Map<String, String> sources) async {
    final prefs = await SharedPreferences.getInstance();
    final network = _savedLxNetwork(prefs);
    final restoredNetwork = network;
    final activation = _legacyLxActivation(prefs);
    final raw = prefs.getString('plugins.sources.v1');

    // prefs 里的注册表可能损坏。原 restorePlugins 把它记进 startupPluginError
    // 而不是让启动失败，这里保持同一语义：解析不了就当作没有插件，
    // 引擎照常建起来，插件管理页仍可打开。
    List<Map<String, String>> installed = const [];
    String? decodeError;
    if (raw != null) {
      try {
        installed = _decodeInstalled(raw);
      } catch (error) {
        decodeError = error.toString();
      }
    }
    final storageRoot = installed.isEmpty ? null : await _pluginStorageRoot();
    final payload = storageRoot == null
        ? installed
        : installed
              .map((plugin) => {...plugin, 'storageRoot': storageRoot})
              .toList();

    final warmed = await Isolate.run(() {
      final address = _BakaFfi.instance.engineNew(sources);
      try {
        _BakaFfi.instance.call(address, '', '__lxNetwork', [restoredNetwork]);
        return _WarmedEngine(
          address,
          raw == null || decodeError != null
              ? jsonEncode({
                  'plugins': const [],
                  'catalog': jsonDecode(
                    _BakaFfi.instance.pluginCatalog(address),
                  ),
                })
              : _BakaFfi.instance.reloadPlugins(
                  address,
                  payload,
                  activation: activation,
                ),
        );
      } catch (error) {
        if (raw == null || decodeError != null) {
          _BakaFfi.instance.engineFree(address);
          rethrow;
        }
        // 首次加载失败时只报上引擎地址，由调用方走逐个重试的既有路径
        // （restorePlugins 的 accepted/errors 循环），保持原错误语义。
        return _WarmedEngine(address, null);
      }
    });

    final bridge = RustBridge._(warmed.address);
    bridge._lxProxyUrl = restoredNetwork['proxyUrl'] as String;
    bridge._lxProbeMedia = restoredNetwork['probeMedia'] as bool;
    try {
      if (decodeError != null) {
        bridge.startupPluginError = decodeError;
        bridge._adoptRegistry(warmed.registryJson!);
      } else {
        await bridge._adoptWarmed(installed, warmed);
      }
      _instance = bridge;
      return bridge;
    } catch (_) {
      // A failed bootstrap must not leak a native engine or publish a facade.
      await Isolate.run(() => _BakaFfi.instance.engineFree(warmed.address));
      rethrow;
    }
  }

  static List<Map<String, String>> _decodeInstalled(String raw) =>
      (jsonDecode(raw) as List)
          .map(
            (e) =>
                (e as Map).map((k, v) => MapEntry(k.toString(), v.toString())),
          )
          .toList();

  /// 接手 [ensure] 在 isolate 内已完成的首次加载结果。
  ///
  /// 语义与 [restorePlugins] 的首轮一致：先尝试整批生效，失败则逐个
  /// 重试并记录坏插件，`startupPluginError` 汇总。
  Future<void> _adoptWarmed(
    List<Map<String, String>> installed,
    _WarmedEngine warmed,
  ) async {
    _installed = installed;
    _restorePluginMetadata(installed);
    if (warmed.registryJson != null) {
      final restored = _adoptRegistry(warmed.registryJson!);
      await _persistRestoredSnapshots(
        await SharedPreferences.getInstance(),
        restored,
      );
      startupPluginError = null;
      return;
    }
    // 首次整批加载失败：复用与 restorePlugins 相同的逐个甄别路径。
    final prefs = await SharedPreferences.getInstance();
    await _identifyBrokenPlugins(installed, prefs);
  }

  // Persist upgraded snapshots once, serialized with bootstrap/user mutations.
  Future<void> _persistRestoredSnapshots(
    SharedPreferences prefs,
    List<Map<String, String>> plugins,
  ) async {
    final next = _withPluginMetadata(plugins);
    final saved =
        jsonEncode(next) == jsonEncode(_installed) ||
        await prefs.setString('plugins.sources.v1', jsonEncode(next));
    _installed = next;
    if (saved && prefs.containsKey('plugins.selectedLx')) {
      await prefs.remove('plugins.selectedLx');
    }
  }

  static Map<String, Object?> _legacyLxActivation(SharedPreferences prefs) => {
    if (prefs.containsKey('plugins.selectedLx'))
      'legacySelectedLx': prefs.getString('plugins.selectedLx'),
  };

  List<Map<String, String>> _adoptRegistry(String registryJson) {
    final result = jsonDecode(registryJson) as Map<String, dynamic>;
    final plugins = _decodeInstalled(jsonEncode(result['plugins']));
    _restorePluginMetadata(plugins);
    _adoptCatalog(jsonEncode(result['catalog']));
    return plugins;
  }

  /// 用已解析好的目录 JSON 更新本实例的目录视图。
  void _adoptCatalog(String catalogJson) {
    for (final item in jsonDecode(catalogJson) as List) {
      if (item is Map &&
          item['id'] is String &&
          item['_lazySnapshot'] is String) {
        _lazySnapshots[item['id'] as String] = item['_lazySnapshot'] as String;
      }
    }
    pluginCatalog = _parsePluginCatalog(catalogJson);
    for (final plugin in pluginCatalog) {
      _pluginMetadata[plugin.id] = plugin;
    }
    platforms = pluginCatalog
        .where((p) => p.kind != 'lx' && p.methods.contains('search'))
        .map((p) => p.platform)
        .toList();
  }

  /// Rust 侧记录的启动阶段耗时。仅埋点开启时调用。
  Future<Map<String, dynamic>> startupProfile() {
    final engine = _engineAddress;
    return Isolate.run(
      () => (jsonDecode(
        _BakaFfi.instance.call(engine, '', '__startupProfile', const []),
      ) as Map).cast<String, dynamic>(),
    );
  }

  /// 搜索。返回 (曲目列表, 是否已到底)。
  Future<(List<Track>, bool)> search(
    String platform,
    String query,
    int page, {
    Map<String, dynamic>? workspacePermit,
  }) async {
    final permit = workspacePermit == null
        ? await _capturePluginPermit()
        : Map<String, dynamic>.unmodifiable(workspacePermit);
    _requirePluginPermit(permit);
    final route = pluginFor(platform)?.id ?? platform;
    final result = await _searchWorker(
      _engineAddress,
      route,
      platform,
      query,
      page,
      permit,
    );
    _requirePluginPermit(permit);
    return result;
  }

  static Future<(List<Track>, bool)> _searchWorker(
    int engine,
    String route,
    String platform,
    String query,
    int page,
    Map<String, dynamic>? permit,
  ) => Isolate.run(() {
    final raw = _BakaFfi.instance.call(engine, route, 'search', [
      query,
      page,
      'music',
    ], workspacePermit: permit);
    return _parseSearch(jsonDecode(raw) as Map<String, dynamic>, platform);
  });

  Future<Track> getMusicInfo(Track track, {int? playbackToken}) async {
    if (track.isLocal) return track;
    final plugin = pluginFor(track.platform);
    if (plugin == null || !plugin.methods.contains('getMusicInfo')) {
      return track;
    }
    try {
      final info = await callEntry(
        plugin.id,
        playbackToken == null ? '__musicInfo' : '__playbackMusicInfo',
        playbackToken == null
            ? [track.toPluginJson()]
            : [
                {'token': playbackToken, 'track': track.toPluginJson()},
              ],
      );
      if (info is Map<String, dynamic>) {
        return Track.fromJson(info, platform: track.platform);
      }
    } catch (_) {
      /* Search metadata remains usable if enrichment fails. */
    }
    return track;
  }

  // Atomic native command: no plugin execution, network I/O or isolate delay.
  int beginPlaybackRequest() => jsonDecode(
    _BakaFfi.instance.call(_engineAddress, '', '__playbackBegin', []),
  ) as int;

  int currentPlaybackRequest() => jsonDecode(
    _BakaFfi.instance.call(_engineAddress, '', '__playbackToken', []),
  ) as int;

  /// Confirm the actual platform-selected variant, after load and before play.
  void acknowledgePlaybackSource(
    Track track,
    MediaSource source, {
    required int token,
  }) {
    _BakaFfi.instance.call(_engineAddress, '', '__playbackInstalled', [
      {
        'token': token,
        'track': {'platform': track.platform, 'id': track.id},
        'url': source.url,
      },
    ]);
  }

  Map<String, dynamic> playbackQueue(Map<String, dynamic> command) =>
      (jsonDecode(
        _BakaFfi.instance.call(_engineAddress, '', '__playbackQueue', [
          command,
        ]),
      ) as Map).cast<String, dynamic>();

  Map<String, dynamic>? playbackListening(Map<String, dynamic> event) {
    final result = jsonDecode(
      _BakaFfi.instance.call(_engineAddress, '', '__playbackListening', [
        event,
      ]),
    );
    return result == null ? null : (result as Map).cast<String, dynamic>();
  }

  /// Application owner supplies the original volatile Stream permit before
  /// dispatch to a worker isolate. Null preserves unmanaged legacy engines.
  Future<Map<String, dynamic>> Function()? playbackPermitProvider;

  Future<Map<String, dynamic>> _resolvePlaybackRequest(
    Map<String, dynamic> request,
  ) async {
    final provider = playbackPermitProvider;
    final permit = await provider?.call();
    if (!identical(provider, playbackPermitProvider)) {
      throw StateError('playback_workspace_binding_changed');
    }
    return (await callEntry('', '__playbackResolve', [
      {...request, 'permit': ?permit},
    ]) as Map).cast<String, dynamic>();
  }

  Future<void> playbackProgress({
    required int token,
    required int positionMs,
    required int durationMs,
    required bool playing,
    required String preferred,
    bool softwareFlac = false,
  }) {
    final request = jsonDecode(
      _BakaFfi.instance.call(_engineAddress, '', '__playbackProgress', [
        {
          'token': token,
          'positionMs': positionMs,
          'durationMs': durationMs,
          'playing': playing,
          'softwareFlac': softwareFlac,
          'preferred': preferred,
          'lx': selectedLxId,
        },
      ]),
    );
    if (request != null) {
      // Rust decides when/what to prefetch. Failure is silent background work.
      return _resolvePlaybackRequest(Map<String, dynamic>.from(request as Map))
          .then<void>((_) {}, onError: (Object _, StackTrace _) {});
    }
    return Future<void>.value();
  }

  Future<Map<String, dynamic>> resolvePlayback(
    Track track, {
    required String preferred,
    int? token,
    bool fresh = false,
    bool fallback = true,
    bool softwareFlac = false,
  }) => _resolvePlaybackRequest({
    'platform': track.platform,
    'track': track.toPluginJson(),
    'preferred': preferred,
    'lx': selectedLxId,
    'token': ?token,
    'fresh': fresh,
    'fallback': fallback,
    'softwareFlac': softwareFlac,
  });

  /// 取播放地址（含必需请求头，如 bilibili 的 Referer）。
  /// 插件合法返回 null（拿不到 URL）时抛异常，由上层决定降级。
  Future<MediaSource> getMediaSource(
    Track track, {
    String quality = '128k',
  }) async {
    if (track.isLocal) {
      return Future.error(
        StateError('local_playback_requires_library_resolver'),
      );
    }
    final permit = await _capturePluginPermit();
    _requirePluginPermit(permit);
    final lx = pluginFor(selectedLxId ?? '');
    final source = lxSourceFor(track);
    final useLx =
        lx?.kind == 'lx' && source != null && lx!.sources.containsKey(source);
    final platform = useLx
        ? lx.id
        : (pluginFor(track.platform)?.id ?? track.platform);
    final trackJson = track.toPluginJson();
    final raw = await _pluginRaw(_engineAddress, platform, 'getMediaSource', [
      trackJson,
      quality,
      if (useLx) source,
    ], permit);
    _requirePluginPermit(permit);
    final json = jsonDecode(raw);
    if (json is Map<String, dynamic> &&
        json['url'] is String &&
        RegExp(
          r'^https?://',
          caseSensitive: false,
        ).hasMatch(json['url'] as String)) {
      return MediaSource.fromJson(json);
    }
    throw RustBridgeException(
      'plugin returned no url (platform: $platform, quality: $quality)',
    );
  }

  /// Task-owned source resolution does not acquire a general Plugin permit.
  Future<MediaSource> getDownloadMediaSource(
    Track track, {
    required String quality,
    required String taskLease,
  }) async {
    if (track.isLocal) {
      throw StateError('local_download_requires_original_source');
    }
    final lx = pluginFor(selectedLxId ?? '');
    final source = lxSourceFor(track);
    final useLx =
        lx?.kind == 'lx' && source != null && lx!.sources.containsKey(source);
    final platform = useLx
        ? lx.id
        : (pluginFor(track.platform)?.id ?? track.platform);
    final result = await callEntry('', '__downloadSource', [
      {
        'taskLease': taskLease,
        'platform': platform,
        'kind': 'audio',
        'args': [track.toPluginJson(), quality, if (useLx) source],
      },
    ]);
    final json = Map<String, dynamic>.from(result as Map);
    if (json['url'] is! String ||
        !RegExp(
          r'^https?://',
          caseSensitive: false,
        ).hasMatch(json['url'] as String)) {
      throw RustBridgeException('download plugin returned no url');
    }
    return MediaSource.fromJson(json);
  }

  Track _associatedLyricTrack(Track track) {
    final source = playbackQueue({
      'command': 'lyricSourceGet',
      'platform': track.platform,
      'id': track.id,
    })['source'];
    if (source is Map) {
      return Track.fromJson(
        Map<String, dynamic>.from(source['raw'] as Map),
        platform: source['platform'] as String,
      );
    }
    return track;
  }

  /// A download owns its lyric request, independently of playback/cache work.
  Future<LyricText> getDownloadLyric(
    Track track, {
    required String taskLease,
  }) async {
    if (track.isLocal) {
      throw StateError('local_download_requires_original_source');
    }
    track = _associatedLyricTrack(track);
    final result = await callEntry('', '__downloadSource', [
      {
        'taskLease': taskLease,
        'platform': pluginFor(track.platform)?.id ?? track.platform,
        'kind': 'lyric',
        'args': [track.toPluginJson()],
      },
    ]);
    return _decodeLyric(result);
  }

  /// 取歌词。插件契约：{rawLrc, translation?, romanization?}。

  /// Bound by the local library owner; local lyrics never use online routing.
  Future<LyricText> Function(Track)? localLyricLoader;

  Future<LyricText> _getLocalLyric(Track track) async {
    final loader = localLyricLoader;
    if (loader == null) {
      return const LyricText(rawLrc: '', parsedLines: []);
    }
    final result = await loader(track);
    if (!identical(loader, localLyricLoader)) {
      throw StateError('local_lyric_library_changed');
    }
    return result;
  }

  Future<LyricText> getLyric(
    Track track, {
    bool useAssociatedSource = true,
    int? playbackToken,
  }) async {
    // Read afresh: sidecars can change without a media rescan or queue mutation.
    if (track.isLocal) return _getLocalLyric(track);
    final permit = await _capturePluginPermit();
    _requirePluginPermit(permit);
    if (useAssociatedSource) track = _associatedLyricTrack(track);
    final engine = _engineAddress;
    final platform = pluginFor(track.platform)?.id ?? track.platform;
    final trackJson = track.toPluginJson();
    final result = await _fetchLyric(
      engine,
      platform,
      trackJson,
      permit,
      playbackToken,
    );
    _requirePluginPermit(permit);
    return result;
  }

  // Only serializable input crosses the worker boundary. Rust owns sharing,
  // cancellation and the parsed-result cache.
  static Future<LyricText> _fetchLyric(
    int engine,
    String platform,
    Map<String, dynamic> trackJson,
    Map<String, dynamic>? permit,
    int? playbackToken,
  ) {
    return Isolate.run(() {
      final raw = _BakaFfi.instance.call(
        engine,
        platform,
        playbackToken == null ? '__lyric' : '__playbackLyric',
        playbackToken == null
            ? [trackJson]
            : [
                {'token': playbackToken, 'track': trackJson},
              ],
        workspacePermit: permit,
      );
      return _decodeLyric(jsonDecode(raw));
    });
  }

  static LyricText _decodeLyric(Object? json) {
    if (json is Map<String, dynamic>) {
      if (json['parseError'] != null) {
        throw RustBridgeException(tr("歌词解析失败：{0}", [json['parseError']]));
      }
      return LyricText(
        rawLrc: json['rawLrc']?.toString() ?? '',
        translation: json['translation']?.toString(),
        romanization: json['romanization']?.toString(),
        downloadLrc: json['downloadLrc'] as String?,
        systemLrc: json['systemLrc'] as String?,
        parsedLines: (json['parsedLines'] as List?)
            ?.map(
              (line) =>
                  LyricLine.fromAmll(Map<String, dynamic>.from(line as Map)),
            )
            .toList(),
      );
    }
    return const LyricText(rawLrc: '');
  }

  /// Invoke a declared V2 capability using its canonical named request.
  Future<Object?> callProviderCapability(
    String platform,
    String capability,
    Map<String, Object?> request, {
    Map<String, dynamic>? workspacePermit,
  }) {
    final provider = pluginFor(platform);
    if (provider?.apiVersion != 2 ||
        !provider!.capabilities.contains(capability)) {
      throw UnsupportedError('Provider does not declare $capability');
    }
    return callEntry(platform, 'v2:$capability', [
      request,
    ], workspacePermit: workspacePermit);
  }

  /// Positional compatibility entry; V2 callers use [callProviderCapability].
  Future<Object?> callEntry(
    String platform,
    String entry,
    List<Object?> args, {
    Map<String, dynamic>? workspacePermit,
  }) async {
    final permit = platform.isEmpty
        ? null
        : workspacePermit == null
        ? await _capturePluginPermit()
        : Map<String, dynamic>.unmodifiable(workspacePermit);
    _requirePluginPermit(permit);
    final route = pluginFor(platform)?.id ?? platform;
    final result = await _pluginResult(
      _engineAddress,
      route,
      entry,
      args,
      permit,
    );
    _requirePluginPermit(permit);
    return result;
  }

  // Decode before Isolate.run transfers ownership of the result. A collection
  // response can contain thousands of songs; decoding its JSON on the caller
  // blocks route animations even though the native plugin call is asynchronous.
  static Future<Object?> _pluginResult(
    int engine,
    String route,
    String entry,
    List<Object?> args,
    Map<String, dynamic>? permit,
  ) => Isolate.run(
    () => jsonDecode(
      _BakaFfi.instance.call(
        engine,
        route,
        entry,
        args,
        workspacePermit: permit,
      ),
    ),
  );

  // Keep worker captures separate from facade/provider Futures.
  static Future<String> _pluginRaw(
    int engine,
    String route,
    String entry,
    List<Object?> args,
    Map<String, dynamic>? permit,
  ) => Isolate.run(
    () => _BakaFfi.instance.call(
      engine,
      route,
      entry,
      args,
      workspacePermit: permit,
    ),
  );

  /// 重新下载并替换备份中登记的插件。替换是 Rust 侧原子的：所有脚本先
  /// 建立新 QuickJS context，全部加载成功后才换入运行 catalog。
  Future<PluginReloadResult> reloadPluginsFromUrls(
    Iterable<String> srcUrls, {
    String kind = 'auto',
    Map<String, dynamic>? workspacePermit,
    bool acquirePermit = true,
  }) async {
    final requested = srcUrls.toSet().toList(growable: false);
    if (requested.isEmpty) return PluginReloadResult(catalog: pluginCatalog);
    final failures = <String>[];
    Map<String, dynamic>? permit;
    try {
      permit = acquirePermit ? await _capturePluginPermit() : workspacePermit;
      _requirePluginPermit(permit);
    } catch (error) {
      return PluginReloadResult(
        catalog: pluginCatalog,
        restoredUrls: const {},
        failures: [for (final url in requested) '$url：$error'],
      );
    }
    final restored = <String>{};
    for (final url in requested) {
      try {
        _requirePluginPermit(permit);
        final uri = Uri.parse(url);
        if (!['http', 'https'].contains(uri.scheme)) {
          throw FormatException(tr("请输入 HTTP(S) 插件地址"));
        }
        final download = await _downloadPlugin(_engineAddress, url, '', permit);
        if (download.error != null) throw RustBridgeException(download.error!);
        final source = download.payload!['source']!;
        // Keep the original task permit across relative subscription children
        // and script registration. Re-entry cannot refresh this old job.
        if (source.trimLeft().startsWith('{')) {
          final subscription = jsonDecode(source);
          if (subscription is Map && subscription['plugins'] is List) {
            for (final item in subscription['plugins'] as List) {
              final child = item is Map ? item['url'] ?? item['srcUrl'] : item;
              if (child is! String) continue;
              _requirePluginPermit(permit);
              final childUrl = uri.resolve(child).toString();
              final script = await _downloadPlugin(
                _engineAddress,
                childUrl,
                '',
                permit,
              );
              if (script.error != null) {
                failures.add(script.error!);
                continue;
              }
              await importPlugin(
                Uri.parse(childUrl).pathSegments.last,
                script.payload!['source']!,
                srcUrl: childUrl,
                kind: kind,
                workspacePermit: permit,
                acquirePermit: false,
              );
              restored.add(childUrl);
            }
            continue;
          }
        }
        await importPlugin(
          uri.pathSegments.isEmpty ? 'plugin.js' : uri.pathSegments.last,
          source,
          srcUrl: url,
          kind: kind,
          workspacePermit: permit,
          acquirePermit: false,
        );
        restored.add(url);
      } catch (e) {
        failures.add('$url：$e');
      }
    }
    return PluginReloadResult(
      catalog: pluginCatalog,
      restoredUrls: restored,
      failures: failures,
    );
  }

  static Future<_PluginDownload> _downloadPlugin(
    int engine,
    String srcUrl,
    String platform,
    Map<String, dynamic>? permit,
  ) async {
    try {
      final raw = await _pluginRaw(engine, '', '__pluginSourceFetch', [
        {'version': 1, 'url': srcUrl, 'permit': permit},
      ], null);
      final source = (jsonDecode(raw) as Map)['source'] as String;
      return _PluginDownload(
        payload: {'platform': platform, 'srcUrl': srcUrl, 'source': source},
      );
    } catch (error) {
      return _PluginDownload(error: '$srcUrl：$error');
    }
  }

  static (List<Track>, bool) _parseSearch(
    Map<String, dynamic> json,
    String platform,
  ) {
    final items = <Track>[];
    final data = json['data'];
    if (data is List) {
      for (final item in data) {
        if (item is Map<String, dynamic>) {
          items.add(Track.fromJson(item, platform: platform));
        }
      }
    }
    return (items, json['isEnd'] == true);
  }

  static List<PluginCatalogItem> _parsePluginCatalog(String raw) =>
      (jsonDecode(raw) as List)
          .whereType<Map<String, dynamic>>()
          .map(PluginCatalogItem.fromJson)
          .toList(growable: false);
}

/// 首次启动不捆绑音源；用户插件通过持久化注册表加载。
Future<Map<String, String>> loadScriptSources() async => {};

class RustBridgeException implements Exception {
  RustBridgeException(this.message);
  final String message;

  @override
  String toString() => 'RustBridgeException: $message';
}

class PluginKindDetectionException implements Exception {
  PluginKindDetectionException(this.details);

  final String details;

  @override
  String toString() => tr("插件类型自动识别失败，请选择普通插件或 LX 音源后重新导入。");
}

/// 歌词原始文本（插件契约形状）。
class LyricText {
  const LyricText({
    required this.rawLrc,
    this.translation,
    this.romanization,
    this.parsedLines,
    this.downloadLrc,
    this.systemLrc,
  });

  /// Rust-decoded, repaired and serialized enhanced LRC for sidecar and tags.
  /// Null means the native library predates the download serialization contract.
  final String? downloadLrc;

  /// Plain original-line LRC serialized from the repaired native model.
  final String? systemLrc;
  final String? romanization;
  final List<LyricLine>? parsedLines;
  final String rawLrc;
  final String? translation;
}

class PluginCatalogItem {
  const PluginCatalogItem({
    required this.id,
    required this.platform,
    required this.version,
    required this.srcUrl,
    this.kind = 'native',
    this.author = '',
    this.description = '',
    this.hints = const {},
    this.sources = const {},
    this.methods = const [],
    this.supportedQualities = const [],
    this.userVariables = const [],
    this.supportedSearchTypes = const [],
    this.searchTypesDeclared = false,
    this.apiVersion = 1,
    String? providerId,
    String? displayName,
    this.capabilities = const [],
    this.manifest = const {},
  }) : _providerId = providerId ?? platform,
       _displayName = displayName ?? platform;

  final String id;
  final String platform;
  final int apiVersion;
  final String _providerId, _displayName;
  final List<String> capabilities;
  final Map<String, dynamic> manifest;
  String get providerId => _providerId;
  String get displayName => _displayName;

  /// Explicit V2 aliases only; tolerate malformed optional manifest metadata.
  List<String> get legacyPlatforms {
    final aliases = manifest['legacyPlatforms'];
    if (apiVersion != 2 || aliases is! List) return const [];
    return aliases
        .whereType<String>()
        .where((alias) => alias.trim().isNotEmpty)
        .toSet()
        .toList(growable: false);
  }

  final String version;
  final String srcUrl;
  final String kind, author, description;
  final Map<String, List<String>> hints;
  final Map<String, dynamic> sources;
  final List<String> methods, supportedQualities;
  final List<String> supportedSearchTypes;
  final bool searchTypesDeclared;
  final List<Map<String, dynamic>> userVariables;

  factory PluginCatalogItem.fromJson(
    Map<String, dynamic> json,
  ) => PluginCatalogItem(
    id: json['id'].toString(),
    platform: json['platform'].toString(),
    apiVersion: json['apiVersion'] is int ? json['apiVersion'] as int : 1,
    providerId: json['providerId'] as String?,
    displayName: json['displayName'] as String?,
    capabilities: (json['capabilities'] as List?)?.cast<String>() ?? const [],
    manifest: (json['manifest'] as Map?)?.cast<String, dynamic>() ?? const {},
    version: json['version'].toString(),
    srcUrl: json['srcUrl']?.toString() ?? '',
    kind: json['kind']?.toString() ?? 'native',
    author: json['author']?.toString() ?? '',
    description: json['description']?.toString() ?? '',
    hints:
        (json['hints'] as Map?)?.map(
          (key, value) =>
              MapEntry(key.toString(), (value as List).cast<String>()),
        ) ??
        const {},
    sources: (json['sources'] as Map?)?.cast<String, dynamic>() ?? {},
    methods: (json['methods'] as List?)?.cast<String>() ?? [],
    supportedSearchTypes:
        (json['supportedSearchType'] as List?)?.cast<String>() ?? const [],
    searchTypesDeclared: json['supportedSearchType'] is List,
    userVariables:
        (json['userVariables'] as List?)
            ?.whereType<Map>()
            .map((v) => v.cast<String, dynamic>())
            .toList() ??
        [],
    supportedQualities:
        (json['supportedQualities'] as List?)?.cast<String>() ?? [],
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'platform': platform,
    'apiVersion': apiVersion,
    'providerId': providerId,
    'displayName': displayName,
    'capabilities': capabilities,
    'manifest': manifest,
    'version': version,
    'srcUrl': srcUrl,
    'kind': kind,
    'author': author,
    'description': description,
    'hints': hints,
    'sources': sources,
    'methods': methods,
    'supportedSearchType': searchTypesDeclared ? supportedSearchTypes : null,
    'supportedQualities': supportedQualities,
    'userVariables': userVariables,
  };
}

class PluginReloadResult {
  const PluginReloadResult({
    required this.catalog,
    this.restoredUrls = const {},
    this.failures = const [],
  });

  final List<PluginCatalogItem> catalog;
  final Set<String> restoredUrls;
  final List<String> failures;
}

class _PluginDownload {
  const _PluginDownload({this.payload, this.error});

  final Map<String, String>? payload;
  final String? error;
}

class TrackQualityChoice {
  const TrackQualityChoice(this.value, this.sizeText);
  final String value;
  final String sizeText;
}

/// Volatile native context; never persist in playlist metadata or backups.
class PlaylistSyncSession {
  PlaylistSyncSession._(
    this._bridge,
    this.id,
    this.context,
    this._scope,
    this._plugin,
    this._library,
  );
  final RustBridge _bridge;
  final String id, context;
  final Object _scope;
  final Map<String, dynamic>? _plugin, _library;
  bool _closed = false;
  Map<String, dynamic>? get pluginPermit => _plugin;

  void check() {
    if (_closed || _scope != _bridge.playlistSyncScope) {
      throw StateError('workspace_library_context_changed');
    }
    _bridge._requirePluginPermit(_plugin);
    _bridge._requireWorkspacePermit(_library, 'cloudLibrary');
  }

  Future<Map<String, dynamic>> commit({
    required String database,
    required String playlist,
    required List sources,
    required List snapshots,
  }) async {
    check();
    final result = await _bridge.callEntry('', '__playlistSyncCommit', [
      {
        'version': 1,
        'session': id,
        'database': database,
        'playlist': playlist,
        'sources': sources,
        'snapshots': snapshots,
      },
    ]);
    check();
    return Map<String, dynamic>.from(result as Map);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _bridge.callEntry('', '__playlistSyncCancel', [id]);
  }
}
