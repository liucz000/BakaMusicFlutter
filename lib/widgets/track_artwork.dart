import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../player/artwork_network.dart';

/// One artwork treatment across search, mini player and now playing.
class TrackArtwork extends StatelessWidget {
  const TrackArtwork({super.key, this.url, this.size = 48, this.radius = 12});
  final String? url;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    final placeholder = ColoredBox(
      color: colors.surfaceContainer,
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          size: size * .42,
          color: colors.onSurfaceVariantSummary,
        ),
      ),
    );
    return SizedBox.square(
      dimension: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: url == null || url!.isEmpty
            ? placeholder
            : FutureBuilder(
                initialData: peekArtworkBytes(url),
                future: fetchArtworkBytesCached(url!),
                builder: (context, snapshot) => snapshot.hasData
                    ? Image.memory(
                        snapshot.data!,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        cacheWidth:
                            (size * MediaQuery.devicePixelRatioOf(context))
                                .round(),
                        errorBuilder: (_, _, _) => placeholder,
                      )
                    : placeholder,
              ),
      ),
    );
  }
}
