import 'dart:convert';

import 'package:flutter/material.dart';

import '../../data/model/models.dart';
import '../../l10n/app_locale.dart';
import '../../rust/bridge.dart';
import '../../widgets/music_track_row.dart';
import '../../widgets/track_artwork.dart';

/// Page-scoped, bounded reads. Parsing and result caching stay in Rust.
class LyricSearchProbes {
  LyricSearchProbes(this.read);

  final Future<LyricText> Function(Track) read;
  final _results = <String, Future<LyricText?>>{};
  final _lanes = List<Future<void>>.generate(3, (_) => Future.value());
  var _nextLane = 0;
  var _disposed = false;

  Future<LyricText?> load(Track track, {bool retry = false}) {
    final key = jsonEncode([track.platform, track.toPluginJson()]);
    if (retry) _results.remove(key);
    return _results.putIfAbsent(key, () {
      final lane = _nextLane++ % _lanes.length;
      final result = _lanes[lane].then((_) async {
        if (_disposed) return null;
        try {
          return await read(track).timeout(const Duration(seconds: 30));
        } catch (_) {
          return null;
        }
      });
      _lanes[lane] = result.then((_) {});
      return result;
    });
  }

  void dispose() => _disposed = true;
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
    final language = [track.raw['language'], track.raw['languageName']]
        .whereType<String>()
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .firstOrNull;
    final seconds = (track.durationMs ?? 0) ~/ 1000;
    final metadata = [
      language ?? tr('语种未知'),
      if (seconds > 0)
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: MusicTrackRow(
        title: track.title,
        maxTitleLines: 2,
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
            const SizedBox(height: 3),
            Text(metadata, style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 7),
            FutureBuilder<LyricText?>(
              future: _lyric,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return Text(
                    tr('正在读取歌词类型…'),
                    style: const TextStyle(fontSize: 11),
                  );
                }
                final lyric = snapshot.data;
                if (lyric == null) {
                  return InkWell(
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
                  );
                }
                final lines = lyric.parsedLines ?? [];
                if (lines.isEmpty) return _badge('暂无可用歌词');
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
                return Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: [
                    _badge(
                      word ? '逐字' : (timed ? '逐行' : '纯文本'),
                      prominent: true,
                    ),
                    _badge(translation ? '翻译' : '无翻译', prominent: translation),
                    _badge(
                      wordRoman ? '逐字罗马音' : (roman ? '罗马音' : '无罗马音'),
                      prominent: roman,
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
