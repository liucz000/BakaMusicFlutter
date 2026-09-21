package cc.baka.music

import java.util.Locale

/** Provider transport hints only; Rust remains responsible for audio probing. */
internal object LocalAudioImportFormat {
    private val supported = setOf("mp3", "flac", "m4a", "aac", "ogg", "opus", "wav",
        "aiff", "aif", "alac", "ape", "wv", "wma", "dsf", "dff")
    private val mimeExtensions = mapOf(
        "audio/mpeg" to "mp3", "audio/mp3" to "mp3", "audio/x-mp3" to "mp3",
        "audio/mp4" to "m4a", "audio/x-m4a" to "m4a",
        "audio/ogg" to "ogg", "application/ogg" to "ogg", "audio/x-ogg" to "ogg",
        "audio/aiff" to "aiff", "audio/x-aiff" to "aiff",
        "audio/flac" to "flac", "audio/x-flac" to "flac",
        "audio/wav" to "wav", "audio/x-wav" to "wav", "audio/wave" to "wav",
        "audio/vnd.wave" to "wav", "audio/aac" to "aac", "audio/x-aac" to "aac",
        "audio/opus" to "opus", "audio/alac" to "alac", "audio/x-alac" to "alac",
        "audio/ape" to "ape", "audio/x-ape" to "ape", "audio/x-monkeys-audio" to "ape",
        "audio/wavpack" to "wv", "audio/x-wavpack" to "wv",
        "audio/x-ms-wma" to "wma", "audio/dsf" to "dsf", "audio/x-dsf" to "dsf",
        "audio/dff" to "dff", "audio/x-dff" to "dff"
    )

    fun extension(mime: String?, displayName: String?): String? {
        val normalized = mime.orEmpty().substringBefore(';').trim().lowercase(Locale.ROOT)
        mimeExtensions[normalized]?.let { return it }
        // A misleading .mp3 suffix must not override an explicit non-audio type.
        if (normalized.isNotEmpty() && normalized != "application/octet-stream" &&
            normalized != "binary/octet-stream" && !normalized.startsWith("audio/")) return null
        val name = displayName ?: return null
        if (name.length > 1024 || name.any { it == '/' || it == '\\' || it.code < 32 }) return null
        val dot = name.lastIndexOf('.')
        if (dot <= 0) return null
        return name.substring(dot + 1).lowercase(Locale.ROOT).takeIf { it in supported }
    }
}
