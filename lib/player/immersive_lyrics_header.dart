import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import '../widgets/track_artwork.dart';
import 'scrolling_song_title.dart';

/// Portrait lyric-sheet geometry from the Apple Music 7.0.3 reference.
/// This travels with the retained lyric page, outside its fade/blur mask.
class ImmersiveLyricsHeader extends StatelessWidget {
  const ImmersiveLyricsHeader({
    super.key,
    required this.title,
    required this.artist,
    required this.onShowCover,
    required this.favorite,
    this.artworkUrl,
    this.onFavorite,
    this.onMore,
  });

  final String title;
  final String artist;
  final String? artworkUrl;
  final bool favorite;
  final VoidCallback onShowCover;
  final VoidCallback? onFavorite;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 32, end: 16),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              key: const ValueKey('immersive-lyrics-show-cover'),
              onTap: onShowCover,
              borderRadius: BorderRadius.circular(5),
              child: Semantics(
                button: true,
                child: Row(
                  children: [
                    ExcludeSemantics(
                      child: TrackArtwork(url: artworkUrl, size: 60, radius: 5),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ScrollingSongTitle(
                            title,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w500,
                              color: Color(0xf0ffffff),
                            ),
                          ),
                          ScrollingSongTitle(
                            artist,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w400,
                              color: Color(0x73ffffff),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          _action(
            key: const ValueKey('immersive-lyrics-favorite'),
            label: favorite ? tr('取消收藏') : tr('收藏歌曲'),
            onPressed: onFavorite,
            favorite: favorite,
            padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 8, 16),
          ),
          _action(
            key: const ValueKey('immersive-lyrics-more'),
            label: tr('歌曲选项'),
            onPressed: onMore,
            padding: const EdgeInsetsDirectional.fromSTEB(0, 16, 16, 16),
          ),
        ],
      ),
    );
  }

  Widget _action({
    required Key key,
    required String label,
    required VoidCallback? onPressed,
    required EdgeInsetsGeometry padding,
    bool? favorite,
  }) => Semantics(
    button: true,
    enabled: onPressed != null,
    toggled: favorite,
    label: label,
    child: Tooltip(
      message: label,
      child: InkWell(
        key: key,
        onTap: onPressed,
        borderRadius: BorderRadius.circular(30),
        excludeFromSemantics: true,
        child: Padding(
          padding: padding,
          child: CustomPaint(
            size: const Size.square(28),
            painter: _HeaderActionPainter(
              favorite: favorite,
              enabled: onPressed != null,
            ),
          ),
        ),
      ),
    ),
  );
}

class _HeaderActionPainter extends CustomPainter {
  const _HeaderActionPainter({required this.favorite, required this.enabled});
  final bool? favorite;
  final bool enabled;

  @override
  void paint(Canvas canvas, Size size) {
    final color = enabled ? const Color(0xf0ffffff) : const Color(0x14ffffff);
    final paint = Paint()
      ..color = color.withValues(
        alpha: enabled ? (favorite == null ? .18 : .19) : .08,
      );
    if (favorite != true) {
      canvas.drawCircle(const Offset(14, 14), 14, paint);
    }
    paint.color = color;
    if (favorite == null) {
      paint.color = color.withValues(alpha: color.a * .9);
      for (final y in [8.0, 14.0, 20.0]) {
        canvas.drawCircle(Offset(14, y), 2, paint);
      }
      return;
    }
    canvas.drawPath(favorite! ? _selected : _star, paint);
  }

  static final _star = Path()
    ..moveTo(9.225, 20.866)
    ..cubicTo(9.421, 21.017, 9.638, 21.072, 9.876, 21.034)
    ..cubicTo(10.114, 20.995, 10.364, 20.88, 10.626, 20.688)
    ..lineTo(14.075, 18.152)
    ..lineTo(17.521, 20.688)
    ..cubicTo(17.785, 20.88, 18.036, 20.995, 18.274, 21.034)
    ..cubicTo(18.512, 21.072, 18.729, 21.017, 18.925, 20.866)
    ..cubicTo(19.119, 20.72, 19.236, 20.529, 19.277, 20.292)
    ..cubicTo(19.318, 20.055, 19.286, 19.785, 19.182, 19.482)
    ..lineTo(17.818, 15.435)
    ..lineTo(21.294, 12.94)
    ..cubicTo(21.561, 12.751, 21.747, 12.549, 21.854, 12.335)
    ..cubicTo(21.962, 12.121, 21.975, 11.897, 21.896, 11.665)
    ..cubicTo(21.818, 11.435, 21.673, 11.264, 21.461, 11.152)
    ..cubicTo(21.25, 11.041, 20.982, 10.987, 20.658, 10.992)
    ..lineTo(16.396, 11.022)
    ..lineTo(15.101, 6.948)
    ..cubicTo(15, 6.636, 14.865, 6.397, 14.694, 6.23)
    ..cubicTo(14.523, 6.064, 14.317, 5.981, 14.075, 5.981)
    ..cubicTo(13.834, 5.981, 13.627, 6.064, 13.457, 6.23)
    ..cubicTo(13.286, 6.397, 13.15, 6.636, 13.05, 6.948)
    ..lineTo(11.754, 11.022)
    ..lineTo(7.489, 10.992)
    ..cubicTo(7.167, 10.987, 6.901, 11.041, 6.689, 11.152)
    ..cubicTo(6.477, 11.264, 6.332, 11.434, 6.255, 11.662)
    ..cubicTo(6.175, 11.894, 6.189, 12.118, 6.298, 12.333)
    ..cubicTo(6.406, 12.549, 6.592, 12.751, 6.856, 12.94)
    ..lineTo(10.333, 15.435)
    ..lineTo(8.969, 19.482)
    ..cubicTo(8.864, 19.785, 8.833, 20.055, 8.875, 20.292)
    ..cubicTo(8.917, 20.529, 9.034, 20.72, 9.225, 20.866)
    ..close()
    ..moveTo(10.808, 18.692)
    ..cubicTo(10.799, 18.683, 10.797, 18.666, 10.804, 18.641)
    ..lineTo(11.994, 15.394)
    ..cubicTo(12.048, 15.246, 12.079, 15.119, 12.086, 15.015)
    ..cubicTo(12.093, 14.91, 12.066, 14.815, 12.006, 14.729)
    ..cubicTo(11.945, 14.644, 11.844, 14.554, 11.703, 14.461)
    ..lineTo(8.832, 12.53)
    ..cubicTo(8.807, 12.516, 8.797, 12.501, 8.801, 12.485)
    ..cubicTo(8.804, 12.474, 8.822, 12.468, 8.856, 12.468)
    ..lineTo(12.308, 12.588)
    ..cubicTo(12.547, 12.595, 12.724, 12.561, 12.838, 12.485)
    ..cubicTo(12.952, 12.41, 13.04, 12.256, 13.101, 12.024)
    ..lineTo(14.044, 8.702)
    ..cubicTo(14.051, 8.672, 14.062, 8.657, 14.075, 8.657)
    ..cubicTo(14.089, 8.657, 14.099, 8.672, 14.106, 8.702)
    ..lineTo(15.049, 12.024)
    ..cubicTo(15.111, 12.256, 15.199, 12.41, 15.314, 12.485)
    ..cubicTo(15.429, 12.561, 15.606, 12.595, 15.846, 12.588)
    ..lineTo(19.301, 12.468)
    ..cubicTo(19.333, 12.468, 19.35, 12.474, 19.353, 12.485)
    ..cubicTo(19.357, 12.499, 19.347, 12.514, 19.322, 12.53)
    ..lineTo(16.447, 14.464)
    ..cubicTo(16.306, 14.558, 16.206, 14.647, 16.146, 14.733)
    ..cubicTo(16.087, 14.818, 16.06, 14.913, 16.066, 15.016)
    ..cubicTo(16.072, 15.12, 16.102, 15.246, 16.157, 15.394)
    ..lineTo(17.346, 18.641)
    ..cubicTo(17.353, 18.666, 17.352, 18.683, 17.343, 18.692)
    ..cubicTo(17.336, 18.701, 17.32, 18.698, 17.295, 18.682)
    ..lineTo(14.574, 16.542)
    ..cubicTo(14.383, 16.394, 14.216, 16.32, 14.075, 16.32)
    ..cubicTo(13.934, 16.32, 13.768, 16.394, 13.576, 16.542)
    ..lineTo(10.855, 18.682)
    ..cubicTo(10.83, 18.698, 10.814, 18.701, 10.808, 18.692)
    ..close();

  static final _selected = Path()
    ..moveTo(14, 0)
    ..cubicTo(21.732, 0, 28, 6.268, 28, 14)
    ..cubicTo(28, 21.732, 21.732, 28, 14, 28)
    ..cubicTo(6.268, 28, 0, 21.732, 0, 14)
    ..cubicTo(0, 6.268, 6.268, 0, 14, 0)
    ..close()
    ..moveTo(14.077, 5.797)
    ..cubicTo(13.66, 5.797, 13.66, 5.797, 13.367, 6.077)
    ..cubicTo(13.074, 6.358, 13.074, 6.358, 12.909, 6.875)
    ..lineTo(11.649, 10.844)
    ..lineTo(7.496, 10.811)
    ..cubicTo(6.969, 10.804, 6.969, 10.804, 6.609, 10.996)
    ..cubicTo(6.249, 11.187, 6.249, 11.187, 6.114, 11.58)
    ..cubicTo(5.975, 11.979, 5.975, 11.979, 6.158, 12.347)
    ..cubicTo(6.341, 12.715, 6.341, 12.715, 6.778, 13.029)
    ..lineTo(10.161, 15.455)
    ..lineTo(8.832, 19.393)
    ..cubicTo(8.66, 19.893, 8.66, 19.893, 8.734, 20.296)
    ..cubicTo(8.807, 20.699, 8.807, 20.699, 9.134, 20.95)
    ..cubicTo(9.472, 21.208, 9.472, 21.208, 9.877, 21.147)
    ..cubicTo(10.283, 21.085, 10.283, 21.085, 10.718, 20.765)
    ..lineTo(14.077, 18.295)
    ..lineTo(17.428, 20.765)
    ..cubicTo(17.868, 21.085, 17.868, 21.085, 18.273, 21.147)
    ..cubicTo(18.679, 21.208, 18.679, 21.208, 19.016, 20.95)
    ..cubicTo(19.349, 20.699, 19.349, 20.699, 19.42, 20.296)
    ..cubicTo(19.49, 19.893, 19.49, 19.893, 19.318, 19.393)
    ..lineTo(17.989, 15.455)
    ..lineTo(21.372, 13.029)
    ..cubicTo(21.814, 12.715, 21.814, 12.715, 21.995, 12.35)
    ..cubicTo(22.176, 11.985, 22.176, 11.985, 22.036, 11.585)
    ..cubicTo(21.901, 11.187, 21.901, 11.187, 21.542, 10.996)
    ..cubicTo(21.182, 10.804, 21.182, 10.804, 20.649, 10.811)
    ..lineTo(16.502, 10.844)
    ..lineTo(15.241, 6.875)
    ..cubicTo(15.076, 6.358, 15.076, 6.358, 14.783, 6.077)
    ..cubicTo(14.49, 5.797, 14.49, 5.797, 14.077, 5.797)
    ..close();

  @override
  bool shouldRepaint(_HeaderActionPainter oldDelegate) =>
      favorite != oldDelegate.favorite || enabled != oldDelegate.enabled;
}
