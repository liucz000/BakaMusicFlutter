# Plan and final scope

1. Diagnose the lyric result ownership mismatch and stage decoded search pages before publishing rows. Keep canonical identity validation strict.
2. Implement independently owned changes in three repositories: the Flutter/Rust client, public baka-plugins templates, and internal LyraMesh templates. Never replace one plugin family with the other.
3. Use local platform research and the LX reference for real hot/latest endpoints, scoped cursors, quoted parents and on-demand reply threads. KG SSO research is car edition 6.1.1; preserve its catalog identity and keep comment gateways separate.
4. Run targeted local tests and bounded successful upstream requests. Review the cross-provider contract and fix concrete findings. Do not invoke external Claude, use MuMu, automate phone navigation, or repeat completed validation.
5. Rebuild the changed Rust Android library and arm64-only Flutter release APK. Verify its ABI and that the packaged native library matches the rebuilt file after the same Gradle symbol stripping. Device acceptance is no longer required by the user.
6. Commit coherent completed changes and archive task records. Report genuine remaining provider limitations and delivery status. Do not push or deploy without authorization.

## Delivered contract

- Default `sort=hot`; client sends canonical `hot|latest`.
- Cursor scope includes entity, sort, page limit and opaque replyContext. A thread query reuses comments.list.
- replyCount is the upstream count, replies are actual available children, quote is a referenced parent. They are never interchangeable.
- Thread expansion loads and paginates lazily, preserves fold state, and ignores stale results after sort changes. Each reply renders its own avatar.
- Rust handles generic text normalization; Flutter owns typography, layout and folding. Legacy public templates additionally normalize text at their existing execution boundary.

## Intentional boundaries

Soda/Soda-K have repaired song grouping and inline replies but latest sorting and independent thread loading remain unsupported. The available Android routes do not establish compatibility with the existing PC transport. JOOX and Apple Music have no newly added comments capability in this change; lack of current integration is not proof that an upstream service does not exist.
