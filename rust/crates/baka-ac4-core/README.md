# Baka AC-4 core

Pure Rust packet decoder (upstream 0.2.0) imported from the standalone open-source
[baka-ac4 repository](https://github.com/Zencok/baka-ac4).
The app owns this Cargo manifest and integration adapters. Algorithm sources,
tests, fixtures and examples are imported unchanged and pinned in `UPSTREAM.json`.
The upstream GPL-3.0-or-later license and attribution are retained in `LICENSE`
and `NOTICE`.

```powershell
python scripts/sync-ac4-core.py --check
python scripts/sync-ac4-core.py --upstream ../baka-ac4
cargo +1.100.0 test --manifest-path rust/Cargo.toml -p baka-ac4-core --release
```

Run synchronization from the app checkout. It refuses to overwrite modified
imported files or import an uncommitted core. Make algorithm changes upstream,
validate and commit them there, then explicitly import that revision here.
No sibling checkout is needed to build this application.
Keep imported files byte-identical to upstream; do not reformat them with a
workspace-wide formatter. Git attributes preserve their original line endings.

`decode_frame_into` consumes one compressed packet and reuses caller-owned
planar f32 buffers. Full QMF processing is the default. The imported core also
provides explicit opt-in dynamic A-JOC object reconstruction and speaker rendering
to stereo, 5.1, 7.1, 5.1.4 and 7.1.4. The application's existing Android packet
adapter and PCM proxy retain the default channel-coded mode; this import does
not enable A-JOC playback or establish device support for those layouts.
Bed/mixed object assignments remain unsupported; real-stream validation of
ACPL's success path remains pending.
Debug parsing has large temporary stack frames; upstream debug robustness
tests use a dedicated 64 MiB thread stack. Production Android native libraries
must use the optimized release build.

See the repository's root README for application platform status. A decoder
unit test does not establish playback support on a particular device.
