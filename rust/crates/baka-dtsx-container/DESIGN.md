# DTS UHD container import

Source and generated tests are imported unchanged from the base and per-file fix revisions in
`../baka-dtsx-core/UPSTREAM.json`. Run `python scripts/sync-dtsx.py --check`
from the project root to verify all three crates. Cargo manifests are owned by
the application workspace. Decoder changes belong in the upstream repository.

The proxy owns original-source access, cancellation, WAV byte-range mapping and
platform output integration. No music or PCM file cache is introduced. The
supported application output is native 5.1/5.1.4, without object or HPX rendering.
The pin records the multichannel base revision and per-file committed LFE fix;
newer unfinished upstream work is excluded. WAV platform mapping belongs to the
proxy: DTS heights explicitly map to WAVE top positions, preserving topology
and discrete channels but not exact DTS speaker angles.
