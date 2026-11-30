package cc.baka.music

/** Transport admission only. Rust owns URI and V2 entity validation. */
internal object AppLinkIntentPolicy {
    private const val SHORTCUT = "cc.baka.music.action.SHORTCUT"
    private const val VIEW = "android.intent.action.VIEW"
    private val shortcuts = setOf("search", "favorites", "history", "settings")
        .map { "bakamusic://$it" }.toSet()

    fun accepts(action: String?, raw: String?): Boolean {
        if (raw == null || raw.length > 8192 || raw.toByteArray(Charsets.UTF_8).size > 8192) return false
        return when (action) {
            SHORTCUT -> raw in shortcuts
            VIEW -> raw.startsWith("bakamusic://")
            else -> false
        }
    }
}
