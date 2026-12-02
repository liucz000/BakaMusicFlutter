# Requirements

When the equalizer, hall, reverb, compressor, and loudness controls are all enabled, stacked gain and effect peaks must not create hard-clipped audio. Preserve exact bypass behavior and verify the processed output with a sustained, high-level signal and effect tails.

# Scope

Keep DSP changes in native Rust. Add a focused regression test and update the audio-effects design notes only if the implementation changes the documented processing behavior.
