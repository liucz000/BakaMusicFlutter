# Discovery collection cards and continuous browsing

## Final scope
- Follow the user-specified LX reference: one compact numeric popularity badge at the bottom-right of the cover. No song totals, creation/update dates or stacked capsules on discovery cards.
- Preserve the correct source meaning in the accessible tooltip: listener counts are people, play counts are plays. Handle both public and internal provider metadata, including preformatted heat/count strings. Missing or invalid counts show no badge.
- Show three playlist cards across in portrait on the home preview and all-playlists grid. Preserve horizontal scroll anchor on resize.
- Automatically load the next cursor page near the browse viewport bottom, with a spinner only while loading. Retain loaded cards on failure and offer retry. Guard empty/duplicate pages and repeated/cyclic cursors.
- Preserve wallpaper, navigation, plugin identity, group filters and category session state.

## Evidence and design
Reference source: lx-lxwalnut-music-mobile version 26.11.28, src/screens/Home/Vertical/PlaylistGridCard.tsx. Badge: right/bottom 6px, white 11px text, horizontal 6px/vertical 2px padding, black 45% background. Source inspection does not constitute running LX or device proof.
Public provider sources: baka-plugins/plugins/v2/{qq,wy,kg,kw,mg}.js. Internal sources: LyraMesh/assets/plugins/{qq,wy,kg,kw,joox,soda}.js. Existing outputs include playCount, with some compact strings. No provider source edits needed.

## Validation
Unit/widget regressions for number semantics/formatting, invalid/missing metadata, one badge inside artwork in light/dark and large text. Native provider bridge integration for cursor pagination, failures, category switching and display-name changes. Existing landscape, workspace, localization and discovery regressions. Local review only: external Claude explicitly prohibited.
