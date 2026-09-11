// Device smoke target: flutter run -t tool/native_lyric_preview.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/lyric/karaoke_text.dart';
import 'package:baka_music/lyric/native_lyric_text.dart'
    show NativeLyricViewport;
import 'package:baka_music/desktop_lyrics/desktop_lyric_overlay.dart';

@pragma('vm:entry-point')
void desktopLyricsMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DesktopLyricOverlay());
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  const MethodChannel('cc.baka.music/native_lyrics')
      .setMethodCallHandler((call) async {
        if (call.method == 'renderError') throw StateError('${call.arguments}');
      });
  runApp(const MaterialApp(home: NativeLyricsPreview()));
}

class NativeLyricsPreview extends StatefulWidget {
  const NativeLyricsPreview({super.key});
  @override
  State<NativeLyricsPreview> createState() => _PreviewState();
}

class _PreviewState extends State<NativeLyricsPreview>
    with SingleTickerProviderStateMixin {
  final position = ValueNotifier(Duration.zero);
  late final AnimationController controller =
      AnimationController(vsync: this, duration: const Duration(seconds: 8))
        ..addListener(
          () => position.value = Duration(
            microseconds: (controller.value * 8000000).round(),
          ),
        );
  bool visible = true;
  bool overlay = false;
  static const desktop = MethodChannel('cc.baka.music/desktop_lyrics');
  Future<void> toggleOverlay() async {
    overlay = !overlay;
    if (!overlay) {
      await desktop.invokeMethod<void>('hide');
      return;
    }
    desktop.setMethodCallHandler((call) async {
      if (call.method == 'error') throw StateError('${call.arguments}');
    });
    final settings = {'enabled': true, 'romanization': true, 'fontSize': 24.0};
    await desktop.invokeMethod<void>('show', settings);
    await desktop.invokeMethod<void>('settings', settings);
    await desktop.invokeMethod<void>('document', {
      'title': 'Native lyrics',
      'lines': [
        {
          'time': 0.0,
          'endTime': 8.0,
          'lrc': '私の居ない将来に',
          'translation': '请代替我',
          'romanization': 'wa ta shi no i na i sho u ra i ni',
          'hasWordTimeline': true,
          'words': [
            {'text': '私の居ない将来に', 'startTime': 0.0, 'endTime': 8.0},
          ],
        },
      ],
    });
    await desktop.invokeMethod<void>('snapshot', {
      'position': 4000.0,
      'speed': 0.0,
      'duration': 8000.0,
      'playing': true,
    });
  }

  LyricWord word(
    String text,
    int start,
    int length, {
    List<LyricWord> ruby = const [],
  }) => LyricWord(
    text: text,
    startTime: Duration(milliseconds: start),
    duration: Duration(milliseconds: length),
    ruby: ruby,
  );
  @override
  void dispose() {
    controller.dispose();
    position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xff17191c),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: NativeLyricViewport(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 20),
              if (visible) ...[
                const NativePlainLyric(
                  'wa ta shi no i na i sho u ra i ni',
                  style: TextStyle(fontSize: 19.6, color: Color(0xff9ca7b0)),
                ),
                KaraokeText(
                  line: LyricLine(
                    startTime: Duration.zero,
                    text: '私の居ない将来に',
                    words: [word('私の居ない将来に', 0, 8000)],
                  ),
                  position: position,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w600,
                  ),
                  dimColor: const Color(0x668be3bf),
                  brightColor: const Color(0xff8be3bf),
                ),
                const NativePlainLyric(
                  '请代替我',
                  style: TextStyle(fontSize: 22.4, color: Color(0xff8be3bf)),
                ),
                const SizedBox(height: 32),
                KaraokeText(
                  line: LyricLine(
                    startTime: Duration.zero,
                    text: '日本語の歌詞',
                    words: [
                      word('日本語', 0, 4000, ruby: [word('にほんご', 0, 4000)]),
                      word('の歌詞', 4000, 4000, ruby: [word('のかし', 4000, 4000)]),
                    ],
                  ),
                  position: position,
                  style: const TextStyle(fontSize: 28),
                  dimColor: Colors.white38,
                  brightColor: Colors.white,
                ),
                const SizedBox(height: 24),
                KaraokeText(
                  line: LyricLine(
                    startTime: Duration.zero,
                    text: 'العربية مرحبا',
                    words: [word('العربية مرحبا', 0, 8000)],
                  ),
                  position: position,
                  style: const TextStyle(fontSize: 28),
                  textAlign: TextAlign.right,
                  dimColor: Colors.white38,
                  brightColor: const Color(0xfff1a5bf),
                ),
                const SizedBox(height: 24),
                KaraokeText(
                  line: LyricLine(
                    startTime: Duration.zero,
                    text: 'Long words wrap continuously ABCDEFGHIJKLMNOPQRSTUVWXYZ',
                    words: [
                      word(
                        'Long words wrap continuously ABCDEFGHIJKLMNOPQRSTUVWXYZ',
                        0,
                        8000,
                      ),
                    ],
                  ),
                  position: position,
                  style: const TextStyle(fontSize: 24),
                  dimColor: Colors.white38,
                  brightColor: Colors.white,
                ),
              ],
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    tooltip: 'Restart',
                    onPressed: () {
                      controller.stop();
                      controller.value = 0;
                    },
                    icon: const Icon(Icons.replay, color: Colors.white),
                  ),
                  IconButton(
                    tooltip: 'Play',
                    onPressed: () => controller.forward(from: 0),
                    icon: const Icon(Icons.play_arrow, color: Colors.white),
                  ),
                  IconButton(
                    tooltip: 'Complete',
                    onPressed: () {
                      controller.stop();
                      controller.value = 1;
                    },
                    icon: const Icon(Icons.skip_next, color: Colors.white),
                  ),
                  IconButton(
                    tooltip: 'Recreate',
                    onLongPress: toggleOverlay,
                    onPressed: () => setState(() => visible = !visible),
                    icon: const Icon(Icons.refresh, color: Colors.white),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
