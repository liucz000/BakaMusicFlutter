package cc.baka.music

import org.junit.Assert.*
import org.junit.Test
import java.util.Locale

class LocalAudioImportFormatTest {
    @Test fun normalizesMimeAndKeepsKnownMimeAuthoritative() {
        assertEquals("flac", LocalAudioImportFormat.extension(" AUDIO/FLAC ; x=1", "wrong.mp3"))
        assertEquals("wav", LocalAudioImportFormat.extension("audio/vnd.wave", null))
        assertEquals("ogg", LocalAudioImportFormat.extension("application/ogg", null))
    }
    @Test fun fallsBackOnlyToSupportedLeafSuffixes() {
        for (mime in listOf(null, "", "application/octet-stream", "binary/octet-stream", "audio/unknown")) {
            assertEquals("flac", LocalAudioImportFormat.extension(mime, "音乐.FLAC"))
        }
        for (name in listOf(null, "", ".mp3", "track.mp3.exe", "../track.mp3", "dir/track.mp3", "dir\\track.mp3", "track.mp3\n")) {
            assertNull(LocalAudioImportFormat.extension(null, name))
        }
        assertNull(LocalAudioImportFormat.extension(null, "x".repeat(1024) + ".mp3"))
    }
    @Test fun rejectsExplicitNonAudioTypes() {
        for (mime in listOf("text/plain", "image/jpeg", "video/mp4", "application/pdf")) {
            assertNull(LocalAudioImportFormat.extension(mime, "track.mp3"))
        }
    }
    @Test fun normalizationDoesNotDependOnDeviceLocale() {
        val previous = Locale.getDefault()
        try {
            Locale.setDefault(Locale.forLanguageTag("tr-TR"))
            assertEquals("aiff", LocalAudioImportFormat.extension(null, "TRACK.AIFF"))
        } finally { Locale.setDefault(previous) }
    }
}
