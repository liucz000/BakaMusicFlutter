# Requirements

Redesign playback bottom actions and replace the player song-menu speed entry with a shared audio-effects panel. Five equal action slots: quality / unified playback mode / audio effects / comments (sleep timer locally) / queue. Effects uses an original symmetric five-stroke waveform glyph; preserve theme, landscape, immersive player and existing transport/navigation.

Unified play-mode button cycles sequential → list repeat → single repeat → shuffle → sequential; shuffle and repeat change atomically in Rust. Existing system notification mode targets remain compatible.

Shared app-themed adaptive effects sheet: speed strip; PEQ with 1–16 enabled filters, pre/post gain, response plot, original sound presets and verified public AutoEQ headphone presets, search/import/export; existing headphone spatial processing; room-size/wet hall, separate reverb, compressor, loudness target -14/-16/-18. Controls reflect committed state, errors/cancellation never become fake success. Native Rust owns DSP, coefficient/response math, validation, preset parsing, persistence. Flutter owns layout/gestures. Android integrates PCM processing for all three decoder sinks; iOS only exposes supported speed (no fabricated processing support).

Reference APKs are read-only feature/interaction evidence. No proprietary code/assets are copied. Public AutoEQ profile data requires actual source/license verification and notices. Retain unverified device/audio limitations in task evidence, not listener copy.

Confirmed refinement: use the actual Salt baseline preset values from the supplied reference APK. The 30 verified built-in configurations take precedence in browsing; eight independently verified AutoEq headphone profiles remain a separate category. User rejected the first settings-row layout; the delivered panel/editor/preset cards were redesigned and inspected again.
