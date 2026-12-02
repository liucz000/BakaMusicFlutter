# Local review

External Claude review was disabled by the user's machine-wide instruction. Local read-only review found no Critical issues. A compatibility Warning concerning ambiguous Dolby quality hints was fixed and re-reviewed: nonapplicable local/non-MP4/non-Range sources preserve the existing playback path; confirmed codec failures and transport errors remain visible. Added focused regressions cover these cases.

JOC integration coverage was strengthened with a synthetic MP4: 12-channel WAVE mask, exact 32-sample presentation trim, byte-identical core PCM, EOF and seek replay. Ordinary stereo and 5.1 fixtures compare against independent generated references. Apple admission and encrypted playback tests preserve configuration, ranges and revocation.

Known limits: 48 kHz single-programme supported profiles; identity MP4 timeline edits only; nonsequential reads replay from start. No promise of original authored-object recovery, proprietary renderer equivalence, physical 7.1.4 output or headphone listening improvement. No strong ETag means same-length origin mutations cannot always be detected.

Validation details and final completion state are recorded in validation.md.

The user subsequently required system-first decoding. Final integration retains the encoded primary, attaches a lazy Rust compatibility source, and defers network discovery and decode to fallback HTTP requests. System playback is independent of native profile and Range support. Apple uses the same fallback and retains its decryption parent. Dart retries only format/renderer failures, with stale requests and network errors excluded. This supersedes the earlier eager-probe implementation.
