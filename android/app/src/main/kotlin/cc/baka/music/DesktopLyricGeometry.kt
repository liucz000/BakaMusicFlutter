package cc.baka.music

/** Keep alignment in the available travel range, independent of window size.
 * A right-docked lyric remains right-docked after expanding/collapsing controls.
 */
internal object DesktopLyricGeometry {
    fun left(screenWidth: Int, windowWidth: Int, anchor: Double): Int =
        ((screenWidth - windowWidth).coerceAtLeast(0) * anchor.coerceIn(0.0, 1.0)).toInt()

    fun anchor(screenWidth: Int, windowWidth: Int, left: Double, previous: Double): Double {
        val travel = screenWidth - windowWidth
        return if (travel <= 0) previous else (left / travel).coerceIn(0.0, 1.0)
    }
}
