# baka-dtsx-stream

Pull decoding, checkpoints and playback controls.

`Mp4Stream::open(reader, options, cancellation)` combines MP4 indexing and a
decoder session. `poll_into()` returns interleaved PCM in `StreamOptions.output_layout` order, bounded preroll
progress or EOF. The application selects native 5.1/5.1.4; the library default
remains stereo. Buffer lengths and byte offsets must use the selected channel count. `seek_to_sample()` uses presentation sample frames and restores
complete checkpoint state before preroll. The default checkpoint budget is 8 MiB.

Optional features, both disabled by default:

- `certified-seek`: explicit blocking `prepare_seek_to_sample()` with bounded
  workers, complete state checks and sequential fallback.
- `playback`: a source-owning worker with coalesced seeks, pause/backpressure and
  a preallocated PCM queue. It also enables `certified-seek`.

Reader I/O must support cancellation/timeouts. Playback Sink callbacks must be
nonblocking and must not reenter controls. Use one Sink adapter and explicit
`shutdown(&mut sink)` to flush external samples and join. The crate does not
implement a platform audio device or promise universal cold-seek latency.

See the [workspace README](../../README.md) for support limits and build commands.
