import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';

import '../data/model/models.dart';
import '../rust/bridge.dart';
import '../services/quality_resolver.dart';
import '../ui/adaptive/adaptive_sheet.dart';
import 'audio_playback_details.dart';
import 'track_identity_menu.dart';
import 'track_file_quality.dart';

Future<(Track, String)?> showTrackQualityPicker(
  BuildContext context,
  Track track, {
  required String title,
  String? selected,
  Widget? playbackDetails,
}) => showAppAdaptiveSheet<(Track, String)>(
  context,
  builder: (_) => TrackQualityPicker(
    title: title,
    selected: selected,
    playbackDetails: playbackDetails,
    load: () => RustBridge.instance.qualityChoicesFor(track),
    refresh: () => RustBridge.instance.qualityChoicesFor(
      track,
      cachePolicy: CachePolicy.refresh,
    ),
  ),
);

/// Local files have one original quality; this sheet never offers transcoding
/// or sends a local asset to the online quality resolver.
Future<void> showLocalTrackQualityDetails(BuildContext context, Track track) {
  final quality = TrackIdentityMenu.load(track)
      .then((info) => info.fileQualityDetails);
  return showAppAdaptiveSheet<void>(
    context,
    builder: (_) => LocalTrackQualityDetails(quality: quality),
  );
}

/// A local file has one quality. Present its channels and file facts once,
/// without mounting the online playback diagnostics or polling the audio sink.
class LocalTrackQualityDetails extends StatelessWidget {
  const LocalTrackQualityDetails({super.key, required this.quality});

  final Future<TrackFileQuality?> quality;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return AdaptiveSheetBody(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr('文件音质'), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            FutureBuilder<TrackFileQuality?>(
              future: quality,
              builder: (context, snapshot) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  TrackFileQualityCard(
                    showHeading: false,
                    quality: snapshot.data,
                    loading: snapshot.connectionState != ConnectionState.done,
                  ),
                  if ((snapshot.data?.channels ?? 0) > 0) ...[
                    const SizedBox(height: 16),
                    TrackChannelCard(channels: snapshot.data!.channels!),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared playback/download sheet. No leading or selection icons.
class TrackQualityPicker extends StatefulWidget {
  const TrackQualityPicker({
    super.key,
    required this.title,
    required this.load,
    this.refresh,
    this.selected,
    this.playbackDetails,
  });
  final String title;
  final String? selected;
  final Widget? playbackDetails;
  final Future<(Track, List<TrackQualityChoice>)> Function() load;
  final Future<(Track, List<TrackQualityChoice>)> Function()? refresh;
  @override
  State<TrackQualityPicker> createState() => _TrackQualityPickerState();
}

class _TrackQualityPickerState extends State<TrackQualityPicker> {
  late Future<(Track, List<TrackQualityChoice>)> _future;
  (Track, List<TrackQualityChoice>)? _lastResult;
  int _generation = 0;
  bool _loading = true;
  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<(Track, List<TrackQualityChoice>)> _load({
    bool refresh = false,
  }) async {
    final generation = ++_generation;
    try {
      final result = await (refresh
          ? widget.refresh ?? widget.load
          : widget.load)();
      if (mounted && generation == _generation) _lastResult = result;
      return result;
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  void _refresh() {
    if (_loading) return;
    setState(() {
      _loading = true;
      _future = _load(refresh: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return AdaptiveSheetBody(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 22, 24, 12),
              child: Row(
                children: [
                  Expanded(
                    child: widget.refresh == null
                        ? Text(
                            widget.title,
                            style: Theme.of(context).textTheme.titleLarge,
                          )
                        : Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: Semantics(
                              hint: tr('刷新'),
                              child: TextButton(
                                onPressed: _loading ? null : _refresh,
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  alignment: AlignmentDirectional.centerStart,
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  splashFactory: NoSplash.splashFactory,
                                  overlayColor: Colors.transparent,
                                  foregroundColor: Theme.of(context)
                                      .colorScheme
                                      .onSurface,
                                  disabledForegroundColor: Theme.of(context)
                                      .colorScheme
                                      .onSurface,
                                  textStyle: Theme.of(context)
                                      .textTheme
                                      .titleLarge,
                                ),
                                child: Text(widget.title),
                              ),
                            ),
                          ),
                  ),
                  if (widget.playbackDetails != null)
                    IconButton.filledTonal(
                      tooltip: tr('播放详情'),
                      onPressed: () => showAudioPlaybackDetails(
                        context,
                        details: widget.playbackDetails!,
                      ),
                      icon: const Icon(Icons.graphic_eq_rounded),
                    ),
                ],
              ),
            ),
            FutureBuilder<(Track, List<TrackQualityChoice>)>(
              future: _future,
              builder: (context, snapshot) {
                final result = snapshot.data ?? _lastResult;
                if (snapshot.connectionState != ConnectionState.done &&
                    result == null) {
                  return Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(tr('正在获取音质与大小…')),
                  );
                }
                if (snapshot.hasError && result == null) {
                  return Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(tr('音质信息获取失败')),
                        TextButton(onPressed: _refresh, child: Text(tr('重试'))),
                      ],
                    ),
                  );
                }
                final (track, choices) = result!;
                if (choices.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(tr('暂无可用音质')),
                  );
                }
                // A quality set is bounded; the title and every choice share
                // one scroll owner, including very short keyboard viewports.
                return Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                  child: Column(
                    children: [
                      if (snapshot.connectionState != ConnectionState.done)
                        const LinearProgressIndicator(),
                      if (snapshot.hasError)
                        TextButton(onPressed: _refresh, child: Text(tr('重试'))),
                      for (final choice in choices) _choice(track, choice),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _choice(Track track, TrackQualityChoice choice) {
    final colors = Theme.of(context).colorScheme;
    final selected = widget.selected == choice.value;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? colors.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.pop(context, (track, choice.value)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: Row(
              children: [
                Expanded(
                  flex: 2,
                  child: Text(
                    QualityResolver.qualityChoices[choice.value] ??
                        choice.value.toUpperCase(),
                    style: TextStyle(
                      color: selected
                          ? colors.onPrimaryContainer
                          : colors.onSurface,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    choice.sizeText.isEmpty ? tr('大小未知') : choice.sizeText,
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontSize: 13,
                      color: selected
                          ? colors.onPrimaryContainer
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
