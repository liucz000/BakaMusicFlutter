# Device acceptance

- System decoding remains the normal first choice. The Rust fallback is optional and must not cause a lower-quality source to be reported as a successful test.
- A fragmented E-AC-3 source with a zero-duration, rate-1 edit and a positive media start must be flattened with the same media start and a duration covering only the remaining coded samples.
- The Rust reader must validate the edit duration against the media timeline, trim leading priming samples, preserve supported channel layout, and keep arbitrary range reads correct.
- Device verification must force the selected Dolby source through Rust and check playback progress, nonzero PCM and AudioTrack input format. Report spatialization and physical multichannel evidence separately.
- Remove all test-only playback/quality overrides and restore the system-first ARM64 package after the run.
