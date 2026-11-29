# Final review and verification

All existing comments-capable internal/public platforms audited independently; confirmed image mappings repaired for internal QQ/KG/KW and public QQ/KG/KW/Bilibili V1/V2. See research.md for positive source evidence and unproven attachment schemas. Do not claim the latter as complete image parity. Shared client image rendering works with canonical descriptors for all providers.

Local read-only review (external Claude prohibited) initially found missing active artwork epoch notification and real WorkspaceShell popup/back regression; fixed with shared read-only epoch notification after cache eviction, keyed image-state invalidation, scope-captured failure fallback and real managed binding/WorkspaceShell tests. Final client review Critical0/Warning0. Internal9fc551a reviewed Critical0/Warning0. Publicb0484b0 review found KG pure-image quoted parents, Bili alternate pinned slot, and KW direct URL signature-byte preservation; fixed in2c5c843 and re-reviewed Critical0/Warning0.

Client validation:
- cargo test --manifest-path rust/Cargo.toml -p baka-ffi --locked comment_request:6passed.
- cargo build --manifest-path rust/Cargo.toml -p baka-ffi --locked:passed; copied built DLL to ignored workspace location before bridge/widget checks.
- Comment image/model/page/workspace tests:33passed (8image,21page,4workspace); last4 rerun after stronger RawImage decoded-frame assertion:passed.
- flutter test --no-pub test/comment_images_bridge_test.dart:1passed; actual provider JS -> native normalization -> Dart model, including image-only root/reply/quote, old text-only compatibility.
- Three mandatory navigation suites:24passed.
- workspace_artwork_transport_test:11passed.
- Scoped Dart analyzer:0errors/0warnings/3Material import deprecation infos. Format/diff checks passed. verify-change analyzer passed with installed CommonJS compatibility copy; explicit review and tests remain authoritative.

Provider validation:
- Internal full suite528total:521passed,7optional skips,0failed. Root additionally enabled native probe and ran internal-provider-comments + internal-comment-images:20passed,0skip.
- Public final full suite with real native probe593total:569passed,24environment-dependent skips,0failed; targeted122passed. Four public providers execute image fixtures through actual QuickJS HTTP, preserving original signatures, identity and pagination.

Publication:
- Internal9fc551a pushed. Exactly QQ/KG/KW templates updated with If-Match;7raw readbacks exact,12existing-credential personalized downloads passed integrity/version/native-lean admission;health/build unchanged and ready. All4configured origins match changed bytes and health/ready.
- Public2c5c843 (includingb0484b0) pushed;GitHub Vercel status success.12V1/V2 downloads across6comment platforms match current versions;all6V2 pass native-lean admission.
- Live downloaded internal QQ/KG/KW through real FFI comments.list retain1/8/1 image-bearing roots respectively (19/20/100 normalized comments). Live downloaded public QQ/KG/KW/Bili through same native path retain1/8/1/1 pictured roots (19/20/100/3 normalized comments). Private captures/credentials/scripts remain ignored; only counts/evidence recorded here.

No device/Apple build proof or client push. Private ignored IOS_STATUS kept current. This feature requires a rebuilt client and updated plugin subscription; old clients intentionally ignore optional new image descriptors.
