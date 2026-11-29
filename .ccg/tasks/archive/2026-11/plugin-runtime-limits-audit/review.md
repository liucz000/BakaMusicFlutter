# Audit review

Independent read-only reviews verified SDK/runtime limits and native media/download/cache scopes. Two precision findings were corrected: HTTP timeout0uses default20s rather than clamping to1ms; inflate has an explicit16MiB decompressed-output cap but no separate compressed-input cap in that helper. No external Claude call was executed, per user override.

Source checks distinguish shared host restrictions from internal/public template snapshots, ordinary managed relay per-response2GiB from whole-file limits, raw string storage from audio disk cache, and native filesystem media paths from online plugin URL acceptance. Explicit latest user scope defers foundation implementation, so this audit changes no runtime code or limit.

Validation command: cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host --locked --test storage --test v2_contract --test v2_pilot_sdk --test http_cancellation. Results:2+7+3+2=14passed,0failed. Not all numeric limits boundary-tested in this audit; no maximum media-size/device benchmark. Raw test output remains ignored under .cache/plugin-limits-audit/tests.txt. Full findings and code references: docs/PLUGIN_RUNTIME_LIMITS.md.
