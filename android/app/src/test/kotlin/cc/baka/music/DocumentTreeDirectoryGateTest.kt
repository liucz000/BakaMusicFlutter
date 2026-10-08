package cc.baka.music

import org.junit.Assert.*
import org.junit.Test

class DocumentTreeDirectoryGateTest {
    @Test fun lateMarkerPreventsEmissionEvenAcrossBoundedCalls() {
        val rows = (1..160).map { "$it.mp3" } + ".nomedia"
        var position = 0
        var rewinds = 0
        val gate = DocumentTreeDirectoryGate()
        val next = { rows.getOrNull(position++) }
        assertEquals(DocumentTreeDirectoryGate.State.Checking,
            gate.advance(128, next) { rewinds++ })
        assertEquals(128, position)
        assertEquals(DocumentTreeDirectoryGate.State.Ignored,
            gate.advance(128, next) { rewinds++ })
        assertEquals(0, rewinds)
        val consumed = position
        assertEquals(DocumentTreeDirectoryGate.State.Ignored,
            gate.advance(128, next) { rewinds++ })
        assertEquals(consumed, position)
    }
    @Test fun visibleDirectoryRewindsOnceAfterCompletePreflight() {
        val rows = listOf("one.mp3", "album", "cover.jpg")
        var position = 0
        var rewinds = 0
        val gate = DocumentTreeDirectoryGate()
        val next = { rows.getOrNull(position++) }
        val rewind = { position = 0; rewinds++; Unit }
        assertEquals(DocumentTreeDirectoryGate.State.Checking, gate.advance(2, next, rewind))
        assertEquals(DocumentTreeDirectoryGate.State.Ready, gate.advance(2, next, rewind))
        assertEquals("one.mp3", next())
        gate.advance(2, next, rewind)
        assertEquals(1, rewinds)
    }
    @Test fun emptyAndImmediateMarkerDirectoriesTerminate() {
        assertEquals(DocumentTreeDirectoryGate.State.Ready,
            DocumentTreeDirectoryGate().advance(1, { null }, {}))
        assertEquals(DocumentTreeDirectoryGate.State.Ignored,
            DocumentTreeDirectoryGate().advance(1, { ".nomedia" }, { fail("must not emit") }))
    }
}
