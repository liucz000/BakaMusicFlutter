# Accessible provider sources and migration gates

## Current primary repository status (2026-11-27)

The user-authorized rewrite of all seven standard providers in `D:/Github/Music/baka-plugins` is committed as `49cf879`. Packages declare `org.bakamusic.am/wy/qq/kg/kw/mg/bilibili`, kind `provider` and their `{platform}.v1` source protocol. Original authors, settings, source services and provider-specific lyric/key logic are retained. No old execution adapter is distributed. The separate untracked `apple/` source remains outside this rewrite.

Validation: 104 npm tests pass, 22 optional sibling-source tests skip; all seven packages pass the canonical authoring checker and execute `media.prepare` in the actual lean QuickJS host. Local native HTTP also verifies generated Apple search authorization and page metadata. This is not production deployment, source uptime, actual account authorization or device playback evidence. See that repository's archived `v2-only-provider-system/review.md` for the capability matrix.

The following inventory is the pre-rewrite baseline, retained to explain module coverage and attribution. Its candidate/gate language describes that inspection date; the primary code rewrite above has now occurred, while service/device validation remains separate.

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
