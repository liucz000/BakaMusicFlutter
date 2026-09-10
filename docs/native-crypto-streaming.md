# Native QMC/Luna Streaming

QMC2 and luna/CENC playback now resolves entirely through Rust. The
`baka-crypto` crate owns ekey V1/V2, QQ-TEA, MapL, RC4, AES-CTR, MP4 box
rewriting, per-sample IVs, constant IVs, and subsample encryption. The
`baka-proxy` crate provides a loopback HTTP server with Range support, so the
player and downloader can seek without buffering the encrypted file.

`baka-ffi::baka_call` intercepts `getMediaSource` results containing `ekey` or
`cek`. It starts one proxy per engine, validates the upstream URL and headers,
decrypts the key, creates a bounded session, and returns a local URL. Sensitive
key fields and upstream headers are removed from the returned source. Plain
URLs pass through unchanged.

The proxy rejects private embedded credentials, malformed Range and
Content-Range responses, compressed upstream bodies, oversized layouts/media,
invalid MP4 tables, truncated CENC metadata, and expired sessions. Sessions are
limited to 256 entries and expire after 30 minutes of inactivity.

The implementation intentionally does not claim support for CENC `saiz/saio`
auxiliary offset fallback or encrypted tracks without an `enca` sample entry;
those formats remain an explicit parity item.

Validation:

```powershell
cargo test --manifest-path rust/Cargo.toml --workspace
./scripts/build-plugin-android.ps1
```

The workspace tests include deterministic valid V1/V2 ekey vectors, QMC MapL
and RC4 boundary/split reads, CENC constant-IV/subsample/co64 cases, malformed
MP4 fuzz-style truncation checks, loopback Range/HEAD/concurrency tests, and
upstream Range failure handling.
