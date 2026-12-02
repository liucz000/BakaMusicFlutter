# Local review

External Claude skipped per explicit machine override. No Critical or remaining Warning findings in local review.

Cause: _bottomVisualization excluded cover style only when artwork was visible, thus routing cover visualization to the global bottom layer when lyrics/details hid the artwork. The bottom surface now always excludes cover style. Existing _withCoverVisualization remains its sole rendering owner and visibility/capture lifecycle is unchanged. Off/wave handling and intentional bars/line-style bottom surfaces are preserved.

Real PlayerPage regression covers classic and immersive artwork, portrait cover-to-lyrics and back, switching intentional bars on lyrics and restoring cover style, plus landscape details. Assert absence across retained/offstage trees so a hidden duplicate renderer/capture cannot pass. Existing same-module test initialization moved to setUpAll so the shared preference initialization future is not owned by a previous widget test's fake async zone.

Scoped analyze passed with no errors/warnings, two existing Material import deprecation infos only. Diff whitespace check passed. Full affected suites recorded in task.json after completion. No device visual/FPS or Apple build claim. Existing player module/public settings behavior retained, so README changes are unnecessary.

Final affected suites: flutter test --no-pub test/player_landscape_test.dart test/player_visualization_test.dart --reporter expanded; all69passed. Log artifacts/logs/fix-cover-spectrum-lyrics/tests.log.
