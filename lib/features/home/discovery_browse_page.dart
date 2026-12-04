import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../rust/bridge.dart';
import '../../plugins/plugin_display_name.dart';
import '../../services/plugin_discovery.dart';
import '../../services/workspace_application.dart';
import '../../services/workspace_page_requests.dart';
import '../../ui/adaptive/adaptive_page_route.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../widgets/floating_player.dart';
import '../../widgets/baka_category_tab.dart';
import '../collections/collection_page.dart';
import 'discovery_widgets.dart';

class DiscoveryBrowsePage extends StatefulWidget {
  const DiscoveryBrowsePage({
    super.key,
    required this.providerId,
    this.charts = false,
    this.session,
    this.initialItems = const [],
    this.initialGroups = const [],
    this.isEnd = false,
    this.onSessionChanged,
  });
  final String providerId;
  final bool charts, isEnd;
  final RecommendationSession? session;
  final ValueChanged<RecommendationSession>? onSessionChanged;
  final List<MusicEntity> initialItems;
  final List<DiscoveryGroup> initialGroups;

  @override
  State<DiscoveryBrowsePage> createState() => _DiscoveryBrowsePageState();
}

class _DiscoveryBrowsePageState extends State<DiscoveryBrowsePage> {
  final _bridge = RustBridge.instance;
  final _scroll = ScrollController();

  void _maybeLoadMore() {
    if (!mounted || !_scroll.hasClients || _busy || _end || _error != null) {
      return;
    }
    if (_scroll.position.extentAfter < 240) {
      unawaited(_load());
    }
  }

  void _checkViewport() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadMore());
  late final _discovery = PluginDiscovery(_bridge);
  late final WorkspacePageRequests _requests;
  late List<MusicEntity> _items;
  late List<DiscoveryGroup> _groups;
  RecommendationSession? _session;
  int _generation = 0;
  String? _cursor;
  final _visitedCursors = <String>{};
  int? _group;
  bool _busy = false, _end = false, _retryReset = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
    _session = widget.session;
    _items = List.of(widget.initialItems);
    _groups = List.of(widget.initialGroups);
    _end = widget.isEnd;
    _requests = WorkspacePageRequests(
      bridge: _bridge,
      runtime: WorkspaceApplication.current?.runtime,
      onChanged: (active) {
        _generation++;
        _session = null;
        if (!mounted) return;
        setState(() => _busy = false);
        if (active) unawaited(_load(reset: true));
      },
    );
    _bridge.catalogRevision.addListener(_catalogChanged);
    // Preview cards are display data, not a pagination session. Start this
    // route with its own cursor rather than guessing a continuation from count.
    unawaited(_load(reset: true));
  }

  @override
  void dispose() {
    _generation++;
    _scroll.dispose();
    _bridge.catalogRevision.removeListener(_catalogChanged);
    _requests.dispose();
    super.dispose();
  }

  void _catalogChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load({
    bool reset = false,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    if (_busy && !reset) return;
    final request = _requests.capture();
    if (request == null) return;
    final generation = ++_generation;
    final cursor = reset ? null : _cursor;
    setState(() {
      _busy = true;
      _error = null;
      _retryReset = reset;
    });
    try {
      final permit = await request.permit();
      if (!mounted || !request.current || generation != _generation) return;
      if (!_bridge.platforms.contains(widget.providerId)) {
        setState(() {
          _items = [];
          _groups = [];
        });
        throw StateError('discovery_platform_unavailable');
      }
      if (widget.charts) {
        final page = await _discovery
            .chartPage(
              widget.providerId,
              cursor,
              workspacePermit: permit,
              cachePolicy: cachePolicy,
            )
            .timeout(const Duration(seconds: 25));
        if (!mounted || !request.current || generation != _generation) return;
        setState(() {
          final existing = reset
              ? <Map<String, dynamic>>[]
              : [for (final group in _groups) ...group.items];
          final seen = existing.map((item) => item['id']).toSet();
          _groups = _discovery.groupCharts([
            ...existing,
            for (final item in page.items)
              if (seen.add(item['id'])) item,
          ]);
          if (reset) _visitedCursors.clear();
          if (cursor != null) _visitedCursors.add(cursor);
          _cursor = page.nextCursor;
          _end =
              page.isEnd ||
              page.items.isEmpty ||
              (!reset && seen.length == existing.length) ||
              (_cursor != null && _visitedCursors.contains(_cursor));
          if (reset) _group = null;
        });
      } else {
        final session =
            (reset ? null : _session) ??
            await _discovery.recommendationTags(
              widget.providerId,
              workspacePermit: permit,
              cachePolicy: cachePolicy,
            );
        if (!mounted || !request.current || generation != _generation) return;
        final result = await _discovery
            .recommendationPage(
              widget.providerId,
              session.selected,
              cursor,
              workspacePermit: permit,
              cachePolicy: cachePolicy,
            )
            .timeout(const Duration(seconds: 25));
        if (!mounted || !request.current || generation != _generation) return;
        setState(() {
          _session = session;
          widget.onSessionChanged?.call(session);
          final previous = reset ? <MusicEntity>[] : _items;
          final seen = previous.map((item) => item.id).toSet();
          _items = [
            ...previous,
            for (final raw in result.items)
              if (seen.add(raw['id']))
                MusicEntity(
                  providerId: widget.providerId,
                  kind: SearchKind.sheet,
                  raw: raw,
                ),
          ];
          _end =
              result.isEnd ||
              result.items.isEmpty ||
              (!reset && _items.length == previous.length);
          if (reset) _visitedCursors.clear();
          if (cursor != null) _visitedCursors.add(cursor);
          _cursor = result.nextCursor;
          _end = _end || (_cursor != null && _visitedCursors.contains(_cursor));
        });
      }
    } catch (_) {
      if (mounted && request.current && generation == _generation) {
        setState(() => _error = tr('暂时没能加载，请重试'));
      }
    } finally {
      if (mounted && request.current && generation == _generation) {
        setState(() => _busy = false);
        _checkViewport();
      }
    }
  }

  void _selectTag(Map<String, dynamic> tag) {
    if (!_requests.active || _session?.selected['id'] == tag['id']) return;
    setState(() {
      _session!.selected = tag;
      widget.onSessionChanged?.call(_session!);
      _items = [];
      _cursor = null;
      _end = false;
    });
    unawaited(_load(reset: true));
  }

  Future<void> _chooseTag() async {
    final request = _requests.capture(needsPlugin: false);
    if (_session == null || request == null) return;
    final tag = await chooseDiscoveryTag(context, _session!);
    if (mounted && request.current && tag != null) _selectTag(tag);
  }

  void _open(MusicEntity entity) => Navigator.of(context).push(
    AdaptivePageRoute<void>(builder: (_) => CollectionPage(entity: entity)),
  );

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final colors = MiuixTheme.of(context).colors;
    return ThemeWallpaper(
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: WallpaperScope.activeOf(context)
              ? Colors.transparent
              : colors.surface,
          appBar: AppBar(
            title: Text(tr(widget.charts ? '全部榜单' : '推荐歌单')),
            scrolledUnderElevation: WallpaperScope.activeOf(context) ? 0 : null,
            flexibleSpace: const WallpaperHeaderBlur(child: SizedBox.expand()),
            backgroundColor: WallpaperScope.surface(
              context,
              colors.surface,
              header: true,
            ),
          ),
          body: Stack(
            children: [
              RefreshIndicator(
                onRefresh: () =>
                    _load(reset: true, cachePolicy: CachePolicy.refresh),
                child: CustomScrollView(
                  key: const PageStorageKey('discovery-browser'),
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(22, 8, 22, 16),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              pluginDisplayName(widget.providerId),
                              key: const ValueKey('discovery-platform-label'),
                              style: TextStyle(
                                color: colors.onSurfaceVariantSummary,
                              ),
                            ),
                            const SizedBox(height: 12),
                            if (!widget.charts && _session != null)
                              DiscoveryTags(
                                session: _session!,
                                onSelected: _selectTag,
                                onChoose: _chooseTag,
                              ),
                            if (widget.charts && _groups.length > 1)
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    for (final index in [
                                      null,
                                      ...List.generate(
                                        _groups.length,
                                        (index) => index,
                                      ),
                                    ])
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          right: 8,
                                        ),
                                        child: BakaCategoryTab(
                                          label: Text(
                                            index == null
                                                ? tr('全部榜单')
                                                : _groups[index].title.isEmpty
                                                ? tr('其他榜单')
                                                : _groups[index].title,
                                          ),
                                          selected: _group == index,
                                          onSelected: (_) =>
                                              setState(() => _group = index),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            if (_busy)
                              const Padding(
                                padding: EdgeInsets.only(top: 12),
                                child: LinearProgressIndicator(minHeight: 2),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (widget.charts) ...[
                      for (final index in List.generate(
                        _groups.length,
                        (index) => index,
                      ))
                        if (_group == null || _group == index) ...[
                          if (_groups[index].title.isNotEmpty)
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(
                                22,
                                12,
                                22,
                                12,
                              ),
                              sliver: SliverToBoxAdapter(
                                child: Text(
                                  _groups[index].title,
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 22),
                            sliver: SliverList.builder(
                              itemCount: _groups[index].items.length,
                              itemBuilder: (context, itemIndex) {
                                final entity = MusicEntity(
                                  providerId: widget.providerId,
                                  kind: SearchKind.sheet,
                                  raw: {
                                    ..._groups[index].items[itemIndex],
                                    '_discoveryTopList': true,
                                  },
                                );
                                return DiscoveryChartTile(
                                  entity: entity,
                                  index: itemIndex,
                                  onTap: () => _open(entity),
                                );
                              },
                            ),
                          ),
                        ],
                    ] else
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        sliver: SliverLayoutBuilder(
                          builder: (context, bounds) {
                            final columns = bounds.crossAxisExtent < 600
                                ? 3
                                : (bounds.crossAxisExtent / 150).floor().clamp(
                                    3,
                                    6,
                                  );
                            final size =
                                (bounds.crossAxisExtent - (columns - 1) * 14) /
                                columns;
                            return SliverGrid.builder(
                              itemCount: _items.length,
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: columns,
                                    crossAxisSpacing: 14,
                                    mainAxisSpacing: 20,
                                    mainAxisExtent:
                                        size +
                                        12 +
                                        MediaQuery.textScalerOf(context)
                                            .scale(40),
                                  ),
                              itemBuilder: (context, index) =>
                                  DiscoverySheetCard(
                                    entity: _items[index],
                                    size: size,
                                    onTap: () => _open(_items[index]),
                                  ),
                            );
                          },
                        ),
                      ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(22, 16, 22, 100),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          children: [
                            if (_error != null) ...[
                              Text(_error!, textAlign: TextAlign.center),
                              TextButton(
                                onPressed: () => _load(
                                  reset: _retryReset,
                                  cachePolicy: CachePolicy.refresh,
                                ),
                                child: Text(tr('重试')),
                              ),
                            ] else if (!_busy &&
                                (widget.charts
                                    ? _groups.isEmpty
                                    : _items.isEmpty))
                              Text(tr('这里暂时没有内容，换个分类试试'))
                            else if (_busy)
                              const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox.square(
                                  dimension: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              )
                            else if (!_end)
                              const SizedBox(height: 48)
                            else if (_end &&
                                (widget.charts
                                    ? _groups.isNotEmpty
                                    : _items.isNotEmpty))
                              Text(
                                tr('已加载全部'),
                                style: TextStyle(
                                  color: colors.onSurfaceVariantSummary,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Positioned.fill(child: FloatingPlayer()),
            ],
          ),
        ),
      ),
    );
  }
}
