import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../data/model/music_comment.dart';
import '../../l10n/app_locale.dart';
import '../../player/artwork_network.dart';

/// Comment attachments share artwork transport, workspace policy and byte limits.
class CommentImages extends StatelessWidget {
  const CommentImages({super.key, required this.images});

  final List<MusicCommentImage> images;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.maxWidth.clamp(0.0, 112.0);
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final image in images)
            SizedBox.square(
              dimension: size,
              child: Tooltip(
                message: tr('查看图片'),
                child: Semantics(
                  button: true,
                  label: tr('查看图片'),
                  child: Material(
                    clipBehavior: Clip.antiAlias,
                    borderRadius: BorderRadius.circular(8),
                    child: InkWell(
                      onTap: () => showDialog<void>(
                        context: context,
                        builder: (context) => Dialog(
                          insetPadding: const EdgeInsets.all(16),
                          clipBehavior: Clip.antiAlias,
                          child: SizedBox.expand(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                InteractiveViewer(
                                  minScale: 1,
                                  maxScale: 5,
                                  child: _CommentImage(
                                    url: image.url,
                                    fallbackUrl: image.thumbnailUrl,
                                    preview: true,
                                  ),
                                ),
                                PositionedDirectional(
                                  top: 8,
                                  end: 8,
                                  child: IconButton.filledTonal(
                                    tooltip: tr('关闭'),
                                    onPressed: () =>
                                        Navigator.of(context).pop(),
                                    icon: const Icon(Icons.close_rounded),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      child: _CommentImage(
                        url: image.thumbnailUrl ?? image.url,
                        fallbackUrl: image.thumbnailUrl == null
                            ? null
                            : image.url,
                        preview: false,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _CommentImage extends StatefulWidget {
  const _CommentImage({
    required this.url,
    this.fallbackUrl,
    required this.preview,
  });
  final String url;
  final String? fallbackUrl;
  final bool preview;

  @override
  State<_CommentImage> createState() => _CommentImageState();
}

class _CommentImageState extends State<_CommentImage> {
  String? _scope;
  Future<Uint8List>? _bytes;

  Future<Uint8List> _load() async {
    final url = widget.url;
    final fallback = widget.fallbackUrl;
    final scope = artworkCacheKey(url);
    try {
      return await fetchArtworkBytesCached(url);
    } catch (_) {
      // Revocation retires this entire attempt, including its fallback.
      if (artworkCacheKey(url) != scope ||
          fallback == null ||
          fallback == url) {
        rethrow;
      }
      return fetchArtworkBytesCached(fallback);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: artworkEpoch,
    builder: (context, _, _) => _buildImage(context),
  );

  Widget _buildImage(BuildContext context) {
    final scope =
        '${artworkCacheKey(widget.url)}|${widget.fallbackUrl == null ? '' : artworkCacheKey(widget.fallbackUrl!)}';
    if (_scope != scope) {
      _scope = scope;
      _bytes = _load();
    }
    return FutureBuilder<Uint8List>(
      key: ValueKey(scope),
      future: _bytes,
      initialData:
          peekArtworkBytes(widget.url) ?? peekArtworkBytes(widget.fallbackUrl),
      builder: (context, snapshot) {
        Widget placeholder({required bool failed}) => ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Center(
            child: Icon(
              failed ? Icons.broken_image_outlined : Icons.image_outlined,
              semanticLabel: failed ? tr('图片加载失败') : null,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        );
        if (!snapshot.hasData) {
          return placeholder(failed: snapshot.hasError);
        }
        // Fit the full aspect ratio inside a bounded decode. Supplying both
        // dimensions with exact resizing would distort wide/tall originals.
        final decodeSize = widget.preview ? 2048 : 384;
        return Image(
          image: ResizeImage(
            MemoryImage(snapshot.data!),
            width: decodeSize,
            height: decodeSize,
            policy: ResizeImagePolicy.fit,
          ),
          fit: widget.preview ? BoxFit.contain : BoxFit.cover,
          errorBuilder: (_, _, _) => placeholder(failed: true),
        );
      },
    );
  }
}
