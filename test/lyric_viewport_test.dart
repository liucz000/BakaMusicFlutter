import 'package:baka_music/lyric/lyric_viewport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('positions every line from cumulative half heights', () {
    final metrics = LyricViewportMetrics(estimatedLineHeight: 60)..reset(4);
    metrics.recordHeight(0, 40);
    metrics.recordHeight(1, 80);
    metrics.recordHeight(2, 100);
    final top = metrics.topPaddingFor(800);

    expect(top, 330); // 800 * 7/16 - first line half height.
    expect(
      metrics.offsetFor(index: 0, viewportHeight: 800, topPadding: top),
      0,
    );
    expect(
      metrics.offsetFor(index: 2, viewportHeight: 800, topPadding: top),
      150,
    );
  });

  test('unknown distant rows use estimate and remain addressable', () {
    final metrics = LyricViewportMetrics(estimatedLineHeight: 64)..reset(100);
    final offset = metrics.offsetFor(
      index: 80,
      viewportHeight: 640,
      topPadding: metrics.topPaddingFor(640),
    );
    expect(offset, greaterThan(5000));
  });

  test('layout signature change invalidates measured heights', () {
    final metrics = LyricViewportMetrics()..reset(2);
    metrics.updateLayoutSignature('360@1.0');
    metrics.recordHeight(0, 90);
    expect(metrics.heightAt(0), 90);
    expect(metrics.updateLayoutSignature('720@1.0'), isTrue);
    expect(metrics.heightAt(0), 64);
    expect(metrics.debugHeights, [null, null]);
  });
}
