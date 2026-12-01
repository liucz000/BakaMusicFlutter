package cc.baka.music

import io.github.proify.lyricon.core.wire.deflate
import io.github.proify.lyricon.core.wire.wireJson
import io.github.proify.lyricon.lyric.model.LyricWord
import io.github.proify.lyricon.lyric.model.RichLyricLine
import io.github.proify.lyricon.lyric.model.Song
import kotlinx.serialization.encodeToString

/** Strict transport admission only. Rust owns all lyric semantics and timing. */
internal object LyriconPayload {
    const val MAX_LINES = 10000
    const val MAX_WORDS = 100000
    const val MAX_TEXT = 2 * 1024 * 1024
    const val MAX_JSON = 4 * 1024 * 1024
    // SDK 0.1.85 sends a compressed ByteArray through Binder, whose transaction
    // budget is shared by all concurrent calls in the receiving process.
    const val MAX_COMPRESSED = 512 * 1024

    data class State(val position: Long, val playing: Boolean, val speed: Float, val discontinuity: Boolean)

    fun state(value: Any?): State {
        val map = value.objectMap()
        val playing = map["playing"] as? Boolean ?: invalid("playing")
        val speed = (map["speed"] as? Number)?.toDouble() ?: invalid("speed")
        require(speed.isFinite() && speed > 0 && speed <= Float.MAX_VALUE) { "Invalid speed" }
        return State(map.integer("position"), playing, if (playing) speed.toFloat() else 0f,
            map["discontinuity"] as? Boolean ?: invalid("discontinuity"))
    }

    fun song(value: Any?): Song? {
        if (value == null) return null
        val budget = Budget()
        val map = value.objectMap()
        val lyrics = map["lyrics"]?.let { raw ->
            val lines = raw as? List<*> ?: invalid("lyrics")
            require(lines.size <= MAX_LINES) { "Too many lyric lines" }
            lines.map { line(it.objectMap(), budget) }
        }
        return Song(
            id = budget.text(map["id"]),
            name = budget.text(map["name"]),
            artist = budget.text(map["artist"]),
            duration = map.time("duration"),
            lyrics = lyrics,
        ).also { song ->
            val bytes = wireJson.encodeToString(song).toByteArray(Charsets.UTF_8)
            require(bytes.size <= MAX_JSON) { "Lyric payload is too large" }
            require(bytes.deflate().size <= MAX_COMPRESSED) { "Lyric IPC payload is too large" }
        }
    }

    private fun line(map: Map<*, *>, budget: Budget) = RichLyricLine(
        begin = map.time("begin"), end = map.time("end"),
        duration = map.time("duration"),
        text = budget.text(map["text"]),
        words = budget.words(map["words"]),
        secondary = budget.text(map["secondary"]),
        secondaryWords = budget.words(map["secondaryWords"]),
        translation = budget.text(map["translation"]),
        translationWords = budget.words(map["translationWords"]),
        roma = budget.text(map["roma"]),
        isAlignedRight = map["isAlignedRight"]?.let { it as? Boolean ?: invalid("isAlignedRight") } ?: false,
    )

    private class Budget {
        var textBytes = 0
        var wordCount = 0
        fun text(value: Any?): String? {
            if (value == null) return null
            val text = value as? String ?: invalid("text")
            require(text.length <= MAX_TEXT) { "Lyric text is too large" }
            textBytes += text.toByteArray(Charsets.UTF_8).size
            require(textBytes <= MAX_TEXT) { "Lyric text is too large" }
            return text
        }
        fun words(value: Any?): List<LyricWord>? {
            if (value == null) return null
            val words = value as? List<*> ?: invalid("words")
            require(words.size <= MAX_WORDS - wordCount) { "Too many lyric words" }
            wordCount += words.size
            return words.map { raw ->
                val map = raw.objectMap()
                LyricWord(begin = map.time("begin"), end = map.time("end"),
                    duration = map.time("duration"), text = text(map["text"]))
            }
        }
    }

    internal fun Any?.objectMap(): Map<*, *> = this as? Map<*, *> ?: invalid("object")
    internal fun Map<*, *>.time(key: String): Long {
        val time = integer(key)
        require(time >= 0) { "$key must be nonnegative milliseconds" }
        return time
    }
    private fun Map<*, *>.integer(key: String): Long {
        val value = this[key] ?: return 0
        return when (value) { is Long -> value; is Int -> value.toLong(); else -> invalid(key) }
    }
    private fun invalid(field: String): Nothing = throw IllegalArgumentException("Invalid Lyricon $field")
}
