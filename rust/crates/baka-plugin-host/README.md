# Baka plugin host

Runs third-party music plugins in isolated QuickJS runtimes. Native shims provide
HTTP, cryptography, timers and `baka/storage` durable strings. Application hosts
must call `configure_storage` with an absolute application-support directory.

New providers use the [V2 contract](../../../docs/design/plugin-v2/SPEC.md)
and `plugins/v2` authoring fixtures. A strict first-line `// @baka-provider 2`
marker selects `new_v2_with_network` and `load_v2_script` in the application:
the native SDK profile avoids npm/Buffer/LX compatibility bootstrap. The manifest
is still validated; marked legacy/invalid sources fail without fallback.
Unmarked V2 exports are also accepted by `load_musicfree_script` for compatibility
and retain that profile's bootstrap cost and globals. No permission sandbox or
measured speedup is implied by the profile.

`call_entry("v2:search", &[request])` invokes a declared capability directly.
The Rust adapter also accepts existing positional methods and translates lazy
numbered pages to opaque cursors. Only cursor metadata is cached (32 query keys,
256 cursors per key, 2048 bytes per cursor); no result pages are prefetched.
Collection metadata can be fetched separately through `collections.get` on the
first page. SDK HTTP shares native call cancellation and workspace admission;
lyrics retain native parsing/decryption.

Run `cargo test -p baka-plugin-host` from `rust/`. See
`../../../docs/PLUGIN_IMPORT_COMPAT.md` for storage API and compatibility limits.
