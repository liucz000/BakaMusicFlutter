# Audio effects design

The settings worker validates and atomically persists a complete versioned snapshot before publication. Malformed documents remain available for recovery, with safe defaults and a restore error. Imported catalogs are bounded and validated as a whole.

Active preferences are snapshotted once per PCM buffer. Sink sessions own filter history, delays and loudness/compressor envelopes. JNI bounds-checks synchronous direct-buffer borrows and rejects aliasing, partial frames and nonfinite samples. It retains no caller samples. DSP runs independently of spatial processing across all decoder sinks.

RBJ coefficients use the actual sample rate; frequencies beyond Nyquist clamp below Nyquist. The preview uses the supplied sample rate, defaulting to 48 kHz when no source rate is available. Session preparation allocates delays and scratch. Configuration changes rebuild filter state at buffer boundaries with a short ramp. A final linked peak guard catches combined effect and gain peaks with immediate gain reduction and a short release, keeping output below full scale without a hard-clipping plateau. Disabled processing preserves normalized samples exactly.

AutoEQ text parsing accepts standard parametric lines and rejects malformed content. JSON retains pre/post gain. Text export rejects nonzero post gain because the format cannot preserve it. Bundled presets retain verified configuration values.
