import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';

import '../data/model/models.dart';
import '../rust/bridge.dart';
import '../services/quality_resolver.dart';
import '../ui/adaptive/adaptive_sheet.dart';
import 'track_identity_menu.dart';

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
  ),
);

/// Local files have one original quality; this sheet never offers transcoding
/// or sends a local asset to the online quality resolver.
Future<void> showLocalTrackQualityDetails(
  BuildContext context,
  Track track, {
  required Widget playbackDetails,
}) {
  final info = TrackIdentityMenu.load(track);
  return showAppAdaptiveSheet<void>(
    context,
    builder: (context) => AdaptiveSheetBody(
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 22, 24, 12),
              child: Text(
                tr('文件音质'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            FutureBuilder<TrackIdentityMenu>(
              future: info,
              builder: (context, snapshot) {
                final item = snapshot.data?.fileQuality;
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 8,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item?.label ?? tr('文件信息暂不可用')),
                      if (item?.summary != null) Text(item!.summary!),
                    ],
                  ),
                );
              },
            ),
            playbackDetails,
          ],
        ),
      ),
    ),
  );
}

/// Shared playback/download sheet. No leading or selection icons.
class TrackQualityPicker extends StatefulWidget {
  const TrackQualityPicker({
    super.key,
    required this.title,
    required this.load,
    this.selected,
    this.playbackDetails,
  });
  final String title;
  final String? selected;
  final Widget? playbackDetails;
  final Future<(Track, List<TrackQualityChoice>)> Function() load;
  @override
  State<TrackQualityPicker> createState() => _TrackQualityPickerState();
}

class _TrackQualityPickerState extends State<TrackQualityPicker> {
  late Future<(Track, List<TrackQualityChoice>)> _future;
  @override
  void initState() {
    super.initState();
    _future = widget.load();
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
                    child: Text(
                      widget.title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (widget.playbackDetails != null)
                    IconButton.filledTonal(
                      tooltip: tr('播放详情'),
                      onPressed: () => showAppAdaptiveSheet<void>(
                        context,
                        builder: (_) => AdaptiveSheetBody(
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    24,
                                    16,
                                    12,
                                    8,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          tr('播放详情'),
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleLarge,
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: MaterialLocalizations.of(
                                          context,
                                        ).closeButtonTooltip,
                                        onPressed: () =>
                                            Navigator.of(context).pop(),
                                        icon: const Icon(Icons.close_rounded),
                                      ),
                                    ],
                                  ),
                                ),
                                widget.playbackDetails!,
                              ],
                            ),
                          ),
                        ),
                      ),
                      icon: const Icon(Icons.graphic_eq_rounded),
                    ),
                ],
              ),
            ),
            FutureBuilder<(Track, List<TrackQualityChoice>)>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(tr('正在获取音质与大小…')),
                  );
                }
                if (snapshot.hasError) {
                  return Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(tr('音质信息获取失败')),
                        TextButton(
                          onPressed: () => setState(() {
                            _future = widget.load();
                          }),
                          child: Text(tr('重试')),
                        ),
                      ],
                    ),
                  );
                }
                final (track, choices) = snapshot.data!;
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
                Flexible(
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
