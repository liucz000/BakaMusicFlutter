# Unified playback decoding

Acceptance: all ordinary music playback uses one Rust source-preparation and compatibility contract across online resolution, authorized local originals and direct file inputs. Source authorization/transport and real platform sink capabilities remain explicit; codec selection cannot depend on workspace or a local-only adapter. Preserve original music, identity, timelines, speaker metadata, playback intent, speed/effects and cancellation.

1. Audit the native/application entry and codec matrix (AC4, EAC3, DTS, AV3A, ALAC, FLAC, Vorbis and ordinary platform formats). Keep original/download byte contracts separate from playback PCM.
2. Centralize bounded actual-format discovery and platform policy in shared Rust preparation. Reuse current codec implementations, lazy native fallbacks and range readers. Source adapters only authorize/provide original ranges.
3. Replace local-only ALAC/FLAC JNI/DataSource admission with shared ALAC transport and shared system-first FLAC fallback. Normalize original/decoder/fallback ancestry and lease publication/release. Use coordinated Apple original reads and one original adapter.
4. Route every native local and direct-file playback entry through common preparation. Normalize platform format-error classification and immediate/late one-shot recovery. Metadata enrichment/raw download resolution must not allocate/discard prepared playback.
5. Test same-codec source pairs, fallback metadata and decoded bytes, seek, source identity/permissions, cancellation, stale/error/replacement/disposal, sink speed/effects and platform-specific policies. Keep host proof separate from Android/Apple devices.
6. Build final Android arm64-only release, install without clearing data and replay the original device12ch song; check output, clock and errors. Run local review/quality/security checks, update affected current contracts and iOS status, atomic commit task changes only, archive.
