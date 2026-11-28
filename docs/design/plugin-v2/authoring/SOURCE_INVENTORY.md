# Accessible provider sources and migration gates

## Current primary repository status (2026-11-27)

The earlier `49cf879` migration incorrectly mixed internal LyraMesh and public provider implementations. That migration was discarded: the public repository was reset to its latest V1 baseline `20bfcc9`, with a local recovery reference retained. V1 templates and source routes remain unchanged. A separate public V2 family now lives in `baka-plugins/plugins/v2`, uses `cc.baka.{am,wy,qq,kg,kw,mg,bilibili}` and starts uniformly at `1.0.0`.

Public V2 uses its own public upstream logic, including QQ uniform playlist requests and Kugou command/gcid APIs. It never imports LyraMesh internal business implementations. Distribution uses `/api/v2/subscription` and `/v2/plugins/{platform}` with optional `.json`/`.js` route aliases. Manifests retain original authors and settings; runtime HTTP/crypto/byte operations use the generic SDK. Provider import snapshots preserve source IDs and authenticated share details during native cursor enumeration. External resolver selection accepts every direct `cc.baka.<series>` main provider declaring `media.prepare`, including future series, when the resolver supports its actual declared `sourceId`; it does not use a fixed package/source-pair allowlist.

LyraMesh remains independent: `lyra.mesh.{qq,wy,kg,kw,joox,soda,soda-k}`, QQ rendered variants `.l1/.l2`, all `1.0.0`, with original internal upstream behavior. Both families use consistent multiline manifests and LF formatting. Internal providers resolve their own media.

Local evidence: all seven public packages load in actual lean QuickJS; a 250-song QQ journey respects 30-item requests without gaps/duplicates, and the real FFI import enumerator preserves all 250 tracks with one upstream fixture fetch. Internal validation passes 227 Node tests including actual-host preparation and local HTTP. The public repository contains separate original-provider, source-distribution and native regression suites. These results establish local behavior, not remote service availability, authorization or device playback.

The inventory below describes the preserved public baseline and feature coverage. Historical candidate/gate language is retained as source context, not a claim that public and internal providers share an implementation.

Inspected locally on 2026-11-26. This is a source inventory, not evidence of running these providers or authorization to redistribute them. No provider code, credential, endpoint token or private key has been copied into this kit.

The separate repository `D:/Github/Music/baka-plugins` contains actual provider sources. Its README explicitly distinguishes it from the desktop app and says there is no repository-wide LICENSE; applicable file/third-party permissions must be checked before modification or redistribution. Do not infer AGPL coverage from `D:/Github/Music/BakaMusic/LICENSE` or coverage from this Flutter repository's Source-Available License. Perform a file-specific notice/dependency audit with the source owner before publishing a migrated provider.

The following method inventory is static inspection. It does not certify that any remote service currently works. Paths are relative to that separate `baka-plugins` repository.

| Source | Observed source functionality | Candidate V2 work / gates |
|---|---|---|
| `plugins/wy.js` | search, media, lyrics, entity/artist metadata, albums, sheets, artist works, charts, playlist tags/feed, hot search, daily, comments, MV, share, sheet import | Broad catalog candidate; native HTTP/crypto mapping, account-dependent daily, all-page import and quality regression required |
| `plugins/qq.js` | same broad families, without a separately observed artist-info method | Broad candidate; retain opaque identity/signing fields and test daily, MV and pagination |
| `plugins/kg.js` | broad families including artist info and daily | Broad candidate; retain hashes and lyric-search context, verify chart cursors, image mapping and full imports |
| `plugins/kw.js` | broad catalog, hot search, daily, comments, MV, share and import | Broad candidate; verify daily account isolation and page counts, replace npm shims with native SDK |
| `plugins/mg.js` | broad catalog, hot search, comments, MV, share and sheet import; no daily method observed | Candidate for declared supported families only; do not advertise daily/auth based on other providers |
| `plugins/bilibili.js` | broad catalog, hot search, comments, MV, share, sheet and item link import | Candidate; preserve audio/video identity and source headers, validate link/type distinctions |
| `plugins/am.js` | search, media, lyrics, albums, artist works, `getAppleMusicKey` | Generic catalog could migrate; use dedicated `media.license` callback bridge, retain native Apple envelope and verify actual playback before claiming parity |
| `apple/source.js` | separate source adapter artifact rather than the standard named-method catalog | Classify its event/source contract before migration; do not assume a full provider or reuse it as an auth callback |

No `recognize` implementation was found by the selected named-method scan of these seven standard provider files. This does not rule out other/private recognizers. A real recognition provider needs authorized service access, documented PCM transport, actual candidates and playback verification; the full template provides none of those proofs.

The sibling repository also has existing tests under `tests/` for provider daily, playlist import, chart pagination, artist totals, image handling and Apple behavior. They are useful behavior references for a future authorized rewrite; their presence is not a passing result for V2. Do not import its ignored artifacts, deployment configs, network captures, `.workbuddy` patches, `.git` history or account data into this repository.

The desktop repository's `docs/plugin-templates/{minimal-plugin.js,full-plugin.js,lx-source.js}` are V1 authoring examples, not production music services. Its `src/shared/plugin-manager/main/internal-plugins/local-plugin.ts` is application-owned local functionality, outside the provider migration scope. Its `plugins` path is ignored and was not present in the inspected checkout. Adjacent standalone source files such as `D:/Github/Music/{gdstudio.js,kw.js,qmc_v2.js}` are not imported or licensed by this inventory.

Migration acceptance for any real provider: resolve license/owner permission; remove embedded secrets; replace npm compatibility helpers with documented SDK calls; retain identity and field mappings; implement explicit noncycling cursors; test empty/error/auth/account changes; test metadata, real qualities, lyric formats, comments, MV and links where declared; compare full collection snapshots before atomic import; verify independent source update/rollback; then obtain actual host and device/service evidence. Until those gates pass, label the work as a candidate or fixture, not a completed production migration.


## LyraMesh V2 pilot (separate source repository)

The user-authorized `D:/Github/Music/LyraMesh` pilot now contains seven V2 templates / eight distributed variants: QQ L1/L2, NetEase, Kugou, Kuwo, JOOX, Soda and Soda-K. This does not migrate the separate `baka-plugins` repository inventoried above. Provider-specific lyric/key protocols remain in plugin source; the host supplies generic services. Server publication, actual lean-host results and remaining account/device limits are recorded in LyraMesh `docs/plugin-distribution/V2_PILOT.md`. Preserve original author attribution, full setting/import hints and supported-type/quality declarations when migrating, rather than rebuilding only callable handlers.
