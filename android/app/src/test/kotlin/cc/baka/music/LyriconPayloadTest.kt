package cc.baka.music

import org.junit.Assert.*
import org.junit.Test

class LyriconPayloadTest {
    @Test fun preservesNativeTimingVoicesAndTextWithoutNormalization() {
        val song = LyriconPayload.song(mapOf(
            "id" to "source:string:id", "name" to "Song", "artist" to "Artist", "duration" to 9000L,
            "lyrics" to listOf(mapOf(
                "begin" to 125L, "end" to 2000L, "isAlignedRight" to true,
                "text" to "Main", "translation" to "Translation", "roma" to "Romanized",
                "words" to listOf(mapOf("begin" to 125L, "end" to 2000L, "text" to "Main")),
                "secondary" to "Background",
                "secondaryWords" to listOf(mapOf("begin" to 400L, "end" to 2300L, "text" to "Background")),
                "translationWords" to listOf(mapOf("begin" to 100L, "end" to 2100L, "text" to "Translation")),
            )),
        ))!!
        assertEquals("source:string:id", song.id)
        assertEquals(9000L, song.duration)
        val line = song.lyrics!!.single()
        assertTrue(line.isAlignedRight)
        assertEquals(125L, line.begin)
        assertEquals("Translation", line.translation)
        assertEquals("Romanized", line.roma)
        assertEquals(2300L, line.secondaryWords!!.single().end)
        assertEquals(100L, line.translationWords!!.single().begin)
        assertEquals("Main", line.words!!.single().text)
    }

    @Test fun supportsClearAndMetadataBeforeLyrics() {
        assertNull(LyriconPayload.song(null))
        assertNull(LyriconPayload.song(mapOf("id" to "pending"))!!.lyrics)
        assertEquals(emptyList<Any>(), LyriconPayload.song(mapOf("lyrics" to emptyList<Any>()))!!.lyrics)
    }

    @Test fun rejectsMalformedTimingAndOversizedInputAtomically() {
        rejects { LyriconPayload.song(mapOf("duration" to 1.5)) }
        rejects { LyriconPayload.song(mapOf("lyrics" to listOf(mapOf("begin" to -1)))) }
        rejects { LyriconPayload.song(mapOf("name" to "a".repeat(LyriconPayload.MAX_TEXT + 1))) }
        rejects { LyriconPayload.song(mapOf("lyrics" to List(LyriconPayload.MAX_LINES + 1) { emptyMap<String, Any>() })) }
        rejects { LyriconPayload.song(mapOf("lyrics" to listOf(mapOf("words" to listOf("bad"))))) }
    }

    @Test fun rejectsIncompressibleBinderPayload() {
        val random = java.util.Random(7)
        val text = CharArray(900000) { (33 + random.nextInt(90)).toChar() }.concatToString()
        rejects { LyriconPayload.song(mapOf("name" to text)) }
    }

    @Test fun playbackClockFreezesPausedAndKeepsVariableSpeedAndSeek() {
        val base = mapOf("position" to 19000L, "speed" to 1.75, "discontinuity" to true)
        val playing = LyriconPayload.state(base + ("playing" to true))
        assertEquals(19000L, playing.position)
        assertEquals(1.75f, playing.speed, 0f)
        assertTrue(playing.discontinuity)
        val paused = LyriconPayload.state(base + ("playing" to false))
        assertEquals(0f, paused.speed, 0f)
        assertFalse(paused.playing)
        assertEquals(-500L, LyriconPayload.state(base + mapOf("playing" to false, "position" to -500L)).position)
        rejects { LyriconPayload.state(base + mapOf("playing" to true, "speed" to Double.NaN)) }
        rejects { LyriconPayload.state(base + mapOf("playing" to true, "position" to 1.5)) }
    }

    private fun rejects(block: () -> Unit) {
        try { block(); fail("Expected bounded transport rejection") } catch (_: IllegalArgumentException) { }
    }
}
