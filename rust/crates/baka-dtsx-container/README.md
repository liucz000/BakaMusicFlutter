# baka-dtsx-container

Bounded MP4 indexing and timeline mapping.

`Mp4Index::read()` indexes a seekable source without decoding audio. Use
`read_sample()` with a reusable buffer for indexed packets. `PcmTimeline` maps
supported presentation edits to sample-frame ranges.

Fragmented MP4, external data references and unsupported edits/configurations are
rejected. Limits bound metadata and sample sizes. The caller owns source identity,
authorization and I/O cancellation. The container crate provides no decoder or
network transport.

See the [workspace README](../../README.md) for support limits and build commands.
