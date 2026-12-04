# Project preference: browsing categories and filters

Scope: BakaMusicFlutter. The user approved this presentation as the project's
continuing convention. Heavy black/gray filled categories obscure custom
wallpaper and should not be reintroduced.

- Page categories: transparent text tabs, theme-primary selected text, stronger
  selected weight and a short rounded underline. Applies to playlist/chart
  categories, local music browsing, artist songs/albums and comment sorting,
  with or without wallpaper.
- Compact filters: lightly tinted translucent pills, thin borders and selected
  checkmarks. Applies to download status filters and category pickers. Preserve
  the accessibility high-contrast fallback.
- Artist songs/albums tabs are centered as a group; retain wrapping for narrow
  panes and large text. Other category bars keep their page-appropriate alignment.
- Reuse BakaCategoryTab, BakaFilterChip and BakaFilterChipTheme. Local music keeps
  its existing TabBar/TabController/TabBarView and transparent underline styling.
  Chip transparency includes its scoped Material canvas, not only its fill.
- Preserve category identity, callbacks, retained state, swipes, 48px tap targets
  and selected/button semantics. Active artist-tab taps retain batch selection;
  changing tabs exits it. Check light/dark themes, wallpaper and large text.
- Settings/dialog/desktop-lyric controls need their own context assessment;
  this preference does not mean every control should become an underlined tab.

Rules: project AGENTS.md, "Browsing category and filter style", and
.ccg/spec/guides/index.md, "Browsing categories over wallpaper". Treat these as
current authoring rules, not a request to repeat the implementation or a claim
of real-device appearance verification.
