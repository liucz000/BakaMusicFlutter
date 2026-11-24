# baka-dtsx-core

Packet decoder and session API.

`FrameParser` and `AceFrameParser` parse compressed units. `PcmDecoder` produces
planar stereo or discrete 5.1/5.1.4 PCM; `DecoderSession` adds fragmented-input buffering, output
backpressure, EOF and source-bound checkpoints. Reuse instances and caller buffers.

Supported output is 48 kHz stereo or native 5.1/5.1.4 from the supported UHD Profile 2 full mixes.
Reset or replace the session when changing sources. A sync packet alone does not
restore filter, mixer, PRNG and limiter histories. Optional `seek-research` state
helpers are used by the stream crate's certified reconstruction.
The core performs no file/network access or audio-device output.

The pinned source includes an HPX room routing optimization that prepares active
speaker bits once per block while preserving gain and accumulation order. See
[host validation and limits](../../../docs/DTSX_ROUTING_PERFORMANCE.md).

BRIR byte loading also retains its parsed coefficient allocation instead of
copying it again, removing up to 640 KiB of transient storage. Header/sample
validation and convolution arithmetic are unchanged. See the integration's
2026-11-24 loading update in [DTSX_INTEGRATION.md](../../../docs/DTSX_INTEGRATION.md).

See the [workspace README](../../README.md) for support limits and build commands.
