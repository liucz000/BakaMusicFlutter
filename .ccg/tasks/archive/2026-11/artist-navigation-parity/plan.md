# Artist navigation and collection parity

User scope: unify song-menu artist navigation from search/player and direct artist search. Repair missing artist avatars and failed/empty artist songs/albums, separating public and internal plugin APIs. Exclude public AM. Preserve provider ownership and original platform interfaces; do not introduce client per-platform image guesses.

1. Client owner traces song-more navigation, artist identity/avatar normalization and detail header hydration, shares one artist reference/enrichment path, and tests both entry points plus artist-page metadata merging.
2. Internal owner diagnoses WY/KW/JOOX artist images, KG artist music/albums errors and Soda/Soda-K empty artist collections, using the actual internal endpoints and source-shaped/native tests. QQ is the working reference.
3. Public owner diagnoses WY/KW/KG/Bilibili image metadata and MG artist-song failure; repair V1 and V2 consistently without adopting internal APIs. Leave AM untouched.
4. Root reviews repository changes together for canonical artist identity/type/cover contracts, runs appropriate client/plugin checks, verifies real upstream cases, commits coherent changes, pushes/deploys only authorized plugin repositories, archives tasks.

Parallel ownership is by repository. Agents must not spawn further agents or touch each other's repositories. External Claude calls are prohibited by machine-wide user override; local analysis/review replaces them. Native/application logic belongs in Rust where applicable; Dart owns UI/routing.

## Confirmed analysis

Search/player song More already share the same UI entry. Native singer reconstruction loses opaque artist fields/artwork aliases; header hydration and merge paths differ between song/album loads. Artist pages need declared entities.get hydration with stable ownership and nonempty metadata merging. Real client source requests are song collection limit100, artist album limit30, search limit30. Internal Soda track refs use a user/account ID instead of artist ID. Public MG template emits malformed JSON in unused subTitle1 and its old Axios-only transform did not execute in maintained V2. KW/Bilibili lack artist metadata hydrators for bare refs; WY existing artist detail endpoint has an image and needs the client hydration fix. Internal KG must be measured at actual client widths before declaring source failures resolved.

## Image-loading scope update

Root cross-check found a verified NetEase artist original image of12132197bytes exceeded the real client10MiB loader cap. Both plugin owners normalize original NetEase artist CDN URLs using supported param500y500 (verified285041bytes), retaining existing query/fragment semantics. User explicitly then requested raising client loading limit to20MiB. Client owner handles Dart/native bounds and linked image publication path as an additional atomic change, while preserving the thumbnail optimization and unrelated tag/download caps.
