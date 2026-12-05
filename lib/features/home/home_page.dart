import 'home_intro_section.dart';
import 'discovery_browse_page.dart';
import 'discovery_widgets.dart';

import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/l10n/app_locale.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../widgets/baka_menu.dart';
import '../../widgets/baka_pull_to_refresh.dart';

import '../../rust/bridge.dart';
import '../../plugins/plugin_display_name.dart';
import '../../services/plugin_discovery.dart';
import '../../services/provider_selection_preferences.dart';
import '../../services/workspace_application.dart';
import '../../services/workspace_page_requests.dart';
import '../../ui/adaptive/adaptive_layout.dart';
import '../collections/collection_page.dart';
import '../plugins/plugins_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.padding});
  final EdgeInsets padding;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final _sheetScroll = ScrollController();
  double? _cardExtent;
  int _carouselRevision = 0;
  final _bridge = RustBridge.instance;
  late final _discovery = PluginDiscovery(_bridge);
  String _platform = '';
  List<MusicEntity> _sheets = [], _charts = [];
  List<DiscoveryGroup> _chartGroups = [];
  RecommendationSession? _session;
  bool _sheetEnd = false, _categoryLoading = false;
  int _sheetRevision = 0;
  String? _sheetError, _chartError;
  bool _loading = false;
  int _generation = 0;
  int _dailyGeneration = 0;
  DailyRecommendations? _daily;
  String? _dailyPlatform;
  int? _dailyContextRevision;
  bool _dailyLoading = false;
  Timer? _dailyTimer;
  bool _restored = false;
  String? _preferredPluginId;
  late final WorkspacePageRequests _requests;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    _dailyGeneration++;
    _dailyTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _requests.dispose();
    _sheetScroll.dispose();
    _bridge.catalogRevision.removeListener(_pluginsChanged);
    super.dispose();
  }

  void _workspaceChanged(bool active) {
    _generation++;
    _dailyGeneration++;
    _dailyTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _categoryLoading = false;
      _daily = null;
      _dailyLoading = false;
    });
    if (active) {
      if (_restored) {
        _pluginsChanged(reload: true);
      } else {
        unawaited(_restorePlatform());
      }
    }
  }

  void _pluginsChanged({WorkspacePageRequest? request, bool reload = false}) {
    final previous = _platform;
    if (!_restored || !_requests.active) return;
    final preferred = _bridge.pluginFor(_preferredPluginId ?? '')?.id;
    if (preferred != null && _bridge.platforms.contains(preferred)) {
      _platform = preferred;
    }
    if (!_bridge.platforms.contains(_platform)) {
      _platform =
          _bridge.platforms
              .where(
                (p) =>
                    _discovery.supports(p, 'discovery.playlists') ||
                    _discovery.supports(p, 'discovery.charts'),
              )
              .firstOrNull ??
          _bridge.platforms.firstOrNull ??
          '';
    }
    if (reload || previous != _platform || request != null) {
      unawaited(_load(request: request));
    } else if (mounted) {
      setState(() {});
    }
  }

  Future<void> _restorePlatform() async {
    final request = _requests.capture();
    if (request == null) return;
    final prefs = await SharedPreferences.getInstance();
    final providerId = await readProviderPreference(
      prefs,
      homeProviderPreferenceKey,
      'home.platform.v1',
    );
    if (!mounted || !request.current) return;
    _preferredPluginId = providerId;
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
    if (request.current &&
        id != null &&
        _platform == platform &&
        _preferredPluginId == id) {
      await prefs.setString(homeProviderPreferenceKey, id);
    }
  }

  Future<void> _load({
    WorkspacePageRequest? request,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    request ??= _requests.capture();
    if (request == null || !request.current) return;
    final operation = request;
    final gen = ++_generation;
    final sheetRevision = ++_sheetRevision;
    final platform = _platform;
    setState(() {
      _loading = platform.isNotEmpty;
      if (cachePolicy != CachePolicy.refresh) {
        _sheets = [];
        _charts = [];
        _chartGroups = [];
        _session = null;
        _sheetEnd = false;
      }
      _categoryLoading = false;
      _sheetError = null;
      _chartError = null;
    });
    if (platform.isEmpty) return;
    unawaited(_loadDaily(request: operation, cachePolicy: cachePolicy));
    Future<void> section(bool charts) async {
      try {
        final permit = await operation.permit();
        if (!mounted || !operation.current || gen != _generation) return;
        List<MusicEntity> result;
        RecommendationSession? resultSession;
        if (charts) {
          final groups = await _discovery
              .chartGroups(
                platform,
                workspacePermit: permit,
                cachePolicy: cachePolicy,
              )
              .timeout(const Duration(seconds: 25));
          if (!mounted || !operation.current || gen != _generation) return;
          _chartGroups = groups;
          result = [
            for (final raw in groups.expand((group) => group.items))
              MusicEntity(
                providerId: platform,
                kind: SearchKind.sheet,
                raw: {...raw, '_discoveryTopList': true},
              ),
          ];
        } else {
          final session = await _discovery.recommendationTags(
            platform,
            workspacePermit: permit,
            cachePolicy: cachePolicy,
          );
          if (!mounted ||
              !operation.current ||
              gen != _generation ||
              sheetRevision != _sheetRevision) {
            return;
          }
          resultSession = session;
          if (cachePolicy != CachePolicy.refresh || _session == null) {
            setState(() => _session = session);
          }
          final page = await _discovery
              .recommendationPage(
                platform,
                session.selected,
                null,
                workspacePermit: permit,
                cachePolicy: cachePolicy,
              )
              .timeout(const Duration(seconds: 25));
          if (!mounted ||
              !operation.current ||
              gen != _generation ||
              sheetRevision != _sheetRevision) {
            return;
          }
          _sheetEnd = page.isEnd;
          result = [
            for (final raw in page.items)
              MusicEntity(
                providerId: platform,
                kind: SearchKind.sheet,
                raw: raw,
              ),
          ];
        }
        if (mounted && operation.current && gen == _generation) {
          setState(() {
            if (charts) {
              _charts = result;
            } else {
              _session = resultSession;
              _sheets = result;
            }
          });
        }
      } catch (e) {
        if (mounted &&
            operation.current &&
            gen == _generation &&
            (charts || sheetRevision == _sheetRevision)) {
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

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _requests.active &&
        _restored &&
        !_dailyLoading) {
      unawaited(_loadDaily());
    }
  }

  Future<void> _loadDaily({
    WorkspacePageRequest? request,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    request ??= _requests.capture();
    if (request == null || !request.current) return;
    final operation = request, platform = _platform;
    final generation = ++_dailyGeneration;
    final contextRevision = _bridge.pluginContextRevision;
    final sameAccount =
        _dailyPlatform == platform && _dailyContextRevision == contextRevision;
    var retry = false;
    _dailyTimer?.cancel();
    if (!_discovery.supports(platform, 'discovery.daily')) {
      if (mounted) {
        setState(() {
          _daily = null;
          _dailyLoading = false;
        });
      }
      return;
    }
    setState(() {
      if (!sameAccount) _daily = null;
      _dailyPlatform = platform;
      _dailyContextRevision = contextRevision;
      _dailyLoading = true;
    });
    try {
      final permit = await operation.permit();
      if (!mounted || !operation.current || generation != _dailyGeneration) {
        return;
      }
      final result = await _discovery
          .dailyRecommendations(
            platform,
            workspacePermit: permit,
            cachePolicy: cachePolicy,
          )
          .timeout(const Duration(seconds: 45));
      if (!mounted || !operation.current || generation != _dailyGeneration) {
        return;
      }
      retry = result.state == 'updating' || result.state == 'error';
      setState(() {
        if (!retry || _daily?.state != 'ready') _daily = result;
      });
    } catch (_) {
      if (mounted && operation.current && generation == _dailyGeneration) {
        retry = true;
        if (_daily?.state != 'ready') {
          setState(() => _daily = const DailyRecommendations(state: 'error'));
        }
      }
    } finally {
      if (mounted && operation.current && generation == _dailyGeneration) {
        setState(() => _dailyLoading = false);
        final refreshAt = _daily?.refreshAt;
        if (refreshAt != null || retry) {
          final remaining = refreshAt?.difference(DateTime.now());
          final delay = !retry && remaining != null && remaining > Duration.zero
              ? remaining
              : const Duration(minutes: 1);
          _dailyTimer = Timer(delay + const Duration(seconds: 1), () {
            if (mounted && _requests.active) {
              unawaited(_loadDaily(cachePolicy: CachePolicy.refresh));
            }
          });
        }
      }
    }
  }

  Future<void> _selectTag(
    Map<String, dynamic> tag, {
    bool force = false,
  }) async {
    final request = _requests.capture();
    if (request == null ||
        _session == null ||
        (!force && tag['id'] == _session!.selected['id'])) {
      return;
    }
    final revision = ++_sheetRevision;
    final gen = _generation;
    final platform = _platform;
    setState(() {
      _session!.selected = tag;
      _sheets = [];
      _sheetError = null;
      _categoryLoading = true;
    });
    if (_sheetScroll.hasClients) _sheetScroll.jumpTo(0);
    try {
      final permit = await request.permit();
      if (!mounted ||
          !request.current ||
          gen != _generation ||
          revision != _sheetRevision) {
        return;
      }
      final result = await _discovery
          .recommendationPage(
            platform,
            tag,
            null,
            workspacePermit: permit,
            cachePolicy: force ? CachePolicy.refresh : CachePolicy.preferCache,
          )
          .timeout(const Duration(seconds: 25));
      if (!mounted ||
          !request.current ||
          gen != _generation ||
          revision != _sheetRevision) {
        return;
      }
      setState(() {
        _sheetEnd = result.isEnd;
        _sheets = [
          for (final raw in result.items)
            MusicEntity(providerId: platform, kind: SearchKind.sheet, raw: raw),
        ];
      });
    } catch (_) {
      if (mounted &&
          request.current &&
          gen == _generation &&
          revision == _sheetRevision) {
        setState(() => _sheetError = tr('暂时没能加载，请重试'));
      }
    } finally {
      if (mounted &&
          request.current &&
          gen == _generation &&
          revision == _sheetRevision) {
        setState(() => _categoryLoading = false);
      }
    }
  }

  Future<void> _chooseTag() async {
    final request = _requests.capture(needsPlugin: false);
    final platform = _platform;
    if (_session == null || request == null) return;
    final tag = await chooseDiscoveryTag(context, _session!);
    if (mounted && request.current && platform == _platform && tag != null) {
      await _selectTag(tag);
    }
  }

  Future<void> _browse(bool charts) async {
    final request = _requests.capture(needsPlugin: false);
    if (request == null) return;
    final platform = _platform;
    final selected = _session?.selected['id'];
    await Navigator.of(context).push(
      AdaptivePageRoute<void>(
        builder: (_) => DiscoveryBrowsePage(
          providerId: platform,
          charts: charts,
          session: _session,
          onSessionChanged: (session) {
            if (mounted && request.current && platform == _platform) {
              _session = session;
            }
          },
          initialItems: _sheets,
          initialGroups: _chartGroups,
          isEnd: _sheetEnd,
        ),
      ),
    );
    if (!charts &&
        mounted &&
        request.current &&
        platform == _platform &&
        _session != null &&
        selected != _session!.selected['id']) {
      await _selectTag(_session!.selected, force: true);
    }
  }

  Widget _more(bool charts) => TextButton(
    key: ValueKey(charts ? 'home-more-charts' : 'home-more-sheets'),
    onPressed: () => _browse(charts),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(tr('更多')),
        const Icon(Icons.chevron_right_rounded, size: 18),
      ],
    ),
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
    items: [
      for (final p in _bridge.platforms) BakaMenuItem(p, pluginDisplayName(p)),
    ],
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
                pluginDisplayName(_platform),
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
              : _loading || _categoryLoading
              ? tr("正在寻找好音乐…")
              : _discovery.supports(_platform, method)
              ? tr("这个平台暂时没有内容")
              : tr("这个插件尚未开放此栏目"),
        ),
        if (error != null)
          TextButton(
            onPressed: () => _load(cachePolicy: CachePolicy.refresh),
            child: Text(tr("重新加载")),
          ),
      ],
    ),
  );

  /// A 1280x720 landscape row fits two chart columns, halving the feed
  /// height needed for the list while keeping the portrait stack unchanged.
  Widget _chartGrid(bool compact, double width) {
    final charts = _charts.take(6).toList();
    Widget tile(int index) => DiscoveryChartTile(
      entity: charts[index],
      index: index,
      compact: compact,
      onTap: () => _open(charts[index]),
    );
    if (compact || width < 720) {
      return Column(
        children: [for (var i = 0; i < charts.length; i++) tile(i)],
      );
    }
    final left = <Widget>[];
    final right = <Widget>[];
    for (var i = 0; i < charts.length; i++) {
      (i.isEven ? left : right).add(tile(i));
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Column(children: left)),
        const SizedBox(width: 12),
        Expanded(child: Column(children: right)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return LayoutBuilder(
      builder: (context, bounds) => _content(
        context,
        availableWidth: bounds.maxWidth,
        compact:
            AdaptiveLayout.of(context).compactHeight || bounds.maxHeight < 480,
      ),
    );
  }

  Widget _content(
    BuildContext context, {
    required bool compact,
    required double availableWidth,
  }) {
    final colors = MiuixTheme.of(context).colors;
    final width = availableWidth - widget.padding.horizontal - 44;
    // Wide landscape shares the shelf row instead of keeping the portrait
    // three-column cap: a 1280x720 window fits five or six ~190 dp cards.
    const shelfGap = 14.0;
    final shelfColumns = compact ? 3 : (width / 210).ceil().clamp(3, 6);
    final artworkSize = compact
        ? 112.0
        : ((width - shelfGap * (shelfColumns - 1)) / shelfColumns).clamp(
            72.0,
            200.0,
          );
    final titleGap = compact ? 8.0 : 10.0;
    _resizeCarousel(artworkSize + shelfGap);
    return BakaPullToRefresh(
      isRefreshing: _loading,
      onRefresh: () => _load(cachePolicy: CachePolicy.refresh),
      // The shell already owns app-bar scrolling; only share its content inset.
      contentPadding: widget.padding,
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
                    tr('发现'),
                    style: TextStyle(
                      color: colors.onSurface,
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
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
            if (_daily?.state == 'ready' ||
                (!compact &&
                    (_sheets.isNotEmpty ||
                        ((_loading || _categoryLoading) &&
                            _discovery.supports(
                              _platform,
                              'discovery.playlists',
                            ))))) ...[
              const SizedBox(height: 14),
              DiscoveryHero(
                entity: _daily?.state == 'ready'
                    ? _daily!.sheet
                    : _sheets.firstOrNull,
                tag: _daily?.state == 'ready'
                    ? _daily!.title ?? ''
                    : discoveryTagTitle(_session?.selected),
                title: _daily?.state == 'ready' ? _daily!.sheet?.title : null,
                description: _daily?.state == 'ready'
                    ? _daily!.sheet?.description
                    : null,
                onTap: _daily?.state == 'ready'
                    ? () => _open(_daily!.sheet!)
                    : _sheets.isEmpty
                    ? null
                    : () => _open(_sheets.first),
              ),
            ],
            _heading(
              tr('精选歌单'),
              tr('换一种心情，听见新的喜欢'),
              compact: compact,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (compact) _platformMenu(),
                  if (_discovery.supports(_platform, 'discovery.playlists'))
                    _more(false),
                ],
              ),
            ),
            if (_session != null && _session!.all.isNotEmpty) ...[
              DiscoveryTags(
                session: _session!,
                onSelected: _selectTag,
                onChoose: _chooseTag,
              ),
              const SizedBox(height: 12),
            ],
            if (_sheets.isEmpty)
              _empty(_sheetError, 'discovery.playlists')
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
                  itemCount: _sheets.length.clamp(0, 12),
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: (_, i) {
                    final item = _sheets[i];
                    return SizedBox(
                      width: artworkSize,
                      child: DiscoverySheetCard(
                        entity: item,
                        size: artworkSize,
                        compact: compact,
                        onTap: () => _open(item),
                      ),
                    );
                  },
                ),
              ),
            _heading(
              tr('此刻热榜'),
              tr('正在被反复播放的好音乐'),
              compact: compact,
              trailing: _discovery.supports(_platform, 'discovery.charts')
                  ? _more(true)
                  : null,
            ),
            if (_charts.isEmpty)
              _empty(_chartError, 'discovery.charts')
            else
              _chartGrid(compact, width),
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
