# Local review and validation

## Result

No Critical or Warning findings remain in this scoped client change. External Claude was not invoked, per the machine-wide override. No device/UI operation, deployment, plugin edit or search-fix edit was performed.

## Implementation reviewed

- Provider-owned hot/latest sorting, hottest by default. A sort generation retires late rows, errors and loading finalization; row PageStorage paths also isolate old reply subtrees.
- The existing comments.list named request now accepts the typed Dart sort and optional opaque replyContext. Rust defaults missing sort to hot, validates exact sort values and bounded object contexts, and preserves replyCount, independent quote and real reply identities.
- Expanding a thread triggers one first-page request only when replyContext is present. Authoritative thread pages replace previews; pagination deduplicates IDs, failures retain rows/cursor for retry, and folding retains fetched state. No eager N+1 thread fetches.
- Missing/failing reply avatars use the shared artwork person's placeholder; quote authors are independent of reply authors. Without a thread context the count reflects only actual available replies.
- Rust handles CR/LF, literal escape breaks, slash-n prose and HTML break tags while retaining URLs and recognizable file paths. Flutter handles width-aware content folding and bounded nesting indentation.
- Ordinary error/unsupported messages no longer display provider internals. Technical error and stack details remain logged. English/traditional Chinese catalog regenerated from the JSON sources.

## Final checks

- `D:/flutter/bin/flutter.bat test test/music_comments_page_test.dart --reporter expanded`: **18 passed**. Covers pagination retry/refresh, hot/latest request ordering, stale results/errors before and after active completion, avatars, real multi-reply expansion, on-demand thread retry/paging/folding, retired thread completion, quote counts, and narrow/landscape/large-text layout.
- `cargo test -p baka-ffi --lib comment_request::tests -- --nocapture` from rust: **4 passed**, 0 failed. Includes the real QuickJS host's default/explicit sort and thread-context forwarding, original entity preservation, newline/reference guards, multiple reply identities and bounded quote/context normalization. One pre-existing dead-code warning for baka_reload_plugins.
- `D:/flutter/bin/flutter.bat analyze --no-fatal-infos lib/features/comments/music_comments_page.dart lib/data/model/music_comment.dart lib/rust/bridge.dart test/music_comments_page_test.dart`: exit 0; no errors/warnings. 15 pre-existing SDK Material deprecation/legacy bridge style infos remain outside this change.
- Targeted Dart formatting, `rustfmt --check --edition 2024 rust/crates/baka-ffi/src/comment_request.rs`, and scoped `git diff --check`: passed.

## Limits

Providers must supply a valid real thread context to retrieve additional replies; this change cannot manufacture replies, avatars or unsupported sort endpoints. Upstream endpoint validation belongs to the parent/plugin tasks. Host/widget tests are not device evidence. No new standalone FFI export was added. No new project-wide spec rule was necessary beyond existing pagination/ownership rules.
