import cc.baka.music.DesktopLyricGeometry;

// Plain JVM regression: run against the compiled Android Kotlin classes.
public final class DesktopLyricGeometryCheck {
    private static int checks;
    private static void equal(double actual, double expected) {
        checks++;
        if (!Double.isFinite(actual) || Math.abs(actual - expected) > .0001) {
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
        // 12dp entry from either side; 24dp release while already centered.
        equal(g.dragAnchor(400, 120, 128, .2, 1), .5);
        equal(g.dragAnchor(400, 120, 152, .8, 1), .5);
        equal(g.dragAnchor(400, 120, 127, .2, 1), 127.0 / 280);
        equal(g.dragAnchor(400, 120, 153, .8, 1), 153.0 / 280);
        equal(g.dragAnchor(400, 120, 116, .5, 1), .5);
        equal(g.dragAnchor(400, 120, 164, .5, 1), .5);
        equal(g.dragAnchor(400, 120, 115, .5, 1), 115.0 / 280);
        equal(g.dragAnchor(400, 120, 165, .5, 1), 165.0 / 280);
        // Same physical gesture at 3x density; odd widths round to nearest pixel.
        equal(g.dragAnchor(1200, 360, 384, .2, 3), .5);
        equal(g.dragAnchor(1200, 360, 492, .5, 3), .5);
        equal(g.left(401, 120, g.dragAnchor(401, 120, 140, .2, 1)), 140);
        // Narrow travel caps leave both edges reachable even with an expanded toolbar.
        equal(g.dragAnchor(400, 380, 5, .2, 1), .5);
        equal(g.dragAnchor(400, 380, 2, .5, 1), .5);
        equal(g.dragAnchor(400, 380, 0, .5, 1), 0);
        equal(g.dragAnchor(400, 380, 20, .5, 1), 1);
        equal(g.dragAnchor(400, 400, 100, .8, 1), .8);
        equal(g.dragAnchor(400, 500, 100, .8, 1), .8);
        equal(g.dragAnchor(400, 120, -999, .5, 1), 0);
        equal(g.dragAnchor(400, 120, 999, .5, 1), 1);
        // No accumulated snap correction: hold, release, then re-enter.
        double state = .2;
        for (double raw : new double[] {128, 153, 139, 164}) {
            state = g.dragAnchor(400, 120, raw, state, 1);
            equal(state, .5);
        }
        state = g.dragAnchor(400, 120, 165, state, 1);
        equal(state, 165.0 / 280);
        state = g.dragAnchor(400, 120, 153, state, 1);
        equal(state, 153.0 / 280);
        state = g.dragAnchor(400, 120, 152, state, 1);
        equal(state, .5);
        equal(g.left(800, 360, state), 220); // resize/rotation retains centering
        System.out.println("Desktop lyric geometry: " + checks + " checks passed");
    }
}
