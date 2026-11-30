# Durable lyric cache

Successful lyric responses are stored in SQLite under the configured application support root, separated by provider and configuration, with full typed request inputs in hashed keys. No age or global count eviction is applied to disk lyrics. Each body is limited to 16 MiB. Memory remains bounded at 64 MiB per cache instance, with the existing entry counts; lyric memory entries have no time expiry.

Ordinary requests consult saved bodies before initializing a host. Refresh bypasses saved bodies and only accepted successful results replace saved data. Empty or failed refreshes preserve durable bodies. Runtime publication checks still enforce workspace, registry and account ownership, including cache-hit paths. The memory publication fence also protects disk writes from superseded ordinary responses. Authentication changes invalidate the provider/configuration namespace. Storage failures remain nonfatal and are logged for invalidation; persistence requires a writable application support directory.

Selected-source identity remains in existing queue persistence. Original local sidecars retain their existing direct-read path. No new provider capability or public FFI symbol is introduced.
