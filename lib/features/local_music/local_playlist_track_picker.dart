import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../services/local_library_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/shell/workspace_page_scaffold.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import 'local_track_list.dart';

/// Select several indexed local tracks and append them atomically to a playlist.
class LocalPlaylistTrackPicker extends StatefulWidget {
  const LocalPlaylistTrackPicker({
    super.key,
    required this.library,
    required this.playlist,
  });

  final LocalLibraryService library;
  final LocalPlaylist playlist;

  @override
  State<LocalPlaylistTrackPicker> createState() =>
      _LocalPlaylistTrackPickerState();
}

class _LocalPlaylistTrackPickerState extends State<LocalPlaylistTrackPicker> {
  static const _selectionLimit = 1000;
  final _selected = <String, ({String trackId, String assetId})>{};
  bool _busy = false;
  bool _failed = false;

  void _toggle(LocalMetadataEntry entry) {
    if (_busy) return;
    final assetId = entry.asset.id;
    setState(() {
      if (_selected.containsKey(assetId)) {
        _selected.remove(assetId);
      } else if (_selected.length < _selectionLimit) {
        _selected[assetId] = (trackId: entry.asset.trackId, assetId: assetId);
      }
      _failed = false;
    });
  }

  Future<void> _add() async {
    if (_busy || _selected.isEmpty) return;
    final route = ModalRoute.of(context);
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final added = await widget.library.addPlaylistTracks(
        widget.playlist.id,
        _selected.values.toList(growable: false),
      );
      if (mounted && route?.isCurrent == true) {
        Navigator.of(context).pop(added);
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ThemeWallpaper(
    child: WorkspacePageScaffold(
      title: tr('添加歌曲'),
      subtitle: widget.playlist.title,
      secondary: true,
      topBar: WallpaperSmallTopAppBar(
        title: tr('添加歌曲'),
        navigationIcon: IconButton(
          tooltip: tr('返回'),
          onPressed: _busy ? null : () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back),
        ),
      ),
      content: (padding) => AdaptivePageBody(
        padding: padding,
        builder: (context, insets) => Column(
          children: [
            Expanded(
              child: LocalTrackList(
                library: widget.library,
                source: null,
                allSources: true,
                onPlay: (_) async {},
                selectedAssetIds: _selected.keys.toSet(),
                onSelectTrack: _toggle,
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, insets.bottom + 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tr('已选 {0} 首，最多 1000 首', [_selected.length]),
                    textAlign: TextAlign.center,
                  ),
                  if (_failed)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        tr('添加歌曲失败，请重试。'),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _busy || _selected.isEmpty ? null : _add,
                    icon: _busy
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.playlist_add_rounded),
                    label: Text(
                      tr('添加到“{0}”', [widget.playlist.title]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
