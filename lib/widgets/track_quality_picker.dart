import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';

import '../data/model/models.dart';
import '../rust/bridge.dart';
import '../services/quality_resolver.dart';

Future<(Track, String)?> showTrackQualityPicker(
  BuildContext context,
  Track track, {
  required String title,
  String? selected,
}) => showModalBottomSheet<(Track, String)>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  constraints: const BoxConstraints(maxWidth: 560),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
  ),
  clipBehavior: Clip.antiAlias,
  builder: (_) => TrackQualityPicker(
    title: title,
    selected: selected,
    load: () => RustBridge.instance.qualityChoicesFor(track),
  ),
);

/// Shared playback/download sheet. No leading or selection icons.
class TrackQualityPicker extends StatefulWidget {
  const TrackQualityPicker({
    super.key,
    required this.title,
    required this.load,
    this.selected,
  });
  final String title;
  final String? selected;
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
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 22, 24, 12),
              child: Text(
                widget.title,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Flexible(
              child: FutureBuilder<(Track, List<TrackQualityChoice>)>(
                future: _future,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(tr("正在获取音质与大小…")),
                    );
                  }
                  if (snapshot.hasError) {
                    return Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(tr("音质信息获取失败")),
                          TextButton(
                            onPressed: () => setState(() {
                              _future = widget.load();
                            }),
                            child: Text(tr("重试")),
                          ),
                        ],
                      ),
                    );
                  }
                  final (track, choices) = snapshot.data!;
                  if (choices.isEmpty) {
                    return Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(tr("暂无可用音质")),
                    );
                  }
                  return ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                    itemCount: choices.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 2),
                    itemBuilder: (context, index) {
                      final choice = choices[index];
                      final selected = choice.value == widget.selected;
                      final colors = Theme.of(context).colorScheme;
                      return Semantics(
                        selected: selected,
                        button: true,
                        child: Material(
                          color: selected
                              ? colors.primaryContainer
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () =>
                                Navigator.pop(context, (track, choice.value)),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 16,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      QualityResolver.qualityChoices[choice
                                              .value] ??
                                          choice.value.toUpperCase(),
                                      style: TextStyle(
                                        color: selected
                                            ? colors.onPrimaryContainer
                                            : colors.onSurface,
                                        fontWeight: selected
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  Text(
                                    choice.sizeText.isEmpty
                                        ? tr("大小未知")
                                        : choice.sizeText,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: selected
                                          ? colors.onPrimaryContainer
                                          : colors.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
