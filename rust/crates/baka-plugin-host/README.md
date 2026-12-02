# Baka plugin host

Executes only canonical V2 packages in isolated QuickJS contexts. Every source
starts with the exact `// @baka-provider 2` first line and synchronously exports
`{manifest, handlers}`. Shared `baka-core::plugin_contract::PackageManifest`
validation is authoritative for identity, kinds, sources and capabilities.

`PluginHost::new` and `new_with_network` install the same generic native SDK.
`load_v2_script` requires manifest ID to equal the host/storage ID. No legacy
script loaders, npm modules, Buffer, DOM or LX event runtime are installed.
`manifest()` returns a complete validated snapshot, including author and metadata.
`inspect_source(source, variables)` evaluates metadata in a disposable context
with no persistent storage, initialization I/O or handler calls.

`limits` centralizes source admission (10 MiB), HTTP responses (32 MiB),
per-plugin durable UTF-8 key/value storage (20 MiB), byte/zlib operations
(32 MiB), and the QuickJS heap ceiling (256 MiB). V2 providers can read these
byte counts through frozen `sdk.limits`; older clients lack that object.
Provider snapshot budgets remain independent. See
`docs/PLUGIN_RUNTIME_LIMITS.md` at the repository root for the full inventory.

`call_entry("search", &[request])` dispatches exactly one named object to a
declared capability. Paged responses retain opaque cursors without page-number
projection or hidden metadata calls. Successful account changes retire in-flight
pages. Native HTTP, timers and storage retain call cancellation and lifecycle
shutdown guards. `plugin_network::PluginNetwork` shares proxy/workspace transport
policy; probing is an explicit caller operation. Native lyrics retain parsing,
repair, decryption and export; provider business mapping remains plugin-owned.
The optional authenticated session service owns its supported wire protocol.

For independent HTTP cancellation, use
`const transfer = sdk.http.start(options)`, await `transfer.promise`, and call
`transfer.abort()` when needed. Abort closes the native request, rejects its
pending promise and is idempotent; other requests continue. Registration happens
before the native future is polled, including immediate abort. Existing
`sdk.http.request(options)` retains its promise API and call/workspace ownership.
Tokens are allocated as opaque native strings; stale registration cleanup cannot
remove a later request reusing a raw internal ID.

For supported authenticated services, feature-detect `sdk.session` before use.
`sdk.session.open(config)` validates configuration and returns a runtime-local
handle without making requests. `request(handle, options)` starts the handshake
on demand and reuses the session; `start` returns a promise and an independent
abort function. `close(handle)` cancels pending work and releases the handle.
Close handles when replacing account/configuration state. Handles and session
keys are never shared between plugin runtimes. Installation, opening a handle
and idle time do not trigger requests or renewal timers. Native bootstrap supplies
the installed app version before plugins execute; unavailable metadata rejects
session requests. Plugins cannot override application identity fields.

Call `configure_storage` with an absolute application-support directory. Native
storage is bound only after manifest identity validates. Use `examples/v2_probe`
for canonical package diagnostics. Run `cargo test -p baka-core -p baka-plugin-host`
from `rust/`; these tests are separate from live-provider/device evidence.
