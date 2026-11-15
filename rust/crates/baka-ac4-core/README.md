# Baka AC-4 core

Pure Rust packet decoder imported from the standalone open-source
[baka-ac4 repository](https://github.com/Zencok/baka-ac4).
The app owns this Cargo manifest and integration adapters. Algorithm sources,
tests, fixtures and examples are imported unchanged and pinned in `UPSTREAM.json`.
The upstream GPL-3.0-or-later license is retained in `LICENSE`.

```powershell
python scripts/sync-ac4-core.py --check
python scripts/sync-ac4-core.py --upstream ../baka-ac4
cargo +1.100.0 test --manifest-path rust/Cargo.toml -p baka-ac4-core --release
```

Run synchronization from the app checkout. It refuses to overwrite modified
imported files or import an uncommitted core. Make algorithm changes upstream,
validate and commit them there, then explicitly import that revision here.
No sibling checkout is needed to build this application.

`decode_frame_into` consumes one compressed packet and reuses caller-owned
planar f32 buffers. Full QMF processing is the default. Object coding is
unsupported; real-stream validation of ACPL's success path remains pending.
Debug parsing has large temporary stack frames; upstream debug robustness
tests use a dedicated 64 MiB thread stack. Production Android native libraries
must use the optimized release build.

See the repository's root README for application platform status. A decoder
unit test does not establish playback support on a particular device.
