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

  test(
    'visual anchor survives changed wrapping, scale and viewport height',
    () {
      final metrics = LyricViewportMetrics()..reset(20);
      metrics.updateLayoutSignature('390@1.0');
      for (var i = 0; i < 20; i++) {
        metrics.recordHeight(i, 50 + i * 4);
      }
      const original = LyricViewportAnchor(12, .3);
      final oldTop = metrics.topPaddingFor(650);
      final oldOffset = metrics.offsetForAnchor(
        anchor: original,
        viewportHeight: 650,
        topPadding: oldTop,
      );
      final anchor = metrics.anchorAt(
        offset: oldOffset,
        viewportHeight: 650,
        topPadding: oldTop,
      )!;
      expect(anchor.index, 12);
      expect(anchor.fraction, closeTo(.3, 1e-9));
      metrics.updateLayoutSignature('320@1.6');
      for (var i = 0; i < 20; i++) {
        metrics.recordHeight(i, 96 + i * 8);
      }
      final newTop = metrics.topPaddingFor(260);
      final newOffset = metrics.offsetForAnchor(
        anchor: anchor,
        viewportHeight: 260,
        topPadding: newTop,
      );
      final restored = metrics.anchorAt(
        offset: newOffset,
        viewportHeight: 260,
        topPadding: newTop,
      )!;
      expect(newOffset, isNot(closeTo(oldOffset, 1)));
      expect(restored.index, 12);
      expect(restored.fraction, closeTo(.3, 1e-9));
    },
  );

  test('empty and overscrolled anchor geometry remains bounded', () {
    final metrics = LyricViewportMetrics();
    expect(
      metrics.anchorAt(offset: 0, viewportHeight: 260, topPadding: 0),
      isNull,
    );
    metrics.reset(2);
    final before = metrics.anchorAt(
      offset: -1000,
      viewportHeight: 260,
      topPadding: 0,
    )!;
    final after = metrics.anchorAt(
      offset: 10000,
      viewportHeight: 260,
      topPadding: 0,
    )!;
    expect((before.index, before.fraction), (0, 0));
    expect((after.index, after.fraction), (1, 1));
  });
}
