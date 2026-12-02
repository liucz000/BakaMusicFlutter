# Audio effects

Native validation, atomic settings/preset storage, parametric equalization and streaming PCM processing. The `__audioEffects` JSON command accepts `open`, `get`, `set`, `presets`, `selectPreset`, `import`, `export` and `response`. Changes publish after durable replacement succeeds.

Android retains sample rate, channel layout and frame count while converting integer/float PCM into float PCM. PEQ supports sixteen independent RBJ filters. Hall, reverb, compressor and loudness controls work independently. Initial activation from encoded/offloaded audio needs player renegotiation; subsequent parameters update at buffer boundaries.

Loudness is a K-weighted, absolute/relative gated streaming listening aid with smoothed gain and sample limiting. It is not an integrated EBU R128 meter or true-peak limiter. Surround channels currently receive equal weights. Hall/reverb tails terminate with the stream. iOS does not expose this processing path.

Run `cargo test -p baka-ffi audio_effects --lib` in the Rust workspace. Android forwarding tests are `BakaEffectsAudioSinkTest`. Host checks do not establish device listening quality.
