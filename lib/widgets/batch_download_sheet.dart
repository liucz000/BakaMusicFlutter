import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../data/model/models.dart';
import '../download/download_service.dart';
import '../services/quality_resolver.dart';
import 'track_artwork.dart';

typedef BatchTrackLoader = Future<List<Track>> Function(
  bool Function() cancelled,
);

Future<void> showBatchDownloadSheet(
  BuildContext context, {
  required BatchTrackLoader load,
}) async {
  final result = await showModalBottomSheet<(List<Track>, String)>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    backgroundColor: MiuixTheme.of(context).colors.surface,
    shape: const RoundedSuperellipseBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    clipBehavior: Clip.antiAlias,
    builder: (_) => BatchDownloadSheet(load: load),
  );
  if (result == null || !context.mounted) return;
  final batch = DownloadService.instance.enqueueBatch(
    result.$1,
    quality: result.$2,
  );
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        '${tr("已加入 {0} 首 · 跳过 {1} 首重复任务", [batch.queued, batch.skipped])}'
        '${batch.failed == 0 ? '' : tr(' · {0} 首入队失败', [batch.failed])}',
      ),
    ),
  );
}

/// Selection and presentation only; media resolution uses the existing native
/// plugin bridge and download queue, respecting the missing-quality setting.
class BatchDownloadSheet extends StatefulWidget {
  const BatchDownloadSheet({super.key, required this.load});
  final BatchTrackLoader load;

  @override
  State<BatchDownloadSheet> createState() => _BatchDownloadSheetState();
}

class _BatchDownloadSheetState extends State<BatchDownloadSheet> {
  List<Track>? _tracks;
  final _selected = <int>{};
  Object? _error;
  String _quality = QualityResolver.defaultPreferredQuality;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final tracks = await widget.load(() => !mounted);
      if (!mounted) return;
      setState(() {
        _tracks = tracks.where((track) => track.platform != '本地').toList();
        _selected.addAll(List.generate(_tracks!.length, (i) => i));
      });
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .8,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 32,
                  height: 4,
                  decoration: BoxDecoration(
                    color: MiuixTheme.of(context).colors.onSurfaceVariantSummary
                        .withValues(alpha: .25),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: MiuixText(
                      tr("批量下载"),
                      color: MiuixTheme.of(context).colors.onSurface,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Tooltip(
                    message: tr("关闭"),
                    child: MiuixIconButton(
                      onPressed: () => Navigator.pop(context),
                      backgroundColor: MiuixTheme.of(context)
                          .colors
                          .surfaceContainer,
                      child: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_error != null)
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(tr("歌单加载失败，尚未加入下载队列")),
                        const SizedBox(height: 16),
                        MiuixTextButton(tr("重试"), onPressed: _load),
                      ],
                    ),
                  ),
                )
              else if (_tracks == null)
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        MiuixCircularProgressIndicator(),
                        SizedBox(height: 16),
                        Text(tr("正在加载完整歌单…")),
                      ],
                    ),
                  ),
                )
              else if (_tracks!.isEmpty)
                Expanded(child: Center(child: Text(tr("暂无可下载歌曲（已跳过本地歌曲）"))))
              else ...[
                BakaCard(
                  child: MiuixWindowDropdownPreference(
                    title: tr("下载音质"),
                    items: QualityResolver.qualityChoices.values.toList(),
                    selectedIndex: QualityResolver.qualityChoices.keys
                        .toList()
                        .indexOf(_quality),
                    onSelectedIndexChange: (index) => setState(
                      () => _quality = QualityResolver.qualityChoices.keys
                          .elementAt(index),
                    ),
                  ),
                ),
                MiuixBasicComponent(
                  insideMargin: const EdgeInsets.symmetric(vertical: 14),
                  title: tr("已选 {0} / {1} 首", [
                    _selected.length,
                    _tracks!.length,
                  ]),
                  onClick: _toggleAll,
                  endActions: [
                    MiuixText(
                      tr("全选"),
                      color: MiuixTheme.of(context).colors.onSurface,
                      fontSize: 14,
                    ),
                    const SizedBox(width: 10),
                    MiuixCheckbox(
                      value: _selected.isEmpty
                          ? false
                          : _selected.length == _tracks!.length
                          ? true
                          : null,
                      onChanged: (_) => _toggleAll(),
                    ),
                  ],
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    itemCount: _tracks!.length,
                    itemBuilder: (context, i) => MiuixBasicComponent(
                      insideMargin: const EdgeInsets.symmetric(vertical: 10),
                      startAction: Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: TrackArtwork(
                          url: _tracks![i].artwork,
                          size: 44,
                          radius: 8,
                        ),
                      ),
                      content: [
                        Text(
                          _tracks![i].title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            color: MiuixTheme.of(context).colors.onSurface,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _tracks![i].artists.join(' / '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: MiuixTheme.of(context)
                                .colors
                                .onSurfaceVariantSummary,
                          ),
                        ),
                      ],
                      onClick: () => _toggleTrack(i),
                      endActions: [
                        MiuixCheckbox(
                          value: _selected.contains(i),
                          onChanged: (_) => _toggleTrack(i),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                MiuixButton(
                  colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                  minHeight: 50,
                  onPressed: _selected.isEmpty
                      ? null
                      : () => Navigator.pop(context, (
                          [
                            for (var i = 0; i < _tracks!.length; i++)
                              if (_selected.contains(i)) _tracks![i],
                          ],
                          _quality,
                        )),
                  child: MiuixText(tr("下载 {0} 首", [_selected.length])),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _toggleAll() => setState(() {
    final allSelected = _selected.length == _tracks!.length;
    _selected.clear();
    if (!allSelected) {
      _selected.addAll(List.generate(_tracks!.length, (i) => i));
    }
  });

  void _toggleTrack(int index) => setState(() {
    _selected.contains(index) ? _selected.remove(index) : _selected.add(index);
  });
}
