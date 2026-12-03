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
import 'installed_app_version.dart';
import '../plugins/plugin_contract.dart' as contract;
import '../plugins/plugin_identity_migration.dart';
import '../plugins/plugin_binding_policy.dart';
import '../plugins/plugin_import_content.dart';
import '../plugins/phone_plugin_import.dart';

part 'phone_plugin_import_bridge.dart';

/// Read intent only. Rust owns expiry, sharing and publication across contexts.
enum CachePolicy { preferCache, refresh }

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
    List<Map<String, Object?>> bindings = const [],
    Map<String, dynamic>? workspacePermit,
  }) {
    final pluginsPtr = _toNative(
      jsonEncode(
        reorderOnly
            ? {
                'ids': plugins.map((p) => p['id']).toList(),
                'workspacePermit': ?workspacePermit,
              }
            : {
                'plugins': plugins
                    .map(
                      (row) => {
                        ...(Map<String, String>.from(row)..remove('kind')),
                        'enabled': row['enabled'] != 'false',
                        'variables': jsonDecode(row['variables'] ?? '{}'),
                        if (row['metadata'] case final raw?)
                          'metadata': jsonDecode(raw),
                      },
                    )
                    .toList(),
                'bindings': bindings,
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

/// 插件引擎的 Dart 侧门面。在主 isolate 持有引擎地址，所有调用下沉到
/// worker isolate。
class RustBridge {
  RustBridge._(this._engineAddress);

  final int _engineAddress;
  String _pluginProxyUrl = '';
  bool _pluginProbeMedia = false;
  bool _pluginNetworkConfiguring = false;
  String get pluginProxyUrl => _pluginProxyUrl;
  bool get pluginProbeMedia => _pluginProbeMedia;

  static Map<String, Object?> _savedPluginNetwork(SharedPreferences prefs) {
    var network = <String, Object?>{'proxyUrl': '', 'probeMedia': false};
    try {
      final saved = jsonDecode(prefs.getString('plugins.network.v2') ?? '{}');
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
  Future<void> restorePluginNetwork({
    required Map<String, dynamic> workspacePermit,
  }) async {
    final permit = Map<String, dynamic>.unmodifiable(workspacePermit);
    _requirePluginPermit(permit);
    final prefs = await SharedPreferences.getInstance();
    _requirePluginPermit(permit);
    await PluginIdentityMigration.migrateNetworkPreferences(
      prefs,
      checkCurrent: () => _requirePluginPermit(permit),
    );
    final network = _savedPluginNetwork(prefs);
    await callEntry('', '__pluginNetwork', [
      {...network, 'workspacePermit': permit},
    ]);
    _requirePluginPermit(permit);
    _pluginProxyUrl = network['proxyUrl'] as String;
    _pluginProbeMedia = network['probeMedia'] == true;
  }

  Future<void> configurePluginNetwork({
    required String proxyUrl,
    required bool probeMedia,
  }) async {
    if (_pluginNetworkConfiguring) throw StateError(tr('插件操作正在进行'));
    _pluginNetworkConfiguring = true;
    final previous = {
      'proxyUrl': _pluginProxyUrl,
      'probeMedia': _pluginProbeMedia,
    };
    Map<String, dynamic>? permit;
    final next = {'proxyUrl': proxyUrl.trim(), 'probeMedia': probeMedia};
    try {
      permit = await _capturePluginPermit();
      _requirePluginPermit(permit);
      await callEntry('', '__pluginNetwork', [
        {...next, 'workspacePermit': ?permit},
      ]);
      _requirePluginPermit(permit);
      final prefs = await SharedPreferences.getInstance();
      _requirePluginPermit(permit);
      try {
        if (!await prefs.setString('plugins.network.v2', jsonEncode(next))) {
          throw StateError(tr('插件保存失败'));
        }
      } catch (_) {
        await prefs.reload();
        rethrow;
      }
      _requirePluginPermit(permit);
      _pluginProxyUrl = proxyUrl.trim();
      _pluginProbeMedia = probeMedia;
    } catch (error) {
      if (!_workspacePluginError(error)) {
        _requirePluginPermit(permit);
        await callEntry('', '__pluginNetwork', [
          {...previous, 'workspacePermit': ?permit},
        ]);
      }
      rethrow;
    } finally {
      _pluginNetworkConfiguring = false;
    }
  }

  static RustBridge? _instance;

  /// 已启用且声明 search 方法的普通插件平台名称。
  List<String> platforms = const [];
  List<PluginCatalogItem> pluginCatalog = const [];
  bool get pluginMutationInProgress => _mutating || _identityMigrating;
  int _pluginContextRevision = 0;
  int get pluginContextRevision => _pluginContextRevision;
  final Map<String, PluginCatalogItem> _pluginMetadata = {};
  final Map<String, String> _lazySnapshots = {};
  final catalogRevision = ValueNotifier<int>(0);
  List<Map<String, String>> _installed = [];
  List<Map<String, String>> _legacyPlugins = [];
  final Set<String> _lxUpgrades = {};

  /// Retained for the upgrade guide only; never passed to the script runtime.
  List<Map<String, String>> get legacyPlugins => _legacyPlugins
      .map((row) => Map<String, String>.unmodifiable(row))
      .toList();
  Future<void> Function(Map<String, String>)? migrateDownloadIdentities;
  Future<void> Function(Future<void> Function())? identityMigrationGuard;
  final migratedProviderIdentities = ValueNotifier<Map<String, String>>(
    const {},
  );

  Future<void> _performIdentityMigration(
    Future<Map<String, String>> Function() action,
  ) async {
    if (_identityMigrating) throw StateError(tr('插件操作正在进行'));
    _identityMigrating = true;
    Future<void> perform() async {
      final aliases = await action();
      if (aliases.isEmpty) return;
      playbackQueue({
        'command': 'migrateProviderIdentities',
        'aliases': aliases,
      });
      migratedProviderIdentities.value = Map.unmodifiable(aliases);
    }

    final guard = identityMigrationGuard;
    try {
      if (guard == null) {
        await perform();
      } else {
        await guard(perform);
      }
    } finally {
      _identityMigrating = false;
    }
  }

  bool _mutating = false;
  bool _identityMigrating = false;
  List<Map<String, String>> get installedPlugins =>
      _installed.map((p) => Map<String, String>.unmodifiable(p)).toList();

  List<contract.ResolverBinding> _bindings = const [];
  List<contract.ResolverBinding> get resolverBindings =>
      List.unmodifiable(_bindings);
  PluginCatalogItem? resolverFor(String providerId) {
    final binding = _bindings
        .where((b) => b.providerId == providerId)
        .firstOrNull;
    return binding == null ? null : pluginFor(binding.resolverId);
  }

  Future<void> bindResolver(String providerId, String? resolverId) async {
    if (resolverId != null &&
        pluginFor(providerId)?.supportsResolverBinding != true) {
      throw StateError(tr('仅公开 V2 插件可绑定解析器'));
    }
    await _commit(
      _installed,
      bindings: [
        for (final binding in _bindings)
          if (binding.providerId != providerId) binding,
        if (resolverId != null)
          contract.ResolverBinding.fromJson({
            'providerId': providerId,
            'resolverId': resolverId,
          }),
      ],
    );
  }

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
    startupPluginError = null;
    _restoreLegacyPlugins(prefs);
    final legacyError = startupPluginError;
    final raw = prefs.getString('plugins.registry.v2');
    if (raw == null) {
      await _upgradeLegacyLxPlugins();
      catalogRevision.value++;
      return;
    }
    try {
      final registry = jsonDecode(raw) as Map;
      if (registry['version'] != 2)
        throw const FormatException('Invalid plugin registry version');
      final list = _decodeInstalled(jsonEncode(registry['plugins']));
      final bindings = (registry['bindings'] as List)
          .map(
            (value) => contract.ResolverBinding.fromJson(
              Map<String, Object?>.from(value as Map),
            ),
          )
          .toList();
      final restored = await _activate(
        list,
        notify: false,
        bindings: bindings,
        workspacePermit: permit,
        acquirePermit: false,
      );
      _installed = _withPluginMetadata(restored);
      try {
        await _saveRegistry(prefs, _installed);
      } finally {
        // Activation has applied even if the metadata checkpoint fails. Notify
        // once installed names (including disabled providers) are ready.
        catalogRevision.value++;
      }
      startupPluginError = legacyError;
      await _upgradeLegacyLxPlugins();
    } catch (error) {
      if (_workspacePluginError(error)) rethrow;
      startupPluginError = error.toString();
    }
  }

  void _restoreLegacyPlugins(SharedPreferences prefs) {
    _legacyPlugins = [];
    final raw = prefs.get('plugins.sources.v1');
    if (raw == null) return;
    try {
      final rows = jsonDecode(raw as String) as List;
      final replacements =
          jsonDecode(prefs.getString('plugins.replacements.v2') ?? '{}') as Map;
      final completed = jsonDecode(
        prefs.getString('plugins.identityMigration.v2') ?? '{}',
      ) as Map;
      for (final value in rows) {
        final row = Map<String, Object?>.from(value as Map);
        final id = row['platform'] ?? row['id'];
        if (id is! String || id.isEmpty) continue;
        Map? metadata;
        try {
          final saved = row['metadata'];
          metadata = (saved is String ? jsonDecode(saved) : saved) as Map?;
        } catch (_) {
          // Even incomplete old metadata must leave the installation visible.
        }
        final kind = row['kind'] ?? metadata?['kind'];
        final priorTarget = completed[id] ?? completed[metadata?['platform']];
        final replacement =
            replacements[id] ??
            (priorTarget is String
                ? {
                    'id': priorTarget,
                    'name':
                        installedPluginInfo(priorTarget)?.displayName ??
                        priorTarget,
                  }
                : null);
        _legacyPlugins.add({
          for (final entry in row.entries)
            entry.key: entry.value is String
                ? entry.value as String
                : jsonEncode(entry.value),
          'id': id,
          'name':
              (metadata?['name'] ?? metadata?['platform'] ?? row['name'] ?? id)
                  .toString(),
          'srcUrl': (row['srcUrl'] ?? '').toString(),
          if (metadata?['version'] != null)
            'version': metadata!['version'].toString(),
          if (metadata?['author'] != null)
            'author': metadata!['author'].toString(),
          'kind': kind == 'lx' || kind == 'resolver' ? 'resolver' : 'provider',
          'enabled': 'false',
          'legacyEnabled': row['enabled'] == false || row['enabled'] == 'false'
              ? 'false'
              : 'true',
          'requiresUpgrade': 'true',
          if (replacement is Map) ...{
            'replacementId': replacement['id'].toString(),
            'replacementName': replacement['name'].toString(),
          },
        });
      }
    } catch (_) {
      startupPluginError = tr('无法读取原有插件列表，请从备份恢复后重试。');
    }
  }

  /// Replace only the explicitly selected installation and its unambiguous labels.
  Future<void> migrateLegacyPlugin(String oldId, String targetId) async {
    if (_mutating || _identityMigrating) throw StateError(tr('插件操作正在进行'));
    final old = _legacyPlugins.where((row) => row['id'] == oldId).firstOrNull;
    final target = pluginFor(targetId);
    if (old == null ||
        old['kind'] != 'provider' ||
        target?.kind != 'provider') {
      throw StateError(tr('请选择原有音乐插件和已启用的新插件。'));
    }
    _mutating = true;
    _pluginContextRevision++;
    try {
      final pluginPermit = await _capturePluginPermit();
      final libraryPermit = await _captureLibraryPermit();
      void check() {
        _requirePluginPermit(pluginPermit);
        _requireWorkspacePermit(libraryPermit, 'cloudLibrary');
      }

      check();
      final prefs = await SharedPreferences.getInstance();
      check();
      final replacements = Map<String, Object?>.from(
        jsonDecode(prefs.getString('plugins.replacements.v2') ?? '{}') as Map,
      );
      final prior = replacements[oldId];
      if ((prior is Map && prior['id'] != targetId) ||
          (old['replacementId'] != null && old['replacementId'] != targetId)) {
        throw StateError(tr('请继续上次选择的新插件，完成剩余迁移。'));
      }
      final aliases = <String, String>{if (oldId != targetId) oldId: targetId};
      String? label(Map<String, String> row) {
        try {
          final info = jsonDecode(row['metadata'] ?? '{}') as Map;
          return info['platform'] as String?;
        } catch (_) {
          return null;
        }
      }

      final alias = label(old);
      if (alias != null && alias != oldId && alias != targetId) {
        if (_legacyPlugins.any(
          (row) =>
              row['id'] != oldId && (row['id'] == alias || label(row) == alias),
        )) {
          throw StateError(tr('多个原有插件使用同一名称，请先确认这些歌曲的来源。'));
        }
        aliases[alias] = targetId;
      }
      await _performIdentityMigration(() async {
        await PluginIdentityMigration.migrateProviderIdentities(
          aliases,
          checkCurrent: check,
          beforeMigrate: (_) async {
            // Pin before crossing stores so partial retries keep one owner.
            if (!await prefs.setString(
              'plugins.replacements.v2',
              jsonEncode({
                ...replacements,
                oldId: {'id': targetId, 'name': target!.displayName},
              }),
            )) {
              await prefs.reload();
              throw StateError(tr('插件保存失败'));
            }
            _restoreLegacyPlugins(prefs);
            check();
            await migrateDownloadIdentities?.call(aliases);
          },
        );
        return aliases;
      });
      check();
      await _removeLegacyPlugin(oldId, checkCurrent: check);
    } on StateError catch (error) {
      if (error.message == 'plugin_identity_collision_unproven') {
        throw StateError(tr('部分歌曲的记录无法确认对应关系，已保留原有插件和记录，请检查备份后重试。'));
      }
      rethrow;
    } finally {
      _mutating = false;
      catalogRevision.value++;
    }
  }

  static const _dataMigrationPendingKey = 'plugins.dataMigration.pending.v2';

  Map<String, Object?> _pendingPluginDataMigrations(SharedPreferences prefs) =>
      Map<String, Object?>.from(
        jsonDecode(prefs.getString(_dataMigrationPendingKey) ?? '{}') as Map,
      );

  bool _samePluginDataPlatform(
    PluginCatalogItem? source,
    PluginCatalogItem? target,
  ) =>
      source?.kind == 'provider' &&
      target?.kind == 'provider' &&
      source!.id != target!.id &&
      source.sourceId != null &&
      source.sourceId == target.sourceId;

  /// Candidates for an explicit data move; never inferred during import/restore.
  Future<List<PluginCatalogItem>> pluginDataMigrationTargets(
    String sourceId,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final pending = _pendingPluginDataMigrations(prefs);
    final prior = pending[sourceId];
    final source = installedPluginInfo(sourceId);
    return pluginCatalog.where((target) {
      if (!_samePluginDataPlatform(source, target)) return false;
      if (prior is Map && prior['id'] != target.id) return false;
      return !pending.entries.any(
        (entry) =>
            entry.key != sourceId &&
            (entry.key == target.id ||
                (entry.value is Map &&
                    [
                      sourceId,
                      target.id,
                    ].contains((entry.value as Map)['id']))),
      );
    }).toList();
  }

  /// Move saved listening data while preserving both plugin installations.
  Future<void> migratePluginData(String sourceId, String targetId) async {
    if (_mutating || _identityMigrating) throw StateError(tr('插件操作正在进行'));
    final source = installedPluginInfo(sourceId);
    final target = pluginFor(targetId);
    if (!_samePluginDataPlatform(source, target)) {
      throw StateError(tr('请选择同平台的其他音乐插件，并启用目标插件。'));
    }
    _mutating = true;
    _pluginContextRevision++;
    try {
      final pluginPermit = await _capturePluginPermit();
      final libraryPermit = await _captureLibraryPermit();
      void check() {
        _requirePluginPermit(pluginPermit);
        _requireWorkspacePermit(libraryPermit, 'cloudLibrary');
      }

      check();
      final prefs = await SharedPreferences.getInstance();
      check();
      final pending = _pendingPluginDataMigrations(prefs);
      final prior = pending[sourceId];
      if (prior is Map && prior['id'] != targetId) {
        throw StateError(tr('请继续上次选择的新插件，完成剩余迁移。'));
      }
      if (pending.entries.any(
        (entry) =>
            entry.key != sourceId &&
            (entry.key == targetId ||
                (entry.value is Map &&
                    [sourceId, targetId].contains((entry.value as Map)['id']))),
      )) {
        throw StateError(tr('请先完成相关插件尚未完成的数据迁移。'));
      }
      Future<void> savePending(Map<String, Object?> value) async {
        check();
        try {
          if (!await prefs.setString(
            _dataMigrationPendingKey,
            jsonEncode(value),
          )) {
            throw StateError(tr('插件保存失败'));
          }
        } catch (_) {
          await prefs.reload();
          rethrow;
        }
        check();
      }

      final aliases = {sourceId: targetId};
      await _performIdentityMigration(() async {
        await PluginIdentityMigration.migrateProviderIdentities(
          aliases,
          checkCurrent: check,
          beforeMigrate: (_) async {
            await savePending({
              ...pending,
              sourceId: {'id': targetId, 'name': target!.displayName},
            });
            await migrateDownloadIdentities?.call(aliases);
          },
        );
        return aliases;
      });
      // Keep the retry destination until preferences and native queues agree.
      await savePending({...pending}..remove(sourceId));
    } on StateError catch (error) {
      if (error.message == 'plugin_identity_collision_unproven') {
        throw StateError(tr('部分歌曲记录无法确认对应关系，已保留插件和原始记录，请检查后重试。'));
      }
      rethrow;
    } finally {
      _mutating = false;
      catalogRevision.value++;
    }
  }

  Future<void> removeLegacyPlugin(String oldId) async {
    if (_mutating || _identityMigrating || _lxUpgrades.contains(oldId))
      throw StateError(tr('插件操作正在进行'));
    _mutating = true;
    try {
      final permit = await _capturePluginPermit();
      await _removeLegacyPlugin(
        oldId,
        checkCurrent: () => _requirePluginPermit(permit),
      );
    } finally {
      _mutating = false;
      catalogRevision.value++;
    }
  }

  /// Adapt original LX logic into a normal V2 package before retiring its entry.
  Future<void> upgradeLegacyLxPlugin(String oldId) async {
    if (_mutating || _identityMigrating) throw StateError(tr('插件操作正在进行'));
    final old = _legacyPlugins.where((row) => row['id'] == oldId).firstOrNull;
    if (old == null || old['kind'] != 'resolver') {
      throw StateError(tr('请选择需要升级的 LX解析。'));
    }
    if (!_lxUpgrades.add(oldId)) throw StateError(tr('插件操作正在进行'));
    try {
      final permit = await _capturePluginPermit();
      _requirePluginPermit(permit);
      final converted = await callEntry('', '__pluginConvertLegacyLx', [
        {
          'source': old['source'] ?? '',
          'id': oldId,
          'name': old['name'] ?? oldId,
          'variables': jsonDecode(old['variables'] ?? '{}'),
          'enabled': old['legacyEnabled'] != 'false',
          'workspacePermit': ?permit,
        },
      ]) as Map;
      _requirePluginPermit(permit);
      final current = _legacyPlugins
          .where((row) => row['id'] == oldId)
          .firstOrNull;
      if (current?['source'] != old['source'] ||
          current?['legacyEnabled'] != old['legacyEnabled']) {
        throw StateError(tr('插件操作正在进行'));
      }
      await importPlugin(
        old['name'] ?? oldId,
        converted['source'] as String,
        srcUrl: old['srcUrl'] ?? '',
        workspacePermit: permit,
        acquirePermit: false,
        legacyLxId: oldId,
        initialVariables: old['variables'],
        initialEnabled: old['legacyEnabled'] != 'false',
        legacyLxSource: old['source'],
      );
      _requirePluginPermit(permit);
      final prefs = await SharedPreferences.getInstance();
      final selected = prefs.getString('plugins.selectedLx');
      if (selected == oldId && old['legacyEnabled'] != 'false') {
        final resolver = pluginFor(converted['id'] as String);
        if (resolver != null) {
          if (!await prefs.setString(
            'plugins.pendingLxSelection.v2',
            jsonEncode({'id': resolver.id, 'sources': resolver.sources}),
          )) {
            await prefs.reload();
            throw StateError(tr('插件保存失败'));
          }
          await _applyPendingLegacyLxSelection(permit);
        }
      }
      if (_mutating ||
          _identityMigrating ||
          !_installed.any(
            (row) =>
                row['id'] == converted['id'] &&
                row['source'] == converted['source'],
          )) {
        throw StateError(tr('插件操作正在进行'));
      }
      _mutating = true;
      try {
        await _removeLegacyPlugin(
          oldId,
          checkCurrent: () => _requirePluginPermit(permit),
        );
      } finally {
        _mutating = false;
      }
      catalogRevision.value++;
    } catch (error) {
      if (_workspacePluginError(error)) rethrow;
      throw StateError(tr('暂时无法升级此 LX解析，请重试或添加更新版本。'));
    } finally {
      _lxUpgrades.remove(oldId);
    }
  }

  Future<void> _applyPendingLegacyLxSelection(
    Map<String, dynamic>? permit, {
    String? phoneSessionId,
    Map<String, Object?>? phoneManifests,
    void Function()? checkCurrent,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    _requirePluginPermit(permit);
    checkCurrent?.call();
    final raw = prefs.getString('plugins.pendingLxSelection.v2');
    if (raw == null) return;
    final pending = jsonDecode(raw) as Map;
    final resolver = pluginFor(pending['id'] as String);
    if (resolver?.kind != 'resolver') return;
    final sources = (pending['sources'] as List).cast<String>().toSet();
    final eligible = pluginCatalog
        .where(
          (provider) =>
              provider.supportsResolverBinding &&
              sources.contains(provider.sourceId) &&
              resolver!.sources.contains(provider.sourceId),
        )
        .toList();
    if (eligible.isEmpty) return;
    await _commit(
      _installed,
      bindings: [
        ..._bindings,
        for (final provider in eligible)
          if (!_bindings.any((binding) => binding.providerId == provider.id))
            contract.ResolverBinding.fromJson({
              'providerId': provider.id,
              'resolverId': resolver!.id,
            }),
      ],
      workspacePermit: permit,
      acquirePermit: false,
      activation: {
        'phoneSessionId': ?phoneSessionId,
        'phoneManifests': ?phoneManifests,
      },
      checkCurrent: checkCurrent,
    );
    checkCurrent?.call();
    sources.removeAll(eligible.map((provider) => provider.sourceId));
    if (!await prefs.setString(
      'plugins.pendingLxSelection.v2',
      jsonEncode({'id': resolver!.id, 'sources': sources.toList()}),
    )) {
      await prefs.reload();
      throw StateError(tr('插件保存失败'));
    }
  }

  Future<void> _upgradeLegacyLxPlugins() async {
    for (final row in List.of(_legacyPlugins)) {
      if (row['kind'] != 'resolver') continue;
      try {
        await upgradeLegacyLxPlugin(row['id']!);
      } catch (error) {
        if (_workspacePluginError(error)) rethrow;
        // Its stopped entry remains an actionable retry, rather than vanishing.
      }
    }
  }

  Future<void> _removeLegacyPlugin(
    String oldId, {
    required void Function() checkCurrent,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    checkCurrent();
    final raw = prefs.getString('plugins.sources.v1');
    if (raw == null) return;
    final rows = jsonDecode(raw) as List;
    final remaining = rows.where((value) {
      final row = value as Map;
      return (row['platform'] ?? row['id']) != oldId;
    }).toList();
    if (!await prefs.setString('plugins.sources.v1', jsonEncode(remaining))) {
      await prefs.reload();
      throw StateError(tr('原有插件移除失败，请重试。'));
    }
    _restoreLegacyPlugins(prefs);
  }

  Future<List<Map<String, String>>> _activate(
    List<Map<String, String>> plugins, {
    bool reorderOnly = false,
    bool notify = true,
    Map<String, Object?> activation = const {},
    List<contract.ResolverBinding>? bindings,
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
    final bindingPayload = (bindings ?? _bindings)
        .map((b) => b.toJson())
        .toList();
    final catalogJson = await Isolate.run(
      () => _BakaFfi.instance.reloadPlugins(
        engine,
        payload,
        reorderOnly: reorderOnly,
        activation: activation,
        bindings: bindingPayload,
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
    List<contract.ResolverBinding>? bindings,
    Map<String, dynamic>? workspacePermit,
    bool acquirePermit = true,
    void Function()? checkCurrent,
  }) async {
    if (_mutating || _identityMigrating) throw StateError(tr("插件操作正在进行"));
    _mutating = true;
    _pluginContextRevision++;
    final previous = _installed;
    final previousBindings = _bindings;
    Map<String, dynamic>? permit;
    var activated = false;
    SharedPreferences? savedPreferences;
    String? previousRegistry;
    try {
      permit =
          workspacePermit ??
          (acquirePermit ? await _capturePluginPermit() : null);
      checkCurrent?.call();
      final restored = await _activate(
        plugins,
        reorderOnly: reorderOnly,
        notify: false,
        activation: activation,
        bindings: bindings,
        workspacePermit: permit,
        acquirePermit: false,
      );
      activated = true;
      checkCurrent?.call();
      final prefs = await SharedPreferences.getInstance();
      _requirePluginPermit(permit);
      checkCurrent?.call();
      final persisted = _withPluginMetadata(restored);
      previousRegistry = prefs.getString('plugins.registry.v2');
      await _saveRegistry(prefs, persisted);
      savedPreferences = prefs;
      checkCurrent?.call();
      _installed = persisted;
    } catch (error) {
      try {
        if (checkCurrent != null && savedPreferences != null) {
          final saved = previousRegistry == null
              ? await savedPreferences.remove('plugins.registry.v2')
              : await savedPreferences.setString(
                  'plugins.registry.v2',
                  previousRegistry,
                );
          if (!saved) {
            await savedPreferences.reload();
            throw StateError(tr('插件保存失败'));
          }
        }
      } finally {
        if (!_workspacePluginError(error) &&
            (checkCurrent == null || activated)) {
          await _activate(
            previous,
            bindings: previousBindings,
            reorderOnly: reorderOnly,
            notify: false,
            workspacePermit: permit,
            acquirePermit: false,
          );
        }
      }
      rethrow;
    } finally {
      _mutating = false;
      // Both successful activation and rollback retire the old read context.
      // Notify only after readers can use the settled registry again.
      catalogRevision.value++;
    }
  }

  Future<void> _saveRegistry(
    SharedPreferences prefs,
    List<Map<String, String>> plugins,
  ) async {
    try {
      if (!await prefs.setString(
        'plugins.registry.v2',
        jsonEncode({
          'version': 2,
          'plugins': plugins,
          'bindings': _bindings.map((b) => b.toJson()).toList(),
        }),
      )) {
        throw StateError(tr("插件保存失败"));
      }
    } catch (_) {
      // SharedPreferences updates its cache before the platform write. Reload
      // the durable value so a later restore cannot apply the failed switch.
      await prefs.reload();
      rethrow;
    }
  }

  PhonePluginImportClient createPhonePluginImportClient() =>
      _RustPhonePluginImportClient(this);

  /// Import a selected/pasted document by content, including subscriptions.
  Future<void> importPluginContent(
    String name,
    String source, {
    String kind = 'auto',
  }) async {
    final entries = pluginSubscriptionEntries(source);
    if (entries == null) {
      await importPlugin(name, source.replaceFirst('\uFEFF', ''), kind: kind);
      return;
    }
    final urls = <String>[];
    for (final entry in entries) {
      final child = entry is Map ? entry['url'] ?? entry['srcUrl'] : entry;
      final uri = child is String ? Uri.tryParse(child) : null;
      if (uri == null ||
          !['http', 'https'].contains(uri.scheme) ||
          uri.host.isEmpty) {
        throw const FormatException(
          'Local subscriptions require absolute HTTP(S) plugin URLs',
        );
      }
      urls.add(uri.toString());
    }
    final result = await reloadPluginsFromUrls(urls, kind: kind);
    if (result.failures.isNotEmpty) {
      throw StateError(result.failures.join('\n'));
    }
  }

  Future<void> importPlugin(
    String name,
    String source, {
    String srcUrl = '',
    Map<String, dynamic>? workspacePermit,
    bool acquirePermit = true,
    String? expectedId,
    String? legacyLxId,
    String? initialVariables,
    bool initialEnabled = true,
    String? legacyLxSource,
    String kind = 'auto',
  }) async {
    final permit =
        workspacePermit ??
        (acquirePermit ? await _capturePluginPermit() : null);
    final plugin = await _preparePluginRecord(
      name,
      source,
      srcUrl: srcUrl,
      workspacePermit: permit,
      acquirePermit: false,
      expectedId: expectedId,
      legacyLxId: legacyLxId,
      initialVariables: initialVariables,
      initialEnabled: initialEnabled,
      legacyLxSource: legacyLxSource,
      kind: kind,
    );
    final id = plugin['id']!;
    final existing = _installed.any((row) => row['id'] == id);
    await _commit(
      [
        for (final row in _installed)
          if (row['id'] == id) plugin else row,
        if (!existing) plugin,
      ],
      activation: {
        'import': {'id': id, 'isNew': !existing},
      },
      workspacePermit: permit,
      acquirePermit: false,
    );
    await _applyPendingLegacyLxSelection(permit);
  }

  Future<Map<String, String>> _preparePluginRecord(
    String name,
    String source, {
    String srcUrl = '',
    Map<String, dynamic>? workspacePermit,
    bool acquirePermit = true,
    String? expectedId,
    String? legacyLxId,
    String? initialVariables,
    bool initialEnabled = true,
    String? legacyLxSource,
    String kind = 'auto',
    String? phoneSessionId,
  }) async {
    if (source.trim().isEmpty ||
        utf8.encode(source).length > contract.pluginSourceByteLimit)
      throw const FormatException('Plugin is empty or larger than 10 MB');
    final permit =
        workspacePermit ??
        (acquirePermit ? await _capturePluginPermit() : null);
    _requirePluginPermit(permit);
    if (!const ['auto', 'v2', 'lx'].contains(kind)) {
      throw ArgumentError.value(kind, 'kind');
    }
    final priorLx = _installed
        .where((row) => row['id'] == expectedId)
        .firstOrNull;
    var lxOrigin = legacyLxId ?? priorLx?['legacyLxId'];
    final original = source.replaceFirst('\uFEFF', '').trimLeft();
    if (!original.startsWith('// @baka-provider 2')) {
      final converted = await callEntry('', '__pluginPrepareImport', [
        {
          'source': original,
          'kind': kind,
          'id': ?lxOrigin,
          'name': name,
          'locator': srcUrl.isEmpty ? name : srcUrl,
          'installedLx': [
            for (final row in _installed)
              if (row['legacyLxId'] != null)
                {
                  'id': row['legacyLxId'],
                  'name': installedPluginInfo(row['id']!)?.displayName,
                  'enabled': row['enabled'] != 'false',
                  'variables': jsonDecode(row['variables'] ?? '{}'),
                },
          ],
          'variables': jsonDecode(
            priorLx?['variables'] ?? initialVariables ?? '{}',
          ),
          'enabled': priorLx == null
              ? initialEnabled
              : priorLx['enabled'] != 'false',
          'workspacePermit': ?permit,
          'phoneSessionId': ?phoneSessionId,
        },
      ]) as Map;
      _requirePluginPermit(permit);
      lxOrigin ??= converted['originalId'] as String?;
      if (converted['originalId'] != null) legacyLxSource = original;
      source = converted['source'] as String;
    } else {
      // A marked V2 document must always use strict V2 validation, including
      // when the user selected LX. Invalid V2 never falls back to execution.
      source = original;
    }
    final inspected = await callEntry('', '__pluginInspect', [
      {
        'source': source,
        'variables': <String, Object?>{},
        'workspacePermit': ?permit,
        'phoneSessionId': ?phoneSessionId,
      },
    ]);
    final manifest = contract.PluginManifest.fromJson(
      Map<String, Object?>.from(inspected as Map),
    );
    final id = manifest.id;
    if (expectedId != null && id != expectedId)
      throw const FormatException('Plugin update identity mismatch');
    final existing = _installed.where((row) => row['id'] == id).firstOrNull;
    final plugin = <String, String>{
      ...?(existing),
      'id': id,
      'name': name,
      'source': source,
      'srcUrl': srcUrl,
      'kind': manifest.kind.name,
      'enabled': existing?['enabled'] ?? initialEnabled.toString(),
      'variables': existing?['variables'] ?? initialVariables ?? '{}',
      if (lxOrigin != null) 'legacyLxId': lxOrigin,
      if (legacyLxSource != null) 'legacyLxSource': legacyLxSource,
      'error': '',
    }..remove('lazySnapshot');
    return plugin;
  }

  Future<void> setPluginVariables(String id, Map<String, String> values) =>
      _commit([
        for (final p in _installed)
          p['id'] == id ? {...p, 'variables': jsonEncode(values)} : p,
      ]);

  /// IDs include disabled plugins, preserving their place when re-enabled.
  Future<void> reorderPlugins(List<String> ids) async {
    final byId = {for (final p in _installed) p['id']!: p};
    if (ids.length != byId.length ||
        ids.toSet().length != ids.length ||
        ids.any((id) => !byId.containsKey(id))) {
      throw ArgumentError(tr("插件排序列表已变化"));
    }
    if (_mutating || _identityMigrating) throw StateError(tr("插件操作正在进行"));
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
        .where((p) => p.kind == 'provider' && p.capabilities.contains('search'))
        .map((p) => p.id)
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
      catalogRevision.value++;
    }
  }

  Future<void> setPluginEnabled(String id, bool enabled) async {
    final row = _installed.where((row) => row['id'] == id).firstOrNull;
    if (enabled &&
        row?['enabled'] == 'false' &&
        row?['legacyLxSource'] != null) {
      final permit = await _capturePluginPermit();
      final converted = await callEntry('', '__pluginConvertLegacyLx', [
        {
          'source': row!['legacyLxSource'],
          'id': row['legacyLxId'],
          'name': row['name'],
          'variables': jsonDecode(row['variables'] ?? '{}'),
          'enabled': true,
          'workspacePermit': ?permit,
        },
      ]) as Map;
      _requirePluginPermit(permit);
      await importPlugin(
        row['name'] ?? id,
        converted['source'] as String,
        srcUrl: row['srcUrl'] ?? '',
        expectedId: id,
        workspacePermit: permit,
        acquirePermit: false,
      );
    }
    await _commit(
      _installed,
      bindings: enabled
          ? _bindings
          : _bindings
                .where((b) => b.providerId != id && b.resolverId != id)
                .toList(),
      activation: {
        'toggle': {'id': id, 'enabled': enabled},
      },
    );
  }

  Future<void> removePlugin(String id) async {
    await removePlugins([id]);
  }

  /// Commit the selected removals together through the native registry loader.
  Future<void> removePlugins(Iterable<String> ids) async {
    final selected = ids.toSet();
    if (selected.isEmpty) return;
    await _commit(
      _installed.where((p) => !selected.contains(p['id'])).toList(),
      bindings: _bindings
          .where(
            (b) =>
                !selected.contains(b.providerId) &&
                !selected.contains(b.resolverId),
          )
          .toList(),
    );
    for (final id in selected) {
      _pluginMetadata.remove(id);
      _lazySnapshots.remove(id);
    }
  }

  PluginCatalogItem? pluginFor(String id) =>
      pluginCatalog.where((plugin) => plugin.id == id).firstOrNull;

  /// Display metadata for an installed plugin, including disabled plugins.
  /// Runtime routing must keep using [pluginFor], which only sees active hosts.
  PluginCatalogItem? installedPluginInfo(String id) =>
      _installed.any((row) => row['id'] == id)
      ? (pluginFor(id) ?? _pluginMetadata[id])
      : null;

  /// Names are presentation metadata; package IDs remain request owners.
  String pluginDisplayName(String id, {String? fallbackName}) {
    if (id == Track.localProviderId) return tr('本地音乐');
    final manifestName = installedPluginInfo(id)?.displayName;
    if (manifestName != null && manifestName.trim().isNotEmpty) {
      return manifestName;
    }
    final savedName = _installed
        .followedBy(_legacyPlugins)
        .where((plugin) => plugin['id'] == id)
        .firstOrNull?['name'];
    if (savedName != null &&
        savedName.trim().isNotEmpty &&
        savedName.trim() != id) {
      return savedName;
    }
    if (fallbackName != null &&
        fallbackName.trim().isNotEmpty &&
        fallbackName.trim() != id) {
      return fallbackName;
    }
    return tr('音乐插件');
  }

  void _restorePluginMetadata(List<Map<String, String>> plugins) {
    for (final plugin in plugins) {
      if (plugin['lazySnapshot'] case final snapshot?) {
        _lazySnapshots[plugin['id']!] = snapshot;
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
      if (_pluginMetadata[plugin['id']] case final metadata?)
        {
          ...plugin,
          'kind': metadata.kind,
          'metadata': jsonEncode(metadata.toJson()),
          'lazySnapshot': ?_lazySnapshots[plugin['id']],
        }
      else
        {...plugin},
  ];

  List<String> supportedQualitiesFor(Track track) =>
      resolverFor(track.providerId)?.supportedQualities ??
      pluginFor(track.providerId)?.supportedQualities ??
      const [];

  bool canPlayMusicVideo(Track track) =>
      hasMusicVideo(track) &&
      ((resolverFor(track.providerId) ?? pluginFor(track.providerId))
              ?.capabilities
              .contains('media.video') ??
          false);

  bool canGetMusicComments(Track track) =>
      pluginFor(track.providerId)?.capabilities.contains('comments.list') ??
      false;

  Future<MusicCommentPage> getMusicComments(
    Track track,
    String? cursor,
    MusicCommentSort sort, {
    Map<String, dynamic>? replyContext,
    CachePolicy cachePolicy = CachePolicy.preferCache,
    Map<String, dynamic>? workspacePermit,
  }) async {
    final result = await callProviderCapability(
      track.providerId,
      'comments.list',
      {
        'entity': track.toPluginJson(),
        'cursor': cursor,
        'limit': 30,
        'sort': sort.name,
        if (replyContext != null) 'replyContext': replyContext,
      },
      cachePolicy: cachePolicy,
      workspacePermit: workspacePermit,
    ).timeout(const Duration(seconds: 30));
    final json = result as Map;
    return MusicCommentPage(
      (json['items'] as List)
          .map(
            (value) =>
                MusicComment.fromJson(Map<String, dynamic>.from(value as Map)),
          )
          .toList(),
      json['nextCursor'] as String?,
    );
  }

  Future<VideoSource> getMvSource(Track track, {String? quality}) async {
    final result = await callProviderCapability(
      track.providerId,
      'media.video',
      {'entity': track.toPluginJson(), 'quality': quality},
    ).timeout(const Duration(seconds: 30));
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
          'providerId': track.providerId,
          'kind': 'video',
          'args': [track.toPluginJson(), quality],
        },
      ]);
      return VideoSource.fromJson(Map<String, dynamic>.from(result as Map));
    }
    final result = await callEntry(track.providerId, '__mvDownloadSource', [
      track.toPluginJson(),
      quality,
    ]);
    return VideoSource.fromJson(Map<String, dynamic>.from(result as Map));
  }

  Future<VideoSource> discoverVideoQualities(
    Track track,
    VideoSource source,
  ) async {
    final choices = await callEntry(track.providerId, '__mvQualityChoices', [
      track.toPluginJson(),
      source.json,
    ]);
    return VideoSource.fromJson({
      ...source.json,
      'availableVideoQualities': choices,
    });
  }

  Future<String> videoSizeText(Track track, VideoSource source) async {
    final result = await callEntry(track.providerId, '__mvProbeSize', [
      source.json,
    ]);
    final json = result as Map;
    if (json['state'] == 'stream') return tr("流媒体");
    return (json['sizeText'] as String).isEmpty
        ? tr("大小未知")
        : json['sizeText'] as String;
  }

  Future<(Track, List<TrackQualityChoice>)> qualityChoicesFor(
    Track track, {
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    final allowed = supportedQualitiesFor(track);
    final result = await callEntry(track.providerId, '__qualityChoices', [
      track.toPluginJson(),
      allowed,
      resolverFor(track.providerId) != null,
      {'cachePolicy': cachePolicy.name},
    ]).timeout(const Duration(seconds: 15));
    final json = result as Map<String, dynamic>;
    return (
      Track.fromJson(
        Map<String, dynamic>.from(json['track'] as Map),
        providerId: track.providerId,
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
    final installedVersion = await readInstalledAppVersion();
    final address = await Isolate.run(() {
      final address = _BakaFfi.instance.engineNew({});
      try {
        _BakaFfi.instance.call(address, '', '__installedAppVersion', [
          installedVersion,
        ]);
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
    if (sources.isNotEmpty)
      throw ArgumentError('Install manifest packages through importPlugin');
    final installedVersion = await readInstalledAppVersion();
    final address = await Isolate.run(() {
      final address = _BakaFfi.instance.engineNew({});
      try {
        _BakaFfi.instance.call(address, '', '__installedAppVersion', [
          installedVersion,
        ]);
        return address;
      } catch (_) {
        _BakaFfi.instance.engineFree(address);
        rethrow;
      }
    });
    final bridge = RustBridge._(address);
    try {
      await bridge.restorePlugins();
      _instance = bridge;
      return bridge;
    } catch (_) {
      await Isolate.run(() => _BakaFfi.instance.engineFree(address));
      rethrow;
    }
  }

  static List<Map<String, String>> _decodeInstalled(String raw) =>
      (jsonDecode(raw) as List)
          .map(
            (value) => Map<String, String>.fromEntries(
              (value as Map).entries.map(
                (entry) => MapEntry(
                  entry.key as String,
                  entry.value is Map || entry.value is List
                      ? jsonEncode(entry.value)
                      : entry.value.toString(),
                ),
              ),
            ),
          )
          .toList();

  List<Map<String, String>> _adoptRegistry(String raw) {
    final result = jsonDecode(raw) as Map;
    final plugins = _decodeInstalled(jsonEncode(result['plugins']));
    final bindings = (result['bindings'] as List)
        .map(
          (value) => contract.ResolverBinding.fromJson(
            Map<String, Object?>.from(value as Map),
          ),
        )
        .toList();
    _restorePluginMetadata(plugins);
    _adoptCatalog(jsonEncode(result['catalog']));
    _bindings = List.unmodifiable(bindings);
    return plugins;
  }

  void _adoptCatalog(String raw) {
    final values = jsonDecode(raw) as List;
    for (final value in values.whereType<Map>()) {
      if (value['_lazySnapshot'] is String)
        _lazySnapshots[value['id'] as String] =
            value['_lazySnapshot'] as String;
    }
    pluginCatalog = values
        .map(
          (value) => PluginCatalogItem.fromJson(
            Map<String, dynamic>.from(value as Map),
          ),
        )
        .toList();
    for (final item in pluginCatalog) {
      _pluginMetadata[item.id] = item;
    }
    platforms = pluginCatalog
        .where(
          (item) =>
              item.kind == 'provider' && item.capabilities.contains('search'),
        )
        .map((item) => item.id)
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

  /// Direct cursor search. The caller owns pagination scope and continuation.
  Future<(List<Track>, String?)> search(
    String providerId,
    String query,
    String? cursor, {
    Map<String, dynamic>? workspacePermit,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    final value = await callProviderCapability(
      providerId,
      'search',
      {'query': query, 'kind': 'music', 'cursor': cursor, 'limit': 30},
      workspacePermit: workspacePermit,
      cachePolicy: cachePolicy,
    );
    final result = Map<String, dynamic>.from(value as Map);
    return (
      (result['items'] as List)
          .map(
            (item) => Track.fromJson(
              Map<String, dynamic>.from(item as Map),
              providerId: providerId,
            ),
          )
          .toList(),
      result['nextCursor'] as String?,
    );
  }

  Future<Track> getMusicInfo(
    Track track, {
    int? playbackToken,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    if (track.isLocal) return track;
    final plugin = pluginFor(track.providerId);
    if (plugin == null || !plugin.capabilities.contains('entities.get')) {
      return track;
    }
    try {
      final info = await callEntry(
        plugin.id,
        playbackToken == null ? '__musicInfo' : '__playbackMusicInfo',
        playbackToken == null
            ? [
                track.toPluginJson(),
                {'cachePolicy': cachePolicy.name},
              ]
            : [
                {
                  'token': playbackToken,
                  'track': track.toPluginJson(),
                  'cachePolicy': cachePolicy.name,
                },
              ],
      );
      if (info is Map<String, dynamic>) {
        return Track.fromJson(info, providerId: track.providerId);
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
        'track': {
          'providerId': track.providerId,
          'kind': 'music',
          'id': track.id,
        },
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
    'providerId': track.providerId,
    'track': track.toPluginJson(),
    'preferred': preferred,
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
    final result = await callProviderCapability(
      track.providerId,
      'media.resolve',
      {'entity': track.toPluginJson(), 'quality': quality},
      workspacePermit: permit,
    );
    final raw = jsonEncode(result);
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
      'plugin returned no url (provider: ${track.providerId}, quality: $quality)',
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
    final result = await callEntry('', '__downloadSource', [
      {
        'taskLease': taskLease,
        'providerId': track.providerId,
        'kind': 'audio',
        'args': [track.toPluginJson(), quality],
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
      'providerId': track.providerId,
      'kind': 'music',
      'id': track.id,
    })['source'];
    if (source is Map) {
      return Track.fromSnapshot(Map<String, dynamic>.from(source));
    }
    return track;
  }

  /// Serialize the repaired native model without reparsing or plugin execution.
  Future<String> exportEmbeddedLyrics(
    LyricText lyric,
    Map<String, Object> options,
  ) async {
    final lines = lyric.nativeLines;
    if (lines == null) {
      if (lyric.downloadLrc == '' ||
          (lyric.rawLrc.isEmpty &&
              (lyric.translation?.isEmpty ?? true) &&
              (lyric.romanization?.isEmpty ?? true) &&
              (lyric.parsedLines?.isEmpty ?? true))) {
        return '';
      }
      throw StateError('missing_native_lyric_export_model');
    }
    return await callEntry('', '__exportEmbeddedLyrics', [
      {'lines': lines, 'raw': lyric.rawLrc, 'options': options},
    ]) as String;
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
        'providerId': track.providerId,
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
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    // Read afresh: sidecars can change without a media rescan or queue mutation.
    if (track.isLocal) return _getLocalLyric(track);
    final contextRevision = _pluginContextRevision;
    final permit = await _capturePluginPermit();
    _requirePluginPermit(permit);
    _requirePluginContext(contextRevision);
    if (useAssociatedSource) track = _associatedLyricTrack(track);
    final engine = _engineAddress;
    final platform = track.providerId;
    final trackJson = track.toPluginJson();
    final result = await _fetchLyric(
      engine,
      platform,
      trackJson,
      permit,
      playbackToken,
      cachePolicy.name,
    );
    _requirePluginPermit(permit);
    _requirePluginContext(contextRevision);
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
    String cachePolicy,
  ) {
    return Isolate.run(() {
      final raw = _BakaFfi.instance.call(
        engine,
        platform,
        playbackToken == null ? '__lyric' : '__playbackLyric',
        playbackToken == null
            ? [
                trackJson,
                {'cachePolicy': cachePolicy},
              ]
            : [
                {
                  'token': playbackToken,
                  'track': trackJson,
                  'cachePolicy': cachePolicy,
                },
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
        nativeLines: (json['parsedLines'] as List?)
            ?.map((line) => Map<String, dynamic>.from(line as Map))
            .toList(growable: false),
        systemLrc: json['systemLrc'] as String?,
        lyriconLines: (json['lyriconLines'] as List?)
            ?.map((line) => Map<String, dynamic>.from(line as Map))
            .toList(growable: false),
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
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) {
    if (_mutating || _identityMigrating)
      throw StateError('provider_context_changed');
    final provider = pluginFor(platform);
    final resolver = resolverFor(platform);
    final boundMedia =
        capability.startsWith('media.') &&
        capability != 'media.prepare' &&
        (resolver?.capabilities.contains(capability) ?? false);
    if (provider == null ||
        (!provider.capabilities.contains(capability) && !boundMedia))
      throw UnsupportedError('Provider does not declare $capability');
    if (_cachedReadCapabilities.contains(capability)) {
      return callEntry(platform, '__remoteRead', [
        {
          'entry': capability,
          'args': [request],
          'cachePolicy': cachePolicy.name,
        },
      ], workspacePermit: workspacePermit);
    }
    return callEntry(platform, capability, [
      request,
    ], workspacePermit: workspacePermit);
  }

  static const _cachedReadCapabilities = {
    'search',
    'entities.get',
    'collections.members',
    'discovery.daily',
    'discovery.playlistTags',
    'discovery.playlists',
    'discovery.charts',
    'discovery.hotSearch',
    'comments.list',
  };

  void _requirePluginContext(int revision) {
    if (revision != _pluginContextRevision) {
      throw StateError('provider_context_changed');
    }
  }

  /// Application operations and canonical capability envelopes share transport.
  Future<Object?> callEntry(
    String platform,
    String entry,
    List<Object?> args, {
    Map<String, dynamic>? workspacePermit,
  }) async {
    final contextRevision = _pluginContextRevision;
    final permit = platform.isEmpty || entry == '__musicIdentity'
        ? null
        : workspacePermit == null
        ? await _capturePluginPermit()
        : Map<String, dynamic>.unmodifiable(workspacePermit);
    _requirePluginPermit(permit);
    if (platform.isNotEmpty) _requirePluginContext(contextRevision);
    if (platform.isNotEmpty &&
        pluginFor(platform) == null &&
        !const {'__musicShare', '__musicIdentity'}.contains(entry))
      throw StateError('provider_unavailable:$platform');
    final route = platform;
    final result = await _pluginResult(
      _engineAddress,
      route,
      entry,
      args,
      permit,
    );
    _requirePluginPermit(permit);
    if (platform.isNotEmpty) _requirePluginContext(contextRevision);
    if (const {'auth.login', 'auth.callback', 'auth.logout'}.contains(entry)) {
      final state = result is Map ? result : const <String, Object?>{};
      final accepted =
          result == true ||
          state['ok'] == true ||
          state['success'] == true ||
          (entry == 'auth.logout'
              ? result == null || state['authenticated'] == false
              : state['authenticated'] == true);
      if (accepted &&
          state['error'] == null &&
          state['ok'] != false &&
          state['success'] != false) {
        _pluginContextRevision++;
        catalogRevision.value++;
      }
    }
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
    // Fetch a bounded batch before registering anything. Registry activation and
    // persistence must stay serial, including relative subscription children.
    Stream<List<(String, _PluginDownload)>> downloads(
      List<String> urls,
    ) async* {
      const concurrency = 3;
      for (var start = 0; start < urls.length; start += concurrency) {
        final batch = urls.skip(start).take(concurrency);
        yield await Future.wait(
          batch.map((url) async {
            try {
              _requirePluginPermit(permit);
              final uri = Uri.parse(url);
              if (!['http', 'https'].contains(uri.scheme)) {
                throw FormatException(tr("请输入 HTTP(S) 插件地址"));
              }
              return (
                url,
                await _downloadPlugin(_engineAddress, url, '', permit),
              );
            } catch (error) {
              return (url, _PluginDownload(error: '$url：$error'));
            }
          }),
        );
      }
    }

    await for (final batch in downloads(requested)) {
      for (final (url, download) in batch) {
        try {
          _requirePluginPermit(permit);
          final uri = Uri.parse(url);
          if (download.error != null) {
            throw RustBridgeException(download.error!);
          }
          final source = download.payload!['source']!;
          // Keep the original task permit across relative subscription children
          // and script registration. Re-entry cannot refresh this old job.
          final subscription = pluginSubscriptionEntries(source);
          if (subscription != null) {
            for (final item in subscription) {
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
                Uri.parse(childUrl).pathSegments.lastOrNull ?? 'plugin',
                script.payload!['source']!,
                srcUrl: childUrl,
                kind: kind,
                expectedId: _installed
                    .where((row) => row['srcUrl'] == childUrl)
                    .firstOrNull?['id'],
                workspacePermit: permit,
                acquirePermit: false,
              );
              restored.add(childUrl);
            }
            continue;
          }
          await importPlugin(
            uri.pathSegments.isEmpty ? 'plugin.js' : uri.pathSegments.last,
            source,
            srcUrl: url,
            kind: kind,
            expectedId: _installed
                .where((row) => row['srcUrl'] == url)
                .firstOrNull?['id'],
            workspacePermit: permit,
            acquirePermit: false,
          );
          restored.add(url);
        } catch (e) {
          failures.add('$url：$e');
        }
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
        payload: {'providerId': platform, 'srcUrl': srcUrl, 'source': source},
      );
    } catch (error) {
      return _PluginDownload(error: '$srcUrl：$error');
    }
  }
}

/// 首次启动不捆绑音源；用户插件通过持久化注册表加载。
Future<Map<String, String>> loadScriptSources() async => {};

class RustBridgeException implements Exception {
  RustBridgeException(this.message);
  final String message;

  @override
  String toString() => 'RustBridgeException: $message';
}

/// 歌词原始文本（插件契约形状）。
class LyricText {
  const LyricText({
    required this.rawLrc,
    this.translation,
    this.romanization,
    this.parsedLines,
    this.downloadLrc,
    this.nativeLines,
    this.systemLrc,
    this.lyriconLines,
  });

  /// Rust-decoded, repaired and serialized enhanced LRC for sidecar and tags.
  /// Null means the native library predates the download serialization contract.
  final String? downloadLrc;

  /// Lossless Rust wire model retained for configurable native serialization.
  final List<Map<String, dynamic>>? nativeLines;

  /// Plain original-line LRC serialized from the repaired native model.
  final String? systemLrc;

  /// Ready-to-send Lyricon lines; Rust owns time and vocal-role conversion.
  final List<Map<String, dynamic>>? lyriconLines;
  final String? romanization;
  final List<LyricLine>? parsedLines;
  final String rawLrc;
  final String? translation;
}

class PluginCatalogItem {
  PluginCatalogItem._(this.contractManifest, this.srcUrl);
  final contract.PluginManifest contractManifest;
  final String srcUrl;
  String get id => contractManifest.id;
  String get displayName => contractManifest.name;
  String get kind => contractManifest.kind.name;
  int get apiVersion => 2;
  String get author => contractManifest.author;
  String get version => contractManifest.version;

  /// LX display versions need not satisfy the V2 runtime's semantic version rule.
  String get displayVersion {
    final conversion = manifest['conversion'];
    if (conversion is Map && conversion['format'] == 'lx-to-v2') {
      final original = conversion['originalVersion'];
      if (original is String && original.trim().isNotEmpty) {
        return original.trim();
      }
    }
    return version;
  }

  String? get sourceId => contractManifest.sourceId;
  List<String> get sources => contractManifest.sources;
  List<String> get capabilities => contractManifest.capabilities;
  bool get supportsResolverBinding =>
      kind == 'provider' &&
      supportsPublicResolverBinding(
        providerId: id,
        sourceId: sourceId,
        capabilities: capabilities,
      );
  Map<String, dynamic> get manifest =>
      Map<String, dynamic>.from(contractManifest.toJson());
  String get description => manifest['description'] is String
      ? manifest['description'] as String
      : '';
  Map<String, List<String>> get hints =>
      (manifest['hints'] is Map ? manifest['hints'] as Map : const {}).map(
        (key, value) => MapEntry(
          key as String,
          (value is List
                  ? value.whereType<String>()
                  : [if (value is String) value])
              .map((hint) => hint.trim())
              .where((hint) => hint.isNotEmpty)
              .toSet()
              .toList(),
        ),
      );
  List<String> get supportedQualities =>
      (manifest['supportedQualities'] is List
              ? manifest['supportedQualities'] as List
              : const [])
          .whereType<String>()
          .toList();
  List<String> get supportedSearchTypes =>
      (manifest['supportedSearchType'] is List
              ? manifest['supportedSearchType'] as List
              : const [])
          .whereType<String>()
          .toList();
  bool get searchTypesDeclared => manifest['supportedSearchType'] is List;
  List<Map<String, dynamic>> get userVariables =>
      (manifest['userVariables'] is List
              ? manifest['userVariables'] as List
              : const [])
          .whereType<Map>()
          .map((value) => Map<String, dynamic>.from(value))
          .toList();
  factory PluginCatalogItem.fromJson(Map<String, dynamic> json) {
    final manifest = contract.PluginManifest.fromJson(
      Map<String, Object?>.from(json['manifest'] as Map),
    );
    if (json['id'] != manifest.id || json['kind'] != manifest.kind.name)
      throw const FormatException('Plugin catalog identity mismatch');
    return PluginCatalogItem._(manifest, json['srcUrl'] as String? ?? '');
  }
  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'displayName': displayName,
    'manifest': manifest,
    'apiVersion': 2,
    'capabilities': capabilities,
    'srcUrl': srcUrl,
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
