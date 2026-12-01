import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../data/model/models.dart';
import '../../l10n/app_locale.dart';
import '../../rust/bridge.dart';
import '../../widgets/music_track_row.dart';
import '../../widgets/track_artwork.dart';

/// Page-scoped reads. Parsing and result caching stay in Rust.
class LyricSearchProbes {
  LyricSearchProbes(this.read, {this.refresh});

  final Future<LyricText> Function(Track) read;
  final Future<LyricText> Function(Track)? refresh;
  static const _maxConcurrentReads = 3;
  static const _maxRetainedResults = 128;

  final _results = <String, Future<LyricText?>>{};
  final _pending = <String, _LyricProbeTask>{};
  final _queue = Queue<_LyricProbeTask>();
  final _active = <_LyricProbeTask>{};
  var _generation = 0;
  var _disposed = false;

  Future<LyricText?> load(Track track, {bool retry = false}) {
    if (_disposed) return Future.value(null);
    final key = jsonEncode([track.providerId, track.toPluginJson()]);
    if (retry) {
      _results.remove(key);
      _pending.remove(key);
    }
    final pending = _pending[key];
    if (pending != null) return pending.visible.future;
    final cached = _results.remove(key);
    if (cached != null) {
      _results[key] = cached;
      return cached;
    }

    final task = _LyricProbeTask(key, track, _generation, retry);
    _pending[key] = task;
    _queue.add(task);
    _pump();
    return task.visible.future;
  }

  void retire() {
    if (_disposed) return;
    _generation++;
    _results.clear();
    _pending.clear();
    while (_queue.isNotEmpty) {
      _queue.removeFirst().complete(null);
    }
    for (final task in _active) {
      task.complete(null);
    }
  }

  void dispose() {
    if (_disposed) return;
    retire();
    _disposed = true;
  }

  void _pump() {
    while (!_disposed &&
        _active.length < _maxConcurrentReads &&
        _queue.isNotEmpty) {
      final task = _queue.removeFirst();
      if (task.generation != _generation) {
        task.complete(null);
        continue;
      }
      _active.add(task);
      _run(task);
    }
  }

  void _run(_LyricProbeTask task) {
    task.timer = Timer(
      const Duration(seconds: 30),
      () => _complete(task, null),
    );
    // A visible timeout cannot cancel the provider read. Its slot is occupied
    // across retirements until the actual read finishes.
    unawaited(
      Future<LyricText>.sync(
        () => (task.refresh ? refresh ?? read : read)(task.track),
      ).then<void>(
        (lyric) => _finish(task, lyric),
        onError: (Object _) => _finish(task, null),
      ),
    );
  }

  void _finish(_LyricProbeTask task, LyricText? lyric) {
    _active.remove(task);
    _complete(task, lyric);
    _pump();
  }

  void _complete(_LyricProbeTask task, LyricText? lyric) {
    if (task.visible.isCompleted) return;
    if (task.generation == _generation && !_disposed) {
      task.complete(lyric);
      if (identical(_pending[task.key], task)) {
        _pending.remove(task.key);
        _results[task.key] = task.visible.future;
        if (_results.length > _maxRetainedResults) {
          _results.remove(_results.keys.first);
        }
      }
    } else {
      task.complete(null);
    }
  }
}

class _LyricProbeTask {
  _LyricProbeTask(this.key, this.track, this.generation, this.refresh);

  final String key;
  final Track track;
  final int generation;
  final bool refresh;
  final visible = Completer<LyricText?>();
  Timer? timer;

  void complete(LyricText? lyric) {
    timer?.cancel();
    timer = null;
    if (!visible.isCompleted) visible.complete(lyric);
  }
}

class LyricSearchResult extends StatefulWidget {
  const LyricSearchResult({
    super.key,
    required this.track,
    required this.probes,
    required this.onTap,
  });

  final Track track;
  final LyricSearchProbes probes;
  final VoidCallback onTap;

  @override
  State<LyricSearchResult> createState() => _LyricSearchResultState();
}

class _LyricSearchResultState extends State<LyricSearchResult> {
  late Future<LyricText?> _lyric = widget.probes.load(widget.track);

  @override
  void didUpdateWidget(LyricSearchResult oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track != widget.track || oldWidget.probes != widget.probes) {
      _lyric = widget.probes.load(widget.track);
    }
  }

  Widget _badge(String label, {bool prominent = false}) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: prominent
            ? colors.primary.withValues(alpha: .12)
            : colors.onSurface.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        tr(label),
        style: TextStyle(
          fontSize: 11,
          fontWeight: prominent ? FontWeight.w600 : FontWeight.w400,
          color: prominent ? colors.primary : colors.onSurfaceVariant,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final track = widget.track;
    final colors = Theme.of(context).colorScheme;
    final seconds = (track.durationMs ?? 0) ~/ 1000;
    Widget badges(List<Widget> children) => Wrap(
      spacing: 5,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (seconds > 0)
          _badge(
            '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
          ),
        ...children,
      ],
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: MusicTrackRow(
        title: track.title,
        onTap: widget.onTap,
        surface: colors.surfaceContainerLow.withValues(alpha: .7),
        leading: TrackArtwork(
          url: track.artwork,
          size: 52,
          placeholderIcon: Icons.lyrics_outlined,
        ),
        trailing: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: colors.onSurfaceVariant,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              track.artists.isEmpty ? tr('未知歌手') : track.artists.join(' / '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 5),
            FutureBuilder<LyricText?>(
              future: _lyric,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return badges([
                    Text(tr('正在读取歌词类型…'), style: const TextStyle(fontSize: 11)),
                  ]);
                }
                final lyric = snapshot.data;
                if (lyric == null) {
                  return badges([
                    InkWell(
                      onTap: () => setState(() {
                        _lyric = widget.probes.load(track, retry: true);
                      }),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          tr('类型读取失败，点击重试'),
                          style: TextStyle(fontSize: 12, color: colors.primary),
                        ),
                      ),
                    ),
                  ]);
                }
                final lines = lyric.parsedLines ?? [];
                if (lines.isEmpty) return badges([_badge('暂无可用歌词')]);
                final word = lines.any((line) => line.hasWordByWord);
                final timed = lines.any(
                  (line) =>
                      line.startTime > Duration.zero ||
                      (line.lineDuration ?? Duration.zero) > Duration.zero,
                );
                final translation = lines.any(
                  (line) => line.translation?.trim().isNotEmpty == true,
                );
                final roman = lines.any(
                  (line) =>
                      line.romanization?.trim().isNotEmpty == true ||
                      line.romanizationWords.isNotEmpty ||
                      (line.words?.any(
                            (word) => word.romanWord?.trim().isNotEmpty == true,
                          ) ??
                          false),
                );
                final wordRoman = lines.any(
                  (line) =>
                      line.romanizationWords.isNotEmpty ||
                      (line.words?.any(
                            (word) => word.romanWord?.trim().isNotEmpty == true,
                          ) ??
                          false),
                );
                return badges([
                  _badge(word ? '逐字' : (timed ? '逐行' : '纯文本'), prominent: true),
                  _badge(translation ? '翻译' : '无翻译', prominent: translation),
                  _badge(
                    wordRoman ? '逐字罗马音' : (roman ? '罗马音' : '无罗马音'),
                    prominent: roman,
                  ),
                ]);
              },
            ),
          ],
        ),
      ),
    );
  }
}
