# Host test regressions repaired on 2026-11-25

The performance review's first full Flutter run reported 2,340 passed, 12 skipped
and seven failures. Restoring the three changed production Dart files to their
pre-optimization versions and running the failing files serially reproduced the
same seven failures (34 passed). The optimization sources were then restored
byte-for-byte. These failures were subsequently repaired at the user's request.

| Failure | Cause | Repair |
| --- | --- | --- |
| Cheerio album document text | No Flutter test binding existed when plugin activation queried path_provider. | Initialize TestWidgetsFlutterBinding before the FFI test. Missing-platform fallback and text assertions remain intact. |
| Disabled native/LX display metadata | The test waited for an optimistic label and started cleanup while native activation/persistence was still in flight. Cleanup collided with the bridge mutation guard. | Wait for the switch callback to become interactive again and for the bridge mutation to finish; assert the selected native LX identity and completed state before checking layout/cleanup. |
| LX exclusive switches, width 320 | The preceding fixture's unfinished operation contaminated the singleton bridge. | Removing that unfinished operation resolves the failure; exclusive-preview, final-selection and callback assertions remain intact. |
| LX exclusive switches, width 900 | Same unfinished-operation cascade. | Same repair; retain narrow/wide coverage. |
| Ambiguous plugin type import | Same unfinished-operation cascade. | Same repair; retain explicit type selection assertions. |
| Short plugin import through IME rotation | Same unfinished-operation cascade. | Same repair; retain input retention and single-submit assertions. |
| Local home queue without autoplay | Assertion expected the old “继续听” presentation; the home now uses LocalRecordShelf. | Assert the actual shelf before opening and after returning from the queue. Keep exact track-title, local queue ownership, no-autoplay and error assertions. |

These fixes change test setup, synchronization and current product assertions.
They do not bypass the bridge's mutation guard, disable tests, relax plugin
exclusivity, change production copy, or alter playback behavior.

Validation: the three repaired files pass all 41 tests when run serially with
the production optimization changes present:

```powershell
D:/flutter/bin/flutter.bat test --no-pub --concurrency=1 --reporter expanded `
  test/cheerio_album_regression_test.dart `
  test/plugins_page_test.dart `
  test/queue_panel_test.dart
```

Final full suite: **2,347 passed, 12 skipped, zero failures** with concurrency
four. The full result is recorded in the 2026-11-25 validation section of
[PERFORMANCE_REVIEW.md](../PERFORMANCE_REVIEW.md). These are Windows host tests
using Flutter 3.47.7 / Dart 3.13.5; they do not establish device UI validation.

The first full rerun cleared all seven failures but exposed two intermittent
HTTP-fixture failures that had passed in the preceding full run. The native
download-postprocess fixture cancelled as soon as its cover arrived while
assuming the concurrent lyric request had also arrived. It now waits for both
request arrivals before cancellation, preserving the exact two-request retry
assertion. The playback lyric lifetime fixture also actively closed its socket
immediately after flushing the successful response. Repeated comparisons of
the original and corrected fixtures reproduced native send/body-decode errors
with the original close (27 passed / three failed), while the corrected fixture
passed all 30 repetitions. The generated comparison used fresh track identities
and reset the fixture call counter between repetitions.
The corrected server keeps the connection observable until the result is read
and fixture cleanup releases it. The cancellation test still asserts that the
superseded client's socket closes within five seconds; the other existing
five-second deadlines now identify the operation that times out. No timeout
was extended, and no production cancellation behavior was changed.
