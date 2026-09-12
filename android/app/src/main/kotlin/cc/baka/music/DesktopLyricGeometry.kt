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

    /** Window positioning only: snap the window center to the display center.
     * Use raw (unclamped, unsnapped) drag coordinates so pulling away releases it.
     * Hysteresis prevents jitter; travel-relative caps keep wide windows movable.
     */
    fun dragAnchor(screenWidth: Int, windowWidth: Int, left: Double,
                   previous: Double, density: Double): Double {
        val travel = screenWidth - windowWidth
        if (travel <= 0) return previous
        val threshold = if (previous == .5) minOf(24 * density, travel * .4)
                        else minOf(12 * density, travel * .25)
        return if (kotlin.math.abs(left - travel / 2.0) <= threshold) .5
               else anchor(screenWidth, windowWidth, left, previous)
    }
}
