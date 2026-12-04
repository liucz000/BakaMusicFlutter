import '../../widgets/music_search_decoration.dart';

import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:baka_music/l10n/app_locale.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

import '../../widgets/current_track_locator.dart';
import '../../widgets/baka_menu.dart';
import '../../ui/adaptive/adaptive_layout.dart';

import '../../data/model/models.dart';
import '../../plugins/plugin_display_name.dart';
import '../../rust/bridge.dart';
import '../../services/plugin_discovery.dart';
import '../../services/provider_selection_preferences.dart';
import '../../services/workspace_application.dart';
import '../../services/workspace_page_requests.dart';
import '../../services/player_service.dart';
import '../../player/collection_cover.dart';
import '../../widgets/music_track_tile.dart';
import '../../widgets/track_artwork.dart';
import '../../widgets/track_actions.dart';
import '../collections/collection_page.dart';
import '../plugins/plugins_page.dart';
import 'search_tabs.dart';
import 'lyric_search_result.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    required this.padding,
    required this.snackbarHost,
    this.initialQuery,
    this.initialKind,
    this.initialProviderId,
    this.selectCover = false,
    this.selectLyric = false,
    this.lyricTarget,
    this.navigationAction,
  });
  final EdgeInsets padding;
  final MiuixSnackbarHostState snackbarHost;
  final String? initialQuery;
  final SearchKind? initialKind;
  final String? initialProviderId;
  final bool selectCover;
  final bool selectLyric;
  final Track? lyricTarget;
  final Widget? navigationAction;
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _query = TextEditingController();
  final _focus = FocusNode();
  final _platformScroll = ScrollController();
  final _kindScroll = ScrollController();
  final _scroll = AutoScrollController(suggestedRowHeight: 70);
  late final _bridge = RustBridge.instance;
  late final _discovery = PluginDiscovery(_bridge);
  String _platform = '', _submitted = '';
  SearchKind _kind = SearchKind.music;
  final List<Map<String, dynamic>> _items = [];
  final List<Track> _tracks = [];
  final _seen = <Object>{};
  List<String> _history = [], _hot = [];
  bool _loading = false, _searched = false, _end = false, _hotLoading = false;
  int _generation = 0, _hotGeneration = 0;
  String? _cursor;
  final _visitedCursors = <String>{};
  String? _error, _hotError;
  bool _restored = false;
  bool _explicitPlatform = false;
  String? _requestedPlatform, _platformError;
  bool _searchActive = false;
  bool _selectingCover = false;
  bool _openingCollection = false;
  int _selectionRevision = 0;
  late final WorkspacePageRequests _requests;
  bool _resumeSearch = false, _pendingMore = false;

  String get _selectionKey => widget.selectLyric
      ? lyricSearchProviderPreferenceKey
      : searchProviderPreferenceKey;

  List<String> get _searchablePlatforms =>
      _discovery.searchablePlatforms(_kind, forLyrics: widget.selectLyric);

  String _platformLabel(String platform) => pluginDisplayName(platform);
  @override
  void initState() {
    super.initState();
    _requests = WorkspacePageRequests(
      bridge: _bridge,
      runtime: WorkspaceApplication.current?.runtime,
      onChanged: _workspaceChanged,
    );
    _bridge.catalogRevision.addListener(_pluginsChanged);
    _explicitPlatform = widget.initialProviderId != null;
    _requestedPlatform = widget.initialProviderId;
    _kind = widget.initialKind ?? SearchKind.music;
    if (widget.initialQuery != null) {
      _query.text = widget.initialQuery!;
      _searchActive = true;
    }
    _focus.addListener(_focusChanged);
    unawaited(_restore());
    _scroll.addListener(_more);
  }

  void _focusChanged() {
    if (_focus.hasFocus && !_searchActive && mounted) {
      setState(() => _searchActive = true);
    }
  }

  @override
  void dispose() {
    _lyricProbes.dispose();
    _generation++;
    _hotGeneration++;
    _requests.dispose();
    _bridge.catalogRevision.removeListener(_pluginsChanged);
    _query.dispose();
    _focus.dispose();
    _scroll.dispose();
    _platformScroll.dispose();
    _kindScroll.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final request = _requests.capture();
    if (request == null) return;
    final revision = _selectionRevision;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || !request.current) return;
    _history = prefs.getStringList('search.history.v1') ?? [];
    if (revision == _selectionRevision) {
      try {
        final saved = await readSearchProviderPreference(
          prefs,
          lyrics: widget.selectLyric,
        );
        if (!mounted || !request.current) return;
        if (widget.initialKind == null && revision == _selectionRevision)
          _kind =
              SearchKind.values
                  .where((k) => k.key == saved['kind'])
                  .firstOrNull ??
              SearchKind.music;
        if (!_explicitPlatform && revision == _selectionRevision)
          _platform =
              _bridge.pluginFor(saved['providerId']?.toString() ?? '')?.id ??
              '';
      } on FormatException {
        // A malformed preference must not block search.
      } on TypeError {
        // Ignore preferences written by incompatible versions.
      }
    }
    _restored = true;
    if (revision == _selectionRevision &&
        ((widget.initialQuery != null && widget.initialKind == null) ||
            widget.selectLyric)) {
      _kind = SearchKind.music;
    }
    _pluginsChanged(request: request);
    final initialQuery =
        widget.initialQuery ??
        (widget.selectLyric ? widget.lyricTarget?.lyricSearchKeyword : null);
    if (initialQuery != null && revision == _selectionRevision) {
      _query.text = initialQuery;
      _searchActive = true;
      await _search(word: initialQuery, request: request);
    }
  }

  Future<void> _saveSelection() async {
    final value = jsonEncode({
      'kind': _kind.key,
      'providerId': _bridge.pluginFor(_platform)?.id,
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_selectionKey, value);
  }

  Future<void> _saveHistory() async {
    final values = List<String>.of(_history);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('search.history.v1', values);
  }

  void _workspaceChanged(bool active) {
    if (_loading || _searched) _resumeSearch = true;
    _lyricProbes.retire();
    _cursor = null;
    _visitedCursors.clear();
    _end = false;
    _generation++;
    _hotGeneration++;
    if (!mounted) return;
    setState(() {
      _loading = false;
      _hotLoading = false;
    });
    if (active) {
      if (_restored) {
        final previous = _platform;
        _pluginsChanged(reload: true);
        if (_resumeSearch && previous == _platform && _platform.isNotEmpty) {
          unawaited(_search(word: _submitted, updateQuery: false));
        }
        _resumeSearch = false;
      } else {
        unawaited(_restore());
      }
    }
  }

  void _pluginsChanged({WorkspacePageRequest? request, bool reload = false}) {
    if (!_restored || !_requests.active) return;
    // WorkspacePageRequests retires execution changes before this listener.
    // Presentation-only catalog notifications must retain live reads/cursors.
    final platforms = _searchablePlatforms;
    final previous = _platform;
    if (_explicitPlatform) {
      final requested = _requestedPlatform;
      _platform = platforms.contains(requested) ? requested! : '';
      _platformError = _platform.isEmpty
          ? tr('指定的音乐插件不可用或不支持此搜索类型。请选择插件，或安装、启用后重试。')
          : null;
    }
    if (!platforms.contains(_platform)) {
      if (!_explicitPlatform) _platform = platforms.firstOrNull ?? '';
      _generation++;
      _lyricProbes.retire();
      _items.clear();
      _tracks.clear();
      _loading = false;
      _error = null;
      _end = false;
    }
    if (mounted) setState(() {});
    if (request != null || previous != _platform || reload) {
      unawaited(_loadHot(request: request));
    }
    if (previous != _platform && _searched && _platform.isNotEmpty) {
      unawaited(
        _search(word: _submitted, updateQuery: false, request: request),
      );
    }
  }

  void _select({SearchKind? kind, String? platform}) {
    if (!_requests.active) return;
    _selectionRevision++;
    _explicitPlatform = false;
    _platformError = null;
    final previous = _platform;
    _lyricProbes.retire();
    setState(() {
      _kind = kind ?? _kind;
      final platforms = _searchablePlatforms;
      final preferred = platform ?? _platform;
      _platform = platforms.contains(preferred)
          ? preferred
          : platforms.firstOrNull ?? '';
      _generation++;
      _loading = false;
      _items.clear();
      _tracks.clear();
      _error = null;
    });
    unawaited(_saveSelection());
    if (previous != _platform) unawaited(_loadHot());
    if (_searched && _platform.isNotEmpty) unawaited(_search(word: _submitted));
  }

  Future<void> _loadHot({
    WorkspacePageRequest? request,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    request ??= _requests.capture();
    if (request == null || !request.current) return;
    final gen = ++_hotGeneration;
    if (mounted) {
      setState(() {
        if (cachePolicy != CachePolicy.refresh) _hot = [];
        _hotError = null;
        _hotLoading = _platform.isNotEmpty;
      });
    }
    try {
      final platform = _platform;
      final permit = await request.permit();
      if (!mounted || !request.current || gen != _hotGeneration) return;
      final words = await _discovery.hotSearch(
        platform,
        workspacePermit: permit,
        cachePolicy: cachePolicy,
      );
      if (mounted && request.current && gen == _hotGeneration) {
        setState(() => _hot = words);
      }
    } catch (e) {
      if (mounted && request.current && gen == _hotGeneration) {
        setState(() => _hotError = '$e');
      }
    } finally {
      if (mounted && request.current && gen == _hotGeneration) {
        setState(() => _hotLoading = false);
      }
    }
  }

  void _more() {
    if (!_scroll.hasClients ||
        !_scroll.position.hasContentDimensions ||
        _scroll.isAutoScrolling) {
      return;
    }
    if (_scroll.position.extentAfter < 400 &&
        _searched &&
        !_loading &&
        !_end &&
        _error == null) {
      unawaited(_search(more: true));
    }
  }

  void _home({bool leaveSearch = true}) {
    _generation++;
    _lyricProbes.retire();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      if (leaveSearch) _searchActive = false;
      _query.clear();
      _submitted = '';
      _searched = false;
      _loading = false;
      _error = null;
      _items.clear();
      _tracks.clear();
    });
    if (leaveSearch) _focus.unfocus();
  }

  Future<void> _search({
    String? word,
    bool more = false,
    bool updateQuery = true,
    CachePolicy cachePolicy = CachePolicy.preferCache,
    WorkspacePageRequest? request,
  }) async {
    request ??= _requests.capture();
    if (request == null || !request.current) return;
    if (!_searchActive) setState(() => _searchActive = true);
    if (word != null && updateQuery) _query.text = word;
    final query = more ? _submitted : (word ?? _query.text).trim();
    if (query.isEmpty || _platform.isEmpty || (more && (_loading || _end))) {
      return;
    }
    if (!more) {
      _focus.unfocus();
      _generation++;
      _lyricProbes.retire();
      if (cachePolicy != CachePolicy.refresh || query != _submitted) {
        _cursor = null;
        _end = false;
        _items.clear();
        _tracks.clear();
        _seen.clear();
        _visitedCursors.clear();
      }
      _submitted = query;
      _history.remove(query);
      _history.insert(0, query);
      if (_history.length > 20) _history.removeLast();
      unawaited(_saveHistory());
      unawaited(_saveSelection());
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
    final gen = _generation, platform = _platform, kind = _kind;
    _pendingMore = more;
    setState(() {
      _loading = true;
      _searched = true;
      _error = null;
    });
    try {
      final permit = await request.permit();
      if (!mounted || !request.current || gen != _generation) return;
      final result = await _discovery.search(
        platform,
        query,
        kind,
        more ? _cursor : null,
        forLyrics: widget.selectLyric,
        lyricTarget: widget.lyricTarget,
        workspacePermit: permit,
        cachePolicy: cachePolicy,
      );
      if (!mounted || !request.current || gen != _generation) return;
      final items = <Map<String, dynamic>>[];
      final tracks = <Track>[];
      final seen = <Object>{};
      for (final raw in result.items) {
        final key = (raw['id'] ?? raw['title'] ?? raw['name'], platform, kind);
        if ((!more || !_seen.contains(key)) && seen.add(key)) {
          if (kind == SearchKind.music) {
            tracks.add(Track.fromJson(raw, providerId: platform));
          }
          items.add(raw);
        }
      }
      // Validate the full page before publishing its rows, track indexes or
      // deduplication keys so a failed page stays retryable and renderable.
      if (!more) {
        _items.clear();
        _tracks.clear();
        _seen.clear();
        _visitedCursors.clear();
      }
      if (more && _cursor != null) _visitedCursors.add(_cursor!);
      _items.addAll(items);
      _tracks.addAll(tracks);
      _seen.addAll(seen);
      _cursor = result.nextCursor;
      _end =
          result.isEnd ||
          (_cursor != null && _visitedCursors.contains(_cursor));
    } catch (e) {
      if (mounted && request.current && gen == _generation) {
        _error = e.toString();
      }
    } finally {
      if (mounted && request.current && gen == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _openCollection(MusicEntity entity) async {
    if (_openingCollection) return;
    _openingCollection = true;
    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    try {
      await warmCachedCollectionCover(context, entity.artwork);
      if (!mounted || route?.isCurrent == false) return;
      await navigator.push<void>(
        AdaptivePageRoute<void>(builder: (_) => CollectionPage(entity: entity)),
      );
    } finally {
      _openingCollection = false;
    }
  }

  Future<void> _play(int index) async {
    try {
      await PlayerService.instance.playFromList(_tracks, startIndex: index);
    } catch (e) {
      widget.snackbarHost.showSnackbar(tr("播放失败：{0}", [e]));
    }
  }

  Widget _section(String title, IconData icon, {Widget? action}) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 22, 0, 12),
    child: Row(
      children: [
        Icon(
          icon,
          size: 21,
          color: title == tr("热搜")
              ? Theme.of(context).colorScheme.error
              : Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
        ),
        ?action,
      ],
    ),
  );
  Widget _discoveryBody() {
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _section(
              tr("历史搜索"),
              Icons.history_rounded,
              action: IconButton(
                tooltip: tr("清空历史"),
                onPressed: _history.isEmpty
                    ? null
                    : () {
                        setState(() => _history = []);
                        unawaited(_saveHistory());
                      },
                icon: const Icon(Icons.delete_outline_rounded, size: 19),
              ),
            ),
            if (_history.isEmpty)
              Text(
                tr("暂无搜索历史"),
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final word in _history)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth - 44,
                      ),
                      // RawChip paints its fill on a canvas Material. Keep
                      // that backing transparent too, not just the chip fill.
                      child: Theme(
                        data: Theme.of(context).copyWith(
                          canvasColor: WallpaperScope.activeOf(context)
                              ? Colors.transparent
                              : Theme.of(context).canvasColor,
                        ),
                        child: InputChip(
                          label: Text(
                            word,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onPressed: () => _search(word: word),
                          onDeleted: () {
                            setState(() => _history.remove(word));
                            unawaited(_saveHistory());
                          },
                          deleteIcon: const Icon(Icons.close, size: 13),
                          side: BorderSide.none,
                          backgroundColor: WallpaperScope.surface(
                            context,
                            colors.surfaceContainerLow,
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                        ),
                      ),
                    ),
                ],
              ),
            _section(
              tr("热搜"),
              Icons.local_fire_department_rounded,
              action: _hotLoading
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : IconButton(
                      tooltip: tr("刷新热搜"),
                      onPressed: _platform.isEmpty
                          ? null
                          : () => _loadHot(cachePolicy: CachePolicy.refresh),
                      icon: const Icon(Icons.refresh_rounded, size: 19),
                    ),
            ),
            if (_platform.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 10),
                child: Text(
                  tr("来自 {0}", [_platformLabel(_platform)]),
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            if (_hotError != null)
              TextButton(
                onPressed: () => _loadHot(cachePolicy: CachePolicy.refresh),
                child: Text(tr("热搜加载失败，点击重试")),
              ),
            if (!_hotLoading && _hot.isEmpty && _hotError == null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 18,
                  horizontal: 4,
                ),
                child: Text(
                  _platform.isEmpty
                      ? tr("导入插件，开始发现音乐")
                      : _discovery.hotMethod(_platform) == null
                      ? tr("此插件未提供热搜")
                      : tr("暂无热搜词"),
                  style: TextStyle(
                    fontSize: 14,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              )
            else
              for (var i = 0; i < _hot.length; i++)
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _search(word: _hot[i]),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 13,
                      horizontal: 4,
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 30,
                          child: Text(
                            '${i + 1}',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: i < 3
                                  ? const Color(0xffed7272)
                                  : colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            _hot[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.north_west_rounded,
                          size: 16,
                          color: colors.onSurfaceVariant.withValues(alpha: .5),
                        ),
                      ],
                    ),
                  ),
                ),
            if (_platform.isEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    AdaptivePageRoute<void>(
                      builder: (_) => const PluginsPage(),
                    ),
                  ),
                  icon: const Icon(Icons.add),
                  label: Text(tr("导入插件")),
                ),
              ),
          ],
        ),
      ),
    );
  }

  late final _lyricProbes = LyricSearchProbes(
    (track) => _bridge.getLyric(track, useAssociatedSource: false),
    refresh: (track) => _bridge.getLyric(
      track,
      useAssociatedSource: false,
      cachePolicy: CachePolicy.refresh,
    ),
  );

  Widget _result(int index) {
    if (widget.selectLyric) {
      final track = _tracks[index];
      return LyricSearchResult(
        key: ObjectKey(track),
        track: track,
        probes: _lyricProbes,
        onTap: () async {
          if (_selectingCover) return;
          _selectingCover = true;
          try {
            final lyric = await _bridge
                .getLyric(track, useAssociatedSource: false)
                .timeout(const Duration(seconds: 30));
            if (!mounted) return;
            if (lyric.parsedLines?.isNotEmpty != true) {
              widget.snackbarHost.showSnackbar(tr("该结果没有可用歌词"));
              return;
            }
            Navigator.pop(context, track);
          } catch (error) {
            if (mounted) {
              widget.snackbarHost.showSnackbar(tr("歌词获取失败：{0}", [error]));
            }
          } finally {
            _selectingCover = false;
          }
        },
      );
    }
    if (widget.selectCover) {
      final track = _tracks[index];
      return MiuixBasicComponent(
        title: track.title,
        summary: track.artists.join(' / '),
        startAction: Padding(
          padding: const EdgeInsets.only(right: 16),
          child: TrackArtwork(url: track.artwork, size: 88),
        ),
        endActions: const [Icon(Icons.check_circle_outline_rounded)],
        onClick: () async {
          if (_selectingCover) return;
          _selectingCover = true;
          try {
            final info = await _bridge
                .getMusicInfo(track)
                .timeout(const Duration(seconds: 20));
            if (!mounted) return;
            final url = info.artwork;
            if (url == null || url.trim().isEmpty) {
              widget.snackbarHost.showSnackbar(tr("该结果没有可用封面"));
              return;
            }
            Navigator.pop(context, url);
          } catch (error) {
            if (mounted) {
              widget.snackbarHost.showSnackbar(tr("封面获取失败：{0}", [error]));
            }
          } finally {
            _selectingCover = false;
          }
        },
      );
    }
    if (_kind == SearchKind.music) {
      return MusicTrackTile(
        track: _tracks[index],
        onTap: () => _play(index),
        onMore: () => showTrackActions(context, _tracks[index]),
      );
    }
    final entity = MusicEntity(
      providerId: _platform,
      kind: _kind,
      raw: _items[index],
    );
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => _openCollection(entity),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
          child: Row(
            children: [
              TrackArtwork(
                url: entity.artwork,
                size: 62,
                radius: _kind == SearchKind.artist ? 31 : 12,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entity.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      entity.searchSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (entity.trackCount != null)
                      Text(
                        tr("{0} 首歌曲", [entity.trackCount]),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, size: 18),
            ],
          ),
        ),
      ),
    );
  }

  Widget _filterMenu(List<String> platforms, {required bool includeKinds}) =>
      BakaMenu<String>(
        tooltip: tr('搜索筛选'),
        selected: 'platform:$_platform',
        items: [
          if (includeKinds && !widget.selectCover && !widget.selectLyric)
            for (final kind in SearchKind.values)
              BakaMenuItem('kind:${kind.key}', kind.label),
          for (final platform in platforms)
            BakaMenuItem('platform:$platform', _platformLabel(platform)),
        ],
        onSelected: (value) {
          if (value.startsWith('kind:')) {
            final kind = SearchKind.values.firstWhere(
              (kind) => kind.key == value.substring(5),
            );
            if (kind != _kind) _select(kind: kind);
          } else {
            final platform = value.substring(9);
            if (platform != _platform) _select(platform: platform);
          }
        },
        child: const SizedBox.square(
          dimension: 48,
          child: Icon(Icons.tune_rounded),
        ),
      );

  Widget _resultFooter() => Padding(
    padding: const EdgeInsets.all(24),
    child: _loading
        ? const Center(child: CircularProgressIndicator())
        : _error != null
        ? Column(
            children: [
              Text(_error!, maxLines: 3, overflow: TextOverflow.ellipsis),
              TextButton(
                onPressed: () => _search(
                  more: _pendingMore,
                  word: _submitted,
                  updateQuery: false,
                  cachePolicy: CachePolicy.refresh,
                ),
                child: Text(tr('重试')),
              ),
            ],
          )
        : _items.isEmpty
        ? Center(child: Text(tr('没有找到结果，换个关键词试试')))
        : _end
        ? Center(
            child: Text(
              tr('已经到底了'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        : TextButton(
            onPressed: () => _search(more: true),
            child: Text(tr('加载更多')),
          ),
  );

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final colors = Theme.of(context).colorScheme;
    final platforms = _searchablePlatforms;
    final layout = AdaptiveLayout.of(context);
    // Keyboard height must not change portrait selectors into landscape UI.
    final compact = layout.isLandscape;
    // The menu takes over type selection only when the tab row is hidden.
    final showSearchTabs = _searchActive && !(compact && layout.inputFocused);
    final kinds = SearchTabs(
      key: const PageStorageKey('search-kind-tabs'),
      controller: _kindScroll,
      scrollable: compact,
      labels: {for (final kind in SearchKind.values) kind.key: kind.label},
      selected: _kind.key,
      onSelected: (key) {
        final kind = SearchKind.values.firstWhere((kind) => kind.key == key);
        if (kind != _kind) _select(kind: kind);
      },
    );
    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, bounds) => Padding(
          padding: boundedContentPadding(
            bounds.maxWidth,
            widget.padding.copyWith(bottom: 0),
            maxWidth: 1060,
            gutter: 0,
          ),
          child: Column(
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 864),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      compact ? 4 : 10,
                      16,
                      compact ? 4 : 8,
                    ),
                    child: Row(
                      children: [
                        // Stable slots keep the EditableText mounted on rotation.
                        if (_searchActive)
                          IconButton(
                            tooltip: tr('返回搜索'),
                            onPressed: () => _home(),
                            icon: const Icon(Icons.arrow_back_rounded),
                          )
                        else
                          widget.navigationAction ?? const SizedBox.shrink(),
                        Expanded(
                          child: TextField(
                            key: const ValueKey('search-input'),
                            controller: _query,
                            enabled: _restored,
                            focusNode: _focus,
                            textInputAction: TextInputAction.search,
                            onTap: () => setState(() => _searchActive = true),
                            style: const TextStyle(fontSize: 15),
                            onSubmitted: (_) => _search(),
                            onChanged: (value) {
                              if (value.isEmpty) {
                                _home(leaveSearch: false);
                              } else {
                                setState(() {});
                              }
                            },
                            decoration: musicSearchDecoration(
                              context,
                              tr('搜索歌曲 / 专辑 / 作者 / 歌单'),
                              showSearchIcon: !(compact && _searchActive),
                              compact: compact,
                              suffix: _query.text.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: tr('清除'),
                                      onPressed: () {
                                        _home(leaveSearch: false);
                                        _focus.requestFocus();
                                      },
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: 18,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                        if (_searchActive && compact)
                          _filterMenu(platforms, includeKinds: !showSearchTabs)
                        else
                          const SizedBox.shrink(),
                        if (_query.text.isNotEmpty)
                          compact
                              ? IconButton(
                                  tooltip: tr('搜索'),
                                  onPressed: () => _search(),
                                  icon: const Icon(Icons.search_rounded),
                                )
                              : TextButton(
                                  onPressed: () => _search(),
                                  child: Text(tr('搜索')),
                                )
                        else
                          const SizedBox.shrink(),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: CurrentTrackLocator(
                  bottom: widget.padding.bottom + 16,
                  currentTrack:
                      !_searched || widget.selectCover || widget.selectLyric
                      ? null
                      : PlayerService.instance.currentTrack,
                  controller: _scroll,
                  tracks: _kind == SearchKind.music ? _tracks : const [],
                  child: CustomScrollView(
                    key: const PageStorageKey('search-main-scroll'),
                    controller: _scroll,
                    physics: const AlwaysScrollableScrollPhysics(),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    slivers: [
                      if (showSearchTabs)
                        SliverToBoxAdapter(
                          child: Column(
                            children: [
                              if (!widget.selectCover && !widget.selectLyric)
                                kinds,
                              if (platforms.isNotEmpty && !compact)
                                SearchTabs(
                                  key: const PageStorageKey(
                                    'search-platform-tabs',
                                  ),
                                  secondary: true,
                                  controller: _platformScroll,
                                  labels: {
                                    for (final p in platforms)
                                      p: _platformLabel(p),
                                  },
                                  selected: _platform,
                                  onSelected: (p) {
                                    if (p != _platform) _select(platform: p);
                                  },
                                ),
                            ],
                          ),
                        ),
                      if (_platformError != null)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              children: [
                                Text(_platformError!),
                                TextButton(
                                  onPressed: () {
                                    _pluginsChanged();
                                    unawaited(
                                      _search(cachePolicy: CachePolicy.refresh),
                                    );
                                  },
                                  child: Text(tr('重试')),
                                ),
                                TextButton(
                                  onPressed: () => Navigator.of(context).push(
                                    AdaptivePageRoute<void>(
                                      builder: (_) => const PluginsPage(),
                                    ),
                                  ),
                                  child: Text(tr('管理插件')),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (_searchActive && platforms.isEmpty && _restored)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 12,
                            ),
                            child: Text(
                              tr('暂无支持{0}搜索的平台', [_kind.label]),
                              style: TextStyle(color: colors.onSurfaceVariant),
                            ),
                          ),
                        ),
                      if (_searched)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(22, 0, 12, 2),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${tr('“{0}” · {1} 个结果', [_submitted, _items.length])}${compact && _platform.isNotEmpty ? ' · ${_platformLabel(_platform)}' : ''}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: tr('刷新结果'),
                                  onPressed: _loading || _platform.isEmpty
                                      ? null
                                      : () => _search(
                                          word: _submitted,
                                          updateQuery: false,
                                          cachePolicy: CachePolicy.refresh,
                                        ),
                                  icon: const Icon(
                                    Icons.refresh_rounded,
                                    size: 20,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (!_searched)
                        SliverToBoxAdapter(child: _discoveryBody())
                      else
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(10, 0, 10, 24),
                          sliver: SliverList.builder(
                            itemCount: _items.length + 1,
                            itemBuilder: (context, i) => i == _items.length
                                ? _resultFooter()
                                : AutoScrollTag(
                                    key: ValueKey(i),
                                    controller: _scroll,
                                    index: i,
                                    child: _result(i),
                                  ),
                          ),
                        ),
                      SliverToBoxAdapter(
                        child: SizedBox(height: widget.padding.bottom),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
