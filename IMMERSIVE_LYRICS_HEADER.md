# Immersive lyrics header

The portrait immersive lyric page now owns a real header in place of the empty
top inset. It moves with the retained lyric page and stays outside the lyric
fade/blur mask. Classic, landscape and real-time PV layouts keep their existing
headers.

The artwork/song area returns to the cover page. The star uses the player's
existing favorite action; the overflow button opens the existing track actions.
Missing tracks, pending favorite writes and workspace restrictions retain the
player's existing enabled/disabled rules. Playback and lyric timing stay intact.

The standalone Player appearance section exposes
"Show lyrics header" when the immersive style is selected. It defaults on and
persists globally under `player.immersiveLyricsHeader.v1`. Turning it off takes
effect immediately, restores the original safe-area + 60 dp top inset, and keeps
the selected lyric page and its retained controller. Other styles do not show
this switch and do not overwrite its saved value. The embedded player quick
settings do not show this switch.

## Reference evidence

Observed in the user-supplied `Apple Music_7.0.3.apks`: package
`com.apple.android.music`, version 7.0.3 (1626), container MD5
`37021f4ea261398158d2d541ba817e1c` (ddc info).

Decoded `base.apk/res/layout/fragment_player_lyrics_sheet.xml` and its resource
table specify 32 dp top/start spacing, a 60 dp thumbnail with 5 dp corners,
8 dp between thumbnail and metadata, 17 sp medium/regular title/artist text,
94%/45% white text, and 28 dp circular favorite/vertical-overflow glyphs.
The star paths are transcribed from the reference vector geometry into Flutter
canvas paths; no new rendering dependency is needed.

Static resource inspection establishes these dimensions, not runtime pixel
parity. The connected device had Apple Music 7.0.0; it was not used as 7.0.3
visual evidence or upgraded for this change.

## Validation

`player_landscape_test.dart` covers standard and enlarged text on 390 x 844 and
320 x 568 windows, safe-area placement, thumbnail geometry, favorite persistence,
track-action opening/dismissal, return to cover, horizontal paging, retained lyric
controllers, unchanged track and unchanged playback operations in both workspaces.
Host screenshots live in ignored `artifacts/immersive-lyrics-header/`; they are
fixture renders, not Android device proof.

Validation for this change: 196 tests passed across `player_landscape_test`,
`ui_layout_test`, `lyric_pager_regression_test`, `immersive_lyrics_test`,
`immersive_player_cover_test`, `player_page_route_test`, `app_page_transitions_test`,
`secondary_navigation_test` and `adaptive_detail_workspace_transition_test`.
Targeted Flutter analysis reported no issues.
