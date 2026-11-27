# Plan

1. Trace playlist/chart labels and V2 tags against original provider output. Keep provider package IDs as identity and display only the current manifest name.
2. UI worker owns discovery browsing presentation and its widget regression coverage. Fix raw package-ID labels and the display-name capability lookup mistake without changing routing identity.
3. Lead owns Rust discovery normalization and native tests. Reconstruct grouped categories from existing V2 flat group/category metadata, merge page fragments, and preserve typed IDs, metadata, ordering and pins.
4. After provider analysis, preserve full category/pinned information at the provider-output boundary if missing, with direct legacy fixtures and provider regression checks. Keep sibling repository work isolated and avoid unrelated dirty files.
5. Run native and focused Flutter regressions, static checks and independent local review. Record exact evidence, archive tasks and create atomic commits without pushing.
