// Device-only stress target. Never used as the production application entrypoint.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/lyric/native_lyric_text.dart';
import 'package:baka_music/desktop_lyrics/desktop_lyric_overlay.dart';

@pragma('vm:entry-point')
void desktopLyricsMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DesktopLyricOverlay());
}

void main() => runApp(const MaterialApp(home: _Stress()));

class _Stress extends StatefulWidget {
  const _Stress();
  @override
  State<_Stress> createState() => _StressState();
}

class _StressState extends State<_Stress> with SingleTickerProviderStateMixin {
  static const channel = MethodChannel('cc.baka.music/desktop_lyrics');
  final position = ValueNotifier(Duration.zero);
  late final AnimationController clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 24),
  )..addListener(tick);
  var index = -1;
  bool ready = false;
  final texts = [
    '私の居ない将来に',
    '短句',
    'Long words wrap continuously ABCDEFGHIJKLMNOPQRSTUVWXYZ',
    '原文与背景声部 同时播放',
    'العربية مرحبا',
    '下一句仍然保留同一个渲染表面',
  ];
  @override
  void initState() {
    super.initState();
    unawaited(start());
  }

  Future<void> start() async {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'error') throw StateError('${call.arguments}');
    });
    const settings = {
      'enabled': true,
      'romanization': true,
      'fontSize': 24.0,
      'backgroundColor': 0xff30363d,
      'opacity': 1.0,
    };
    await channel.invokeMethod<void>('show', settings);
    await channel.invokeMethod<void>('settings', settings);
    await channel.invokeMethod<void>('document', {
      'title': 'Viewport stress',
      'lines': [
        for (var i = 0; i < 48; i++)
          {
            'time': i * .5,
            'endTime': (i + 1) * .5,
            'lrc': texts[i % texts.length],
            'translation': i.isEven ? '翻译层亮度和原文独立' : null,
            'romanization': i % 3 == 0 ? 'wa ta shi no i na i' : null,
            'hasWordTimeline': true,
            'words': [
              {
                'text': texts[i % texts.length],
                'startTime': i * .5,
                'endTime': (i + 1) * .5,
              },
            ],
          },
      ],
    });
    if (!mounted) return;
    ready = true;
    clock.repeat();
  }

  void tick() {
    position.value = Duration(microseconds: (clock.value * 24000000).round());
    final next = position.value.inMilliseconds ~/ 500;
    if (next == index) return;
    setState(() => index = next);
    unawaited(
      channel.invokeMethod<void>('snapshot', {
        'position': position.value.inMicroseconds / 1000,
        'speed': 1.0,
        'duration': 24000.0,
        'playing': true,
      }),
    );
  }

  @override
  void dispose() {
    clock.dispose();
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
              Text(
                'VIEWPORT STRESS ${index + 1}/48',
                style: const TextStyle(color: Colors.white),
              ),
              const SizedBox(height: 200),
              if (ready) ...[
                NativeLyricText(
                  line: LyricLine(
                    startTime: Duration(milliseconds: index * 500),
                    text: texts[index % texts.length],
                    words: [
                      LyricWord(
                        text: texts[index % texts.length],
                        startTime: Duration(milliseconds: index * 500),
                        duration: const Duration(milliseconds: 500),
                      ),
                    ],
                  ),
                  position: position,
                  style: const TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.w600,
                  ),
                  dimColor: const Color(0x618be3bf),
                  brightColor: const Color(0xff8be3bf),
                ),
                if (index.isEven)
                  const NativePlainLyric(
                    '翻译层亮度和原文独立',
                    style: TextStyle(fontSize: 24, color: Colors.white60),
                  ),
                if (index % 3 == 0)
                  const NativePlainLyric(
                    'wa ta shi no i na i',
                    style: TextStyle(fontSize: 20, color: Colors.white60),
                  ),
              ],
              const Spacer(),
              const Text(
                'One retained texture per engine',
                style: TextStyle(color: Colors.white),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
