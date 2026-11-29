# HCPP value and maintenance assessment

Date: 2026-11-29. Analysis only, using the explicitly requested `value-realization` skill at `C:/Users/Muse_smile/.agents/skills/value-realization/SKILL.md`. No release policy, application source, installed app or experimental build was changed by this assessment.

## Recommendation

Use the official pinned Flutter stable engine with HCPP explicitly disabled for ordinary releases. Preserve the custom patch, tests and findings as an experiment without making it a mandatory release dependency. Reconsider when an actual BakaMusic workload demonstrates a material, repeatable benefit over the HCPP-off control, or an official supported engine incorporates the required behavior and passes device checks. This recommendation is based on present evidence, not a claim that HCPP can never help.

## 1. Value clarity: yellow

Listeners value smooth lyrics, responsive controls, reliable resume and uninterrupted playback. HCPP addresses native surface composition and presentation; enabling it does not add a decoder, improve sound quality, or extend native lyric format support. Baka's ordinary UI is Flutter; the inspected MV controller uses the standard video_player constructor without explicitly requesting a platform view. No direct AndroidView/PlatformViewLink integration was found in lib. Platform-view composition improvements therefore have limited demonstrated relevance to current listening journeys. HCPP also changes the Vulkan main swapchain, so the lack of AndroidViews does not establish that the feature has zero possible benefit.

The patch's measured value is correctness on the tested API37 device: the previously reproduced callback errors disappeared during short exercised phases. The official-engine/HCPP-off control had already avoided the same errors. Decision question: which user-visible problem remains with HCPP off that justifies carrying an engine patch?

## 2. Value timeline: red for default adoption

The short device check provides immediate engineering feedback. A user benefit beyond the existing off control has not been established. Broad confidence still requires resource-growth, lifecycle, API34/35, rendering and sustained-workload evidence; passing three release-buffer native tests cannot replace this coverage.

The preceding session reported roughly 25 minutes for one local cold engine build. Reusing an unchanged engine avoids rebuilding it for ordinary Dart/application changes; this is not a per-APK 25-minute tax. Recurring costs include source/toolchain pins, engine upgrade rebasing, native compilation when inputs change, provenance/symbol handling, CI cache misses and device regressions. Decision question: does the anticipated improvement outweigh delaying core playback and product work on every relevant engine upgrade?

## 3. Value perception: yellow for correctness, red for performance claims

The smoke record establishes three cold starts, five Home/return cycles and the observed HCPP/Vulkan activation with zero matched callback errors or crash candidates. Automated playback remained BUFFERING; the user subsequently changed tracks and confirmed normal playback. Preserve this distinction.

The earlier matched off/on/off investigation observed approximately 8.34 ms median presentation intervals on both paths, under uncontrolled routes, logging and thermal conditions. It establishes neither a performance advantage nor equivalence. No controlled lyric-frame tail latency, interaction latency, power or prolonged resource result supports adopting the custom path. Quiet logs provide diagnostic confidence; an observable improvement for listeners requires evidence in their actual journeys. Decision question: can a repeatable blinded or instrumented comparison identify the improvement without looking at the feature flag?

## 4. Value discovery: red for current product investment

Listeners can experience smoother lyrics or better resume without learning an engine setting. Introducing a user HCPP switch would move a platform responsibility into listening flows and would not resolve the lack of demonstrated benefit. Keep experiments in developer builds. A future reproduction of a substantial presentation problem in the off control is a useful trigger for renewed investigation. Decision question: what listening journey becomes materially better or possible only with this dependency?

## Official API36 adoption check

The public Android API has two distinct calls. `ASurfaceTransaction_setBuffer` is available from API29. `ASurfaceTransaction_setBufferWithRelease` is available from API36, and Android recommends preferring it from that level. The new callback supplies per-buffer reuse notification and an owned release-fence FD; Android explicitly warns against also releasing that buffer through OnComplete. The recommendation does not say the old API is removed on API36.

Primary reference: [Android NDK SurfaceControl API](https://developer.android.com/ndk/reference/group/native-activity#asurfacetransaction_setbufferwithrelease).

Checked the project's unchanged official stable SDK at framework `ae9b586f34a8443573f82ef57c3bf914a908cbf7`: the Impeller SurfaceTransaction uses the old setBuffer, and its proc table contains no setBufferWithRelease entry.

Also fetched the official master commit through the GitHub API: `c02bb08098caf0a4c6092bf4fcb283e68d9ba509`, committer date 2026-11-28. Fetched these exact pinned files, separately from browser-cached master views:

- [surface_transaction.cc, line 82](https://github.com/flutter/flutter/blob/c02bb08098caf0a4c6092bf4fcb283e68d9ba509/engine/src/flutter/impeller/toolkit/android/surface_transaction.cc#L82): still calls ASurfaceTransaction_setBuffer.
- [proc_table.h, line 68](https://github.com/flutter/flutter/blob/c02bb08098caf0a4c6092bf4fcb283e68d9ba509/engine/src/flutter/impeller/toolkit/android/proc_table.h#L68): old API29 entry, no setBufferWithRelease entry.
- [ahb_swapchain_impl_vk.cc, line 233](https://github.com/flutter/flutter/blob/c02bb08098caf0a4c6092bf4fcb283e68d9ba509/engine/src/flutter/impeller/renderer/backend/vulkan/swapchain/ahb/ahb_swapchain_impl_vk.cc#L233): transaction completion callback; line 376 obtains the previous release fence.

Thus the inspected official HCPP/Impeller path has not adopted the API36 per-buffer interface even on this master snapshot. This is not evidence that no contributor is working on a migration or that all Android36 support is absent. Official [PR194591](https://github.com/flutter/flutter/pull/194591) was merged on 2026-10-21 and fixes related HCPP frame synchronization/ordering; it is distinct from the API36 interface migration. Official [platform-view documentation](https://docs.flutter.dev/platform-integration/android/platform-views) still describes HCPP as experimental and opt-in, requiring API34+ and Impeller Vulkan.

## Related public issues and pull requests

Rechecked current state through GitHub's REST API on 2026-11-29; browser-cached issue pages can show older status. Searching `repo:flutter/flutter "setBufferWithRelease"` returned zero issue/PR results with incomplete_results=false. This is a bounded negative search result, not proof of no unpublished work or differently named proposal.

| Item | Current state | Relationship to this investigation |
| --- | --- | --- |
| [Issue194852](https://github.com/flutter/flutter/issues/194852) | Closed 2026-11-16 | Same buffer-not-found callback text on Pixel/Android17/Vulkan. A maintainer requested details of actual stuttering; the final bot comment closed it for insufficient additional information. Do not interpret the closed status as a proven fix. |
| [PR194591](https://github.com/flutter/flutter/pull/194591) | Merged 2026-10-21 | Frame batching/traversal synchronization and callback ordering. Related correction, not an API36 setBufferWithRelease migration. |
| [PR192969](https://github.com/flutter/flutter/pull/192969) | Merged 2026-10-12 | SurfaceControl.Transaction use-after-free: publication ordering and Java object lifetime while native writes. This fix is already present in the pinned stable SDK. |
| [PR196488](https://github.com/flutter/flutter/pull/196488) | Open, not merged | Creates HCPP overlays on the raster thread and defers reparenting to the UI thread to avoid a teardown/resize deadlock. Different from the per-buffer release issue. |
| [Issue197221](https://github.com/flutter/flutter/issues/197221) | Open | Samsung proximity screen-off DMA-BUF growth/LOW_MEMORY under Vulkan/HCPP, with callback errors. Relevant resource-stress lead; no proof of the same cause or of a BakaMusic leak. |

The [maintainer's comment on Issue194852](https://github.com/flutter/flutter/issues/194852#issuecomment-6423589507) explicitly asks for the user-visible stuttering impact rather than prioritizing printed statements alone. That is consistent with treating the current callback regression as useful diagnostic work while requiring concrete performance evidence before making the custom engine mandatory.

## Current state and practical choice

The phone still has the HCPP-enabled experimental APK from the preceding smoke test. The unfinished working-tree integration also requires a custom bundle in scripts/build-release.ps1 and makes android-release.yml depend on the engine build workflow. Manifest false alone does not disable the current custom app path: HcppRuntimePolicy supplies an enabled shell argument when its native probe succeeds. Adopting the recommendation therefore needs a separate coherent implementation change across runtime policy and release selection; it has not happened merely by making this recommendation.

The stripped bundle's symbol-layout verification remains unfinished in the earlier engine task. The tested 60.56 MiB APK contains unstripped native symbols; that temporary artifact size should not be treated as an unavoidable ongoing custom-engine size penalty. Conversely, correcting that layout does not eliminate upgrade and regression costs. The CI's 45 GiB free-space check is a precondition, not a measured artifact size or local disk consumption claim.

The completed experiment provides reusable diagnostic and regression evidence. Existing investment does not, by itself, justify mandatory production adoption. Reuse the patch and tests if the expected benefit later becomes measurable; prioritize the official stable/off path for current delivery.

## Validation and review

Read the archived matched-payload study and device smoke report, inspected current runtime/build wiring, checked the pinned official source files and current public Android/Flutter documentation. No new app tests were needed for this documentation-only assessment; prior test results are attributed to their original records. External Claude was not invoked. Review checks: separate recommendation from implemented state, preserve device limitations, avoid unmeasured speed/power claims, and retain the existing unfinished source changes.
