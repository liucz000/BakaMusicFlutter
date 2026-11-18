# Baka plugin host

Runs third-party music plugins in isolated QuickJS runtimes. Native shims provide
HTTP, cryptography, timers and `baka/storage` durable strings. Application hosts
must call `configure_storage` with an absolute application-support directory.

Run `cargo test -p baka-plugin-host` from `rust/`. See
`../../../docs/PLUGIN_IMPORT_COMPAT.md` for storage API and compatibility limits.
