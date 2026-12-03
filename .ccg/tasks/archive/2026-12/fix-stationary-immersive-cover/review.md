# Scope decision

The user redirected the pending stationary-cover correction to a value-realization assessment before any further implementation. No playback code or tests were changed during this task. The earlier committed fade still moves with the pager; it is not a stationary-cover implementation.

# Evidence

PlayerPage._playerHeader owns the player-dismiss action and is currently embedded in the immersive cover page. ImmersiveLyricsHeader is a separate, optional lyric-page information/action row with artwork, title, artist, favorite, more and return-to-cover behavior. NowPlayingLayout pages these content trees together. The shared FlowingBackground already lives outside this pager. These are source observations, not device visual evidence.

# Value assessment

1. Clarity: the user outcome is continuous orientation and legible lyrics while switching within the same song. Exact reference-app motion is a means, not an acceptance condition. Check whether the design improves perceived continuity beyond the current slide.
2. Timeline: value must be apparent on the first forward and reverse gesture, including cancellation. No onboarding or longer animation should be required to understand it. Check whether delayed content visibility makes lyric access worse.
3. Perception: stationery artwork alone is insufficient when the global dismiss affordance still slides away. Distinguish shared navigation from page-specific metadata. Check whether listeners retain a stable exit affordance while identifying the active content.
4. Discovery: retain existing horizontal gestures, lyric entry and return-to-cover affordances. Avoid introducing new hidden gestures or settings. Check whether users can reach lyrics and return without being taught a new motion model.

# Recommended direction (not implemented)

Prototype a stationary artwork layer fading with actual pager progress; keep global player-dismiss navigation in a stable foreground layer. Continue sliding playback-specific metadata/controls and optional lyric-specific metadata with their respective content. Preserve header settings, state, cancellation/reversal behavior and landscape composition. Do not pin both complete page headers or merge the global dismiss action with the lyric-specific information row. Evaluate intermediate frames for all layers before deciding on full reference parity.

# Validation and review

Read-only product assessment and local source review. No new code validation run because implementation was paused by the user's scope change. Previous 108 passing tests establish prior regressions only, not suitability or reference fidelity. No external Claude analysis/review invoked. No new general coding convention to add to spec.
