package cc.baka.music

import android.content.Context
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout

/** Clips a stable Flutter surface to the content-sized overlay window. */
internal class DesktopLyricWindow(context: Context, surface: View) : FrameLayout(context) {
    init {
        clipChildren = true
        addView(surface, LayoutParams(1, 1, Gravity.TOP or Gravity.CENTER_HORIZONTAL))
    }

    fun setSurfaceSize(width: Int, height: Int) {
        val surface = getChildAt(0)
        val size = surface.layoutParams
        if (size.width == width && size.height == height) return
        size.width = width
        size.height = height
        surface.layoutParams = size
    }
}
