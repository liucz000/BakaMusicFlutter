import cc.baka.music.DesktopLyricGeometry;

// Plain JVM regression: run against the compiled Android Kotlin classes.
public final class DesktopLyricGeometryCheck {
    private static void equal(double actual, double expected) {
        if (Math.abs(actual - expected) > .0001) {
            throw new AssertionError(actual + " != " + expected);
        }
    }
    public static void main(String[] args) {
        DesktopLyricGeometry g = DesktopLyricGeometry.INSTANCE;
        equal(g.left(400, 120, 1), 280); // short lyrics reach right edge
        equal(g.left(400, 360, 1), 40); // toolbar fits without changing anchor
        equal(g.left(400, 120, 1), 280); // collapse restores right edge
        equal(g.left(400, 120, .5), 140); // default center
        equal(g.left(800, 120, 1), 680); // rotation
        equal(g.left(400, 400, 1), 0); // full width remains on screen
        equal(g.anchor(400, 400, 100, .8), .8); // retain anchor with no travel
        equal(g.anchor(400, 120, 999, .5), 1);
        equal(g.anchor(400, 120, -999, .5), 0);
        equal(g.anchor(400, 120, 140, 1), .5);
        equal(g.left(400, 500, .5), 0);
        System.out.println("Desktop lyric geometry: 11 checks passed");
    }
}
