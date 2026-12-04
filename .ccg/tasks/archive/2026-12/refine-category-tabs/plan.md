# Scope and plan

Use the existing Miuix theme and browsing interactions. Main category selectors
use transparent text buttons, selected weight/color and a short underline.
Retain scroll, selection identity, callbacks and local TabController gestures.
Secondary category-sheet filters use transparent/tinted pills with a transparent
Material backing. Preserve contrast and disabled/focus semantics.

1. Lead owns shared widgets, discovery pages, comments and relevant tests.
2. Local worker owns local_music_view.dart and local_music_view_test.dart only:
   remove the bar backing and use a short underline, preserving TabBar/controller.
3. Artist worker owns collection_page.dart and a focused artist selector test:
   replace songs/albums SegmentedButton with shared BakaCategoryTab controls.
4. Check existing download work before changing its filters; never include
   unrelated unfinished download edits in this change.
5. Run focused widget tests and analyzer; review diff, archive and commit.

No navigation routes, settings flows, playback logic or popup settings redesign.
Claude analysis/review is disabled by the user; use local review and tests.
