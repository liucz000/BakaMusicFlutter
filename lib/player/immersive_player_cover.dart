import 'package:flutter/material.dart';

import '../widgets/track_artwork.dart';

class ImmersivePlayerCover extends StatelessWidget {
  const ImmersivePlayerCover({super.key, this.artworkUrl});

  final String? artworkUrl;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: LayoutBuilder(
      builder: (context, bounds) => Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.hardEdge,
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              height: bounds.maxWidth.clamp(0.0, bounds.maxHeight),
              width: bounds.maxWidth,
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.white, Colors.white, Colors.transparent],
                  stops: [0, .45, 1],
                ).createShader(rect),
                child: TrackArtwork(
                  url: artworkUrl,
                  size: bounds.maxWidth,
                  radius: 0,
                ),
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x66000000), Colors.transparent],
                stops: [0, .4],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
