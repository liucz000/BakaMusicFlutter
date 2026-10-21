package cc.baka.music;

import android.content.Context;
import android.os.Looper;
import android.view.TextureView;
import android.view.View;

/** Run with app_process: exercises real Android layout without installing the app. */
public final class DesktopLyricWindowCheck {
    private static final class Surface extends TextureView {
        int resizes;
        Surface(Context context) { super(context); }
        @Override protected void onSizeChanged(int w, int h, int oldW, int oldH) {
            super.onSizeChanged(w, h, oldW, oldH);
            resizes++;
        }
    }

    public static void main(String[] args) throws Exception {
        Looper.prepareMainLooper();
        Class<?> activityThread = Class.forName("android.app.ActivityThread");
        Object thread = activityThread.getMethod("systemMain").invoke(null);
        Context context = (Context) activityThread.getMethod("getSystemContext").invoke(thread);
        Surface surface = new Surface(context);
        DesktopLyricWindow window = new DesktopLyricWindow(context, surface);
        window.setSurfaceSize(1080, 1800);
        layout(window, 320, 120);
        int initialResizes = surface.resizes;
        for (int i = 0; i < 5; i++) {
            // Compact -> expanded -> compact, including intermediate window sizes.
            for (int[] bounds : new int[][] {{600, 400}, {972, 1400}, {700, 600}, {320, 120}}) {
                window.setSurfaceSize(1080, 1800);
                layout(window, bounds[0], bounds[1]);
                require(surface.getWidth() == 1080 && surface.getHeight() == 1800,
                        "window resize changed Flutter surface dimensions");
                require(surface.resizes == initialResizes, "surface resized during expansion");
                require(surface.getTop() == 0, "surface must stay top aligned");
                require(surface.getLeft() == (bounds[0] - 1080) / 2,
                        "lyric content must stay centered inside the window clip");
                require(window.getClipChildren(), "surface must be clipped to the window");
                require(!window.isLayoutRequested(), "unchanged surface size requested layout");
                window.setSurfaceSize(1080, 1800);
                require(!window.isLayoutRequested(), "unchanged surface size requested layout");
            }
        }
        // Rotation changes the backing surface once, then expansion stays stable again.
        window.setSurfaceSize(2400, 810);
        layout(window, 1000, 500);
        require(surface.getWidth() == 2400 && surface.getHeight() == 810,
                "rotation did not update surface dimensions");
        require(surface.resizes == initialResizes + 1, "unexpected rotation resize count");
        layout(window, 2000, 700);
        require(surface.resizes == initialResizes + 1, "landscape expansion resized surface");
        System.out.println("Desktop lyric window: 20 resize frames + rotation passed");
        System.exit(0);
    }

    private static void layout(View view, int width, int height) {
        view.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY));
        view.layout(0, 0, width, height);
    }

    private static void require(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }
}
