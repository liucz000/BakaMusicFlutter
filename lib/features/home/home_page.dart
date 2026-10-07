import 'home_intro_section.dart';

import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:baka_music/l10n/app_locale.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../widgets/baka_menu.dart';

import '../../rust/bridge.dart';
import '../../services/plugin_discovery.dart';
import '../../services/workspace_application.dart';
import '../../services/workspace_page_requests.dart';
import '../../ui/adaptive/adaptive_layout.dart';
import '../../widgets/track_artwork.dart';
import '../collections/collection_page.dart';
import '../plugins/plugins_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.padding});
  final EdgeInsets padding;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _sheetScroll = ScrollController();
  double? _cardExtent;
  int _carouselRevision = 0;
  final _bridge = RustBridge.instance;
  late final _discovery = PluginDiscovery(_bridge);
  String _platform = '';
  List<MusicEntity> _sheets = [], _charts = [];
  String? _sheetError, _chartError;
  bool _loading = false;
  int _generation = 0;
  bool _restored = false;
  String? _preferredPluginId;
  late final WorkspacePageRequests _requests;
  @override
  void initState() {
    super.initState();
    _requests = WorkspacePageRequests(
      bridge: _bridge,
      runtime: WorkspaceApplication.current?.runtime,
      onChanged: _workspaceChanged,
    );
    _bridge.catalogRevision.addListener(_pluginsChanged);
    unawaited(_restorePlatform());
  }

  @override
  void dispose() {
    _generation++;
    _requests.dispose();
    _sheetScroll.dispose();
    _bridge.catalogRevision.removeListener(_pluginsChanged);
    super.dispose();
  }

  void _workspaceChanged(bool active) {
    _generation++;
    if (!mounted) return;
    setState(() => _loading = false);
    if (active) {
      if (_restored) {
        _pluginsChanged();
      } else {
        unawaited(_restorePlatform());
      }
    }
  }

  void _pluginsChanged({WorkspacePageRequest? request}) {
    if (!_restored || !_requests.active) return;
    final preferred = _bridge.pluginFor(_preferredPluginId ?? '')?.platform;
    if (preferred != null && _bridge.platforms.contains(preferred)) {
      _platform = preferred;
    }
    if (!_bridge.platforms.contains(_platform)) {
      _platform =
          _bridge.platforms
              .where(
                (p) =>
                    _discovery.supports(p, 'getRecommendSheetsByTag') ||
                    _discovery.supports(p, 'getTopLists'),
              )
              .firstOrNull ??
          _bridge.platforms.firstOrNull ??
          '';
    }
    unawaited(_load(request: request));
  }

  Future<void> _restorePlatform() async {
    final request = _requests.capture();
    if (request == null) return;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || !request.current) return;
    _preferredPluginId = prefs.getString('home.platform.v1');
    _restored = true;
    _pluginsChanged(request: request);
  }

  Future<void> _selectPlatform(String platform) async {
    final request = _requests.capture();
    if (request == null) return;
    _platform = platform;
    final id = _bridge.pluginFor(platform)?.id;
    _preferredPluginId = id;
    unawaited(_load(request: request));
    final prefs = await SharedPreferences.getInstance();
    if (request.current && id != null) {
      await prefs.setString('home.platform.v1', id);
    }
  }

  Future<void> _load({WorkspacePageRequest? request}) async {
    request ??= _requests.capture();
    if (request == null || !request.current) return;
    final operation = request;
    final gen = ++_generation;
    final platform = _platform;
    setState(() {
      _loading = platform.isNotEmpty;
      _sheets = [];
      _charts = [];
      _sheetError = null;
      _chartError = null;
    });
    if (platform.isEmpty) return;
    Future<void> section(bool charts) async {
      try {
        final permit = await operation.permit();
        if (!mounted || !operation.current || gen != _generation) return;
        final result =
            await (charts
                    ? _discovery.charts(platform, workspacePermit: permit)
                    : _discovery.recommendations(
                        platform,
                        workspacePermit: permit,
                      ))
                .timeout(const Duration(seconds: 25));
        if (mounted && operation.current && gen == _generation) {
          setState(() {
            if (charts) {
              _charts = result;
            } else {
              _sheets = result;
            }
          });
        }
      } catch (e) {
        if (mounted && operation.current && gen == _generation) {
          setState(() {
            if (charts) {
              _chartError = '$e';
            } else {
              _sheetError = '$e';
            }
          });
        }
      }
    }

    await Future.wait([section(false), section(true)]);
    if (mounted && operation.current && gen == _generation) {
      setState(() => _loading = false);
    }
  }

  void _open(MusicEntity entity) => Navigator.of(context).push(
    AdaptivePageRoute<void>(builder: (_) => CollectionPage(entity: entity)),
  );
  Widget _heading(
    String title,
    String subtitle, {
    bool compact = false,
    Widget? trailing,
  }) => Padding(
    padding: EdgeInsets.fromLTRB(0, compact ? 12 : 26, 0, compact ? 8 : 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: compact ? 20 : 23,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.5,
                ),
              ),
            ),
            ?trailing,
          ],
        ),
        if (!compact) ...[
          const SizedBox(height: 5),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    ),
  );

  Widget _platformMenu() => BakaMenu<String>(
    tooltip: tr('切换推荐平台'),
    selected: _platform,
    enabled: _restored,
    onSelected: _selectPlatform,
    items: [for (final p in _bridge.platforms) BakaMenuItem(p, p)],
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 112),
              child: Text(
                _platform,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: MiuixTheme.of(context).colors.primary,
                ),
              ),
            ),
            const Icon(Icons.expand_more, size: 16),
          ],
        ),
      ),
    ),
  );

  void _resizeCarousel(double extent) {
    final previous = _cardExtent;
    if (previous == extent) return;
    _cardExtent = extent;
    final revision = ++_carouselRevision;
    if (previous == null || !_sheetScroll.hasClients) return;
    final anchor = _sheetScroll.offset / previous;
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          revision != _carouselRevision ||
          generation != _generation ||
          !_sheetScroll.hasClients) {
        return;
      }
      _sheetScroll.jumpTo(
        (anchor * extent).clamp(0.0, _sheetScroll.position.maxScrollExtent),
      );
    });
  }

  Widget _empty(String? error, String method) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          error != null
              ? tr("加载暂未完成，请重试")
              : _loading
              ? tr("正在寻找好音乐…")
              : _discovery.supports(_platform, method)
              ? tr("这个平台暂时没有内容")
              : tr("这个插件尚未开放此栏目"),
        ),
        if (error != null)
          TextButton(onPressed: _load, child: Text(tr("重新加载"))),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return LayoutBuilder(
      builder: (context, bounds) => _content(
        context,
        compact:
            AdaptiveLayout.of(context).compactHeight || bounds.maxHeight < 480,
      ),
    );
  }

  Widget _content(BuildContext context, {required bool compact}) {
    final colors = MiuixTheme.of(context).colors;
    final artworkSize = compact ? 112.0 : 164.0;
    final titleGap = compact ? 8.0 : 10.0;
    _resizeCarousel(artworkSize + 14);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const PageStorageKey('discovery-home'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: widget.padding + const EdgeInsets.fromLTRB(22, 8, 22, 28),
        children: [
          if (!compact)
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr("为今天，找到一段旋律。"),
                    style: TextStyle(
                      color: colors.onSurfaceVariantSummary,
                      fontSize: 14,
                    ),
                  ),
                ),
                if (_bridge.platforms.isNotEmpty) _platformMenu(),
              ],
            ),
          if (_platform.isEmpty) ...[
            SizedBox(height: compact ? 12 : 40),
            HomeIntroSection(
              icon: Icons.explore_outlined,
              title: tr('音乐世界，从这里开始'),
              summary: tr('安装音乐插件，发现推荐歌单与各平台排行榜。'),
              action: MiuixButton(
                onPressed: () => Navigator.of(context).push(
                  AdaptivePageRoute<void>(builder: (_) => const PluginsPage()),
                ),
                child: Text(tr('管理音乐插件')),
              ),
            ),
          ] else ...[
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            _heading(
              tr('精选歌单'),
              tr('换一种心情，听见新的喜欢'),
              compact: compact,
              trailing: compact ? _platformMenu() : null,
            ),
            if (_sheets.isEmpty)
              _empty(_sheetError, 'getRecommendSheetsByTag')
            else
              _RetainedShelf(
                key: const ValueKey('home-recommendation-shelf'),
                height:
                    artworkSize +
                    titleGap +
                    MediaQuery.textScalerOf(context).scale(compact ? 40 : 56),
                child: ListView.separated(
                  key: const PageStorageKey('home-recommendations'),
                  controller: _sheetScroll,
                  scrollDirection: Axis.horizontal,
                  itemCount: _sheets.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: (_, i) {
                    final item = _sheets[i];
                    return SizedBox(
                      width: artworkSize,
                      child: GestureDetector(
                        onTap: () => _open(item),
                        child: Semantics(
                          button: true,
                          label: item.title,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              TrackArtwork(
                                url: item.artwork,
                                size: artworkSize,
                                radius: compact ? 16 : 22,
                              ),
                              SizedBox(height: titleGap),
                              Text(
                                item.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                  height: 1.3,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            _heading(tr('此刻热榜'), tr('正在被反复播放的好音乐'), compact: compact),
            if (_charts.isEmpty)
              _empty(_chartError, 'getTopLists')
            else
              ...List.generate(_charts.length, (i) {
                final item = _charts[i];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Material(
                    color: WallpaperScope.surface(
                      context,
                      colors.surfaceContainer,
                    ),
                    borderRadius: BorderRadius.circular(22),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _open(item),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            TrackArtwork(
                              url: item.artwork,
                              size: compact ? 48 : 64,
                              radius: compact ? 12 : 14,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    item.description.isEmpty
                                        ? _platform
                                        : item.description,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: colors.onSurfaceVariantSummary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: colors.onSurfaceVariantSummary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }),
          ],
        ],
      ),
    );
  }
}

/// Retain just the carousel's lazy viewport when it scrolls out of the feed.
/// Its controller can then translate card-relative offsets during rotation,
/// even while the user is reading a chart further down the page.
class _RetainedShelf extends StatefulWidget {
  const _RetainedShelf({super.key, required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  State<_RetainedShelf> createState() => _RetainedShelfState();
}

class _RetainedShelfState extends State<_RetainedShelf>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return SizedBox(height: widget.height, child: widget.child);
  }
}
