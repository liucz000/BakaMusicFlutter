# Review and validation

## Fixes and local review

- Client 93c3c1d fixes lyric-search publication ordering: decode every row before changing the displayed rows, Track list, seen IDs or pagination. A rejected provider identity no longer leaves mismatched lists and a gray ErrorWidget. Internal WY and public WY/KG/KW also return canonical ownership.
- Client 9432811 adds hot/latest tabs, default hot, generation-fenced loading and reply threads. Rust bounds opaque context to an object, 16 KiB and depth 16, keeps quote separate and normalizes newline variants while protecting references. Flutter supports lazy thread pages, retries, folding and independent avatars. 93ea90e makes ordinary loading guidance neutral and actionable.
- Public lyric repair is ec9e107; MG repairs are 4c0e0b2 and 00afb08; the old HTML endpoint was replaced by the official native stack endpoint with native-song-ID resolution. 69de183 adds hot/latest and reply handling across six existing comment sources in both V2 and legacy distributions.
- Internal 28b0aa9 repairs QQ/KG/WY identities. 6c7abf2 adds comment sorting and threads for QQ/KG/WY/KW and preserves the independent internal transport/SSO catalog.
- Lead review found and closed: public QQ actual ReplyCnt and RepliedComments quote semantics; QQ comment IDs containing punctuation and HasMore short pages; KG root childrenid distinct from catalog/mixsong ID; HTTPS gateway thread routing; provider text normalization corrupting paths; client network-only error guidance. Public 65916af, verified by 17/17 focused tests, avoids rejecting valid root comments merely because a thread identifier is unavailable.
- Internal source files retain their original newline convention; unrelated existing plugin helpers and untracked public repository files are preserved. No credentials, diagnostics, app data, source settings or queues are modified by delivery.

## Evidence and checks

- Original search regression suite: 29 passed; model suite: 26 passed. Scoped Dart analysis had no error/warning.
- Client comments: 18/18 widget tests and 4/4 Rust comment_request tests passed. Error-guidance follow-up: 1/1 relevant widget test. Scoped analysis reported no errors/warnings; existing informational deprecation/style diagnostics remain.
- Public plugin full suite before final review corrections: 309 total, 285 passed, 24 optional skips, 0 failures. Final affected regression suite after those corrections: 124/124 passed, including lean QuickJS HTTP SDK transport. Do not conflate optional skips with executed tests.
- Internal final native-enabled plugin suite: 394/394 passed, 0 failures/skips, including 28 new sorting/thread regressions.
- Actual native QQ/KG/WY/KW requests returned hot/latest data and consecutive thread pages with distinct IDs and author avatars. KG thread response reported comments_num=2197 and used the root response childrenid. MG native-song-ID resolution and consecutive upstream comment pages were also exercised. These are interface evidence, not phone UI evidence.
- Format/diff checks passed in the implementation tasks. Independent local diff review covered the shared request contract, cursor scoping, actual source fields, quote semantics and preservation of existing plugin families.
- The verify-change skill analyzer was attempted but its installed CommonJS script is interpreted as ESM under the host package. Manual diff/document/test review provides the equivalent bounded check; no claim that the scanner succeeded. No external Claude analysis/review ran.

## KG source distinction

SSO research uses the original car edition 6.1.1 APK. The existing extractor covers 398 Retrofit GET/POST annotations across its DEX files without a literal comment route; dynamic URL and other construction paths are outside that result, so it is not evidence of absence. Original standard 20.8.8 comment protocol/config evidence identifies the separate gateway routes. The implementation preserves SSO catalog/search identity and does not forward SSO credentials into comment requests.

Internal QQ uses music.globalComment.CommentRead GetHotCommentList/GetNewCommentList/GetReplyCommentList. KG list requests use signed HTTPS gateway rank/topliked or rank/newest; thread requests use gateway index.php with commentsv2/getReplyWithLike, root childrenid and x-router m.comment.service.kugou.com.

## Remaining provider limits

Soda/Soda-K default-source comments retain actual inline replies, avatars, counts, numeric timestamps and source cursors; latest sorting and separate threads are explicitly unsupported. The one bounded PC hot/time comparison returned empty lists and did not establish ordering. Android smart_hot/time and reply routes are source evidence only for that transport. JOOX's older song-comment protobuf code and newer community-post routes were found, but a new song-comment transport was not implemented. Apple Music had no existing comments capability. These limits are not presented as completed features.

## Delivery and acceptance

The user narrowed acceptance to valid interfaces, sound logic and targeted automated checks. No new phone UI operation, MuMu session, reinstall, data clear or post-fix device claim is required or performed. Source commits are local; push and deployment remain separate and have not been performed. The rebuilt native/APK artifact is recorded below when packaging completes.

## Final arm64 artifact

- Native Android release build passed using scripts/build-plugin-android.ps1 -Targets aarch64-linux-android (Rust release build 2m43s).
- Flutter arm64 split release APK passed (Gradle 233.7s).
- ZIP inspection confirms only arm64-v8a libraries. Gradle strips debug symbols; applying the same llvm-strip --strip-unneeded operation to the rebuilt libbaka_ffi.so gives an exact byte match to the packaged library. No second build was required.
- APK size: 25961309 bytes. SHA-256: 7a8e8eed0470c97c73f56c667aafcaffe0455c27219754bb1e86f6e1e3453cd6.
- No installation, push or deployment was performed. No further interface or phone validation is scheduled.
