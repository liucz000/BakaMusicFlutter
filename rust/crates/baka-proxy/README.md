# Native media proxy

Provides loopback HTTP Range sources for native decryption, source authorization
and bounded PCM decoding. Platform players consume ordinary encoded audio or
virtual WAV ranges; decoded audio never crosses Dart and no whole-track PCM file
is created.

`prepare_dtsx_playback()` accepts a supported original DTS UHD MP4 and produces
48 kHz stereo float PCM. It restores complete history for seeks, preserves edit
timing and handles byte-aligned HTTP ranges. External HTTP sources require strong
ETag, Range and stable length. Registered native QMC/CENC decryption sessions are
retained as the PCM session's parent and use their existing source authorization;
they do not require an ETag on the internal plaintext endpoint. Arbitrary loopback
URLs receive the same validation as other external sources. Original local files
are read directly under scope leases and checked for size/mtime changes. A failed
source follows the caller's existing quality fallback policy. Downloads keep
their original format.

The `dts` quality label describes the requested source. Current output is stereo
downmix, without object/HPX rendering or a guarantee of hardware spatial output.
The shared worker semaphore, bounded output channels and codec cancellation
prevent unbounded decoder/PCM queues; these limits do not establish whole-process
RSS or cold-seek latency guarantees.

Imported decoder sources are verified with `python scripts/sync-dtsx.py --check`
and `python scripts/sync-ac4-core.py --check` from the project root. Tests include
generated MP4 inputs, entity changes, edited ranges and optional local PCM
comparisons. Native decoder tests should use release builds.
