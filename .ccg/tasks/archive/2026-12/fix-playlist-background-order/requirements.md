# Requirements

Explicit playlist artwork retains priority. Otherwise use the first nonblank artwork in saved custom membership order, falling back to source order when no custom order exists. Filtering, title/artist/reverse display sorting and queue state must not alter this choice. Restore the same choice after reopening; refresh/removal must resolve against current membership. Do not treat generated library thumbnail fallback as explicit artwork. Keep artist and album rules unchanged. Use existing Rust ordering and async large-list path. Missing/failed replacement artwork uses the default surface after loading settles.

Scope: shared collection detail, library playlist entry and focused regression coverage. No new preference or storage schema. Native local playlists already use membership order and are not the custom-order bug path. No navigation/theme changes. External Claude is disabled by machine policy; perform local review.
