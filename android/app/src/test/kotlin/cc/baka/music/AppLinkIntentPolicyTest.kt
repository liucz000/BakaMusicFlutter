package cc.baka.music

import org.junit.Assert.*
import org.junit.Test

class AppLinkIntentPolicyTest {
    private val view = "android.intent.action.VIEW"
    private val shortcut = "cc.baka.music.action.SHORTCUT"

    @Test fun keepsShortcutActionsExactAndIndependent() {
        for (target in listOf("search", "favorites", "history", "settings")) {
            assertTrue(AppLinkIntentPolicy.accepts(shortcut, "bakamusic://$target"))
        }
        assertFalse(AppLinkIntentPolicy.accepts(shortcut, "bakamusic://entity?ref=test"))
        assertFalse(AppLinkIntentPolicy.accepts(shortcut, "bakamusic://search?keyword=test"))
        assertFalse(AppLinkIntentPolicy.accepts(shortcut, "bakamusic://search/"))
    }

    @Test fun transportsOriginalPublicInputWithoutDecoding() {
        for (raw in listOf("bakamusic://search?keyword=%E9%9F%B3%E4%B9%90",
            "bakamusic://entity?ref=%7B%22id%22%3A7%7D",
            "bakamusic://link?url=https%3A%2F%2Fexample.invalid%2Fshare",
            "bakamusic://unknown", "bakamusic://search?keyword=%FF")) {
            assertTrue(AppLinkIntentPolicy.accepts(view, raw))
        }
    }

    @Test fun rejectsUnrelatedActionsSchemesAndOversizedUtf8() {
        assertFalse(AppLinkIntentPolicy.accepts(view, "content://music/7"))
        assertFalse(AppLinkIntentPolicy.accepts(view, "https://example.invalid"))
        assertFalse(AppLinkIntentPolicy.accepts("android.intent.action.SEND", "bakamusic://search"))
        assertFalse(AppLinkIntentPolicy.accepts(null, "bakamusic://search"))
        assertFalse(AppLinkIntentPolicy.accepts(view, null))
        assertFalse(AppLinkIntentPolicy.accepts(view, "bakamusic://search?keyword=" + "a".repeat(8192)))
        assertFalse(AppLinkIntentPolicy.accepts(view, "bakamusic://search?keyword=" + "歌".repeat(2800)))
    }
}
