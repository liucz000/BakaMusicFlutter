# Filled category selector inventory

Scope: source inspection in response to the screenshot and the question about
other filled tabs. No application code changed; no device appearance verification.

## Confirmed implementations

- Home playlist categories and the playlist browse page share DiscoveryTags in
  lib/features/home/discovery_widgets.dart. Both ActionChip and ChoiceChip use
  default Material fills without WallpaperScope adaptation. The category sheet
  also uses ChoiceChip.
- Chart browse groups use ChoiceChip in discovery_browse_page.dart.
- LocalMusicView's songs/albums/artists/folders TabBar has a surfaceContainer
  backing at alpha .65 and an opaque surface selection indicator.
- Downloads status filters and comments hot/latest sorting use ChoiceChip.
- Artist detail songs/albums use SegmentedButton.
- Other related controls: audio effects modes/headphone types, equalizer band
  types/preset categories, sleep timer choices, plugin import/provider selectors,
  workspace queue selectors, player background style, donation network choices,
  and desktop lyric overlay option chips. These include controls inside cards,
  sheets and separate windows; shared widget type alone does not establish the
  same wallpaper defect or justify changing every control.

## Existing reference

SearchTabs uses transparent inactive text buttons and a primary tint at alpha
.10 when active. Search history separately adapts InputChip fill through
WallpaperScope.surface and clears its Material canvas backing under wallpaper.
WallpaperScope.surface retains opaque surfaces in high contrast mode.

## Validation and disposition

Cross-checked repository searches for ChoiceChip, ActionChip, FilterChip,
InputChip, SegmentedButton and TabBar against their source implementations.
No runtime code changed, so Flutter tests were not run. External Claude calls
were skipped per the machine-wide user override. Existing download edits were
left untouched. No new authoring convention was introduced.
