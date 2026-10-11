import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../player/artwork_network.dart';

/// One artwork treatment across search, mini player and now playing.
class TrackArtwork extends StatelessWidget {
  const TrackArtwork({
    super.key,
    this.url,
    this.size = 48,
    this.radius = 12,
    this.placeholderLabel,
    this.placeholderIcon,
  });
  final String? url;
  final String? placeholderLabel;
  final IconData? placeholderIcon;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    final uri = Uri.tryParse(url ?? '');
    final localFile = uri != null && isLocalArtworkUri(uri)
        ? File.fromUri(uri)
        : null;
    final placeholder = ColoredBox(
      color: colors.surfaceContainer,
      child: Center(
        child:
            placeholderLabel?.trim().isNotEmpty == true &&
                placeholderIcon == null
            ? Padding(
                padding: const EdgeInsets.all(8),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    placeholderLabel!.characters
                        .where((c) => !'「」『』《》〈〉“”‘’()[]（） '.contains(c))
                        .take(2)
                        .join()
                        .toUpperCase(),
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: size * .32,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariantSummary,
                    ),
                  ),
                ),
              )
            : Icon(
                placeholderIcon ?? Icons.music_note_rounded,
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
            : localFile != null
            ? Image(
                image: ResizeImage.resizeIfNeeded(
                  (size * MediaQuery.devicePixelRatioOf(context)).round(),
                  null,
                  LocalArtworkFileImage(localFile),
                ),
                key: ValueKey(url),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => placeholder,
              )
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

class LocalArtworkFileImage extends FileImage {
  const LocalArtworkFileImage(super.file);

  @override
  ImageStreamCompleter loadImage(FileImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
        codec: _decode(key, decode),
        scale: key.scale,
      );

  Future<ui.Codec> _decode(FileImage key, ImageDecoderCallback decode) async {
    try {
      final bytes = await fetchArtworkBytes(key.file.uri.toString());
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      PaintingBinding.instance.imageCache.evict(key);
      rethrow;
    }
  }
}
