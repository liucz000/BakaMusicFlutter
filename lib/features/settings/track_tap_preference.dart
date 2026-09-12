import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../services/player_service.dart';
import 'compact_dropdown_preference.dart';

/// Embedded below audio quality in the shared playback settings card.
class TrackTapPreference extends StatefulWidget {
  const TrackTapPreference({
    super.key,
    required this.behavior,
    required this.onChanged,
    required this.onError,
  });

  final ValueListenable<TrackTapBehavior> behavior;
  final Future<void> Function(TrackTapBehavior) onChanged;
  final ValueChanged<Object> onError;

  @override
  State<TrackTapPreference> createState() => _TrackTapPreferenceState();
}

class _TrackTapPreferenceState extends State<TrackTapPreference> {
  bool _saving = false;

  Future<void> _select(int index) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.onChanged(TrackTapBehavior.values[index]);
    } catch (error) {
      if (mounted) widget.onError(error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return ValueListenableBuilder<TrackTapBehavior>(
      valueListenable: widget.behavior,
      builder: (context, behavior, _) => CompactDropdownPreference(
        title: tr('点击歌曲时'),
        summary: behavior == TrackTapBehavior.playList
            ? tr('替换当前播放队列')
            : tr('保留队列，加入并播放'),
        valueLabel: behavior == TrackTapBehavior.playList
            ? tr('整个列表')
            : tr('仅此歌曲'),
        items: [
          MiuixDropdownItem(
            text: tr('播放整个列表'),
            selected: behavior == TrackTapBehavior.playList,
            onClick: () => _select(TrackTapBehavior.playList.index),
          ),
          MiuixDropdownItem(
            text: tr('仅加入并播放该歌曲'),
            selected: behavior == TrackTapBehavior.playSingle,
            onClick: () => _select(TrackTapBehavior.playSingle.index),
          ),
        ],
        enabled: !_saving,
      ),
    );
  }
}
