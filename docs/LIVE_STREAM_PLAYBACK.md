# Live stream playback recovery

## 2026-10-26 fix

The Qingting plugin version inspected was 1.0.15. Its radio source is an HLS
playlist with `isLive: true` and `reconnect: true`. No API keys or signed URLs
are stored in this document or fixtures.

- Preserve explicit `isLive` / `is_live` and `reconnect` flags in MediaSource.
  An m3u8 extension alone does not imply live content.
- On live EOF or runtime player errors, re-resolve the same station through the
  native resolver with `fresh: true` and cross-track fallback disabled. Reload
  at the live edge without restoring a VOD seek position or advancing the queue.
- Retry after 1.5, 3 and 6 seconds; reset the retry budget after 30 seconds of
  position progress. Stop after repeated failures and leave the station selected.
  Respect explicit `reconnect: false`.
- Pause, stop, track changes, video suspension, sleep and workspace policy
  boundaries cancel or invalidate pending recovery. A retained local-workspace
  stream does not grant permission to freshly resolve a remote source.
- HLS child entries retain their parent session. This prevents a master loaded
  once from expiring after 30 minutes or being evicted after 1024 child sessions.
  The cache remains bounded, orphan parents can expire, and every request/body
  still checks the original workspace permit. References point only to ancestors.

## Validation

- A local HTTP regression reproduced master URL 404 after 350 variant reloads
  (1050 key/init/segment sessions) before the fix; the same scenario passes
  after the fix and checks workspace revocation on both master and variant.
- The TTL regression simulates an old master and checks ancestor retention and
  orphan reclamation without a 30-minute wall-clock sleep.
- Flutter tests cover flag parsing, EOF and error recovery, duplicate events,
  fresh same-station resolution, live-edge positioning, cancellation, explicit
  opt-out and bounded failed re-resolution. Related model, source loading,
  playback restoration and sleep tests passed (40 tests total).
- Broader checks encountered a workspace lifecycle persistence assertion that
  also fails using the HEAD version of PlayerService (42000 expected, 0 stored).
  The working tree also contains concurrent AC-4 work: FLAC request count is
  6 instead of 5, and new AC-4 unit tests reported missing rustls providers.
  These changes are outside this fix. The staged live-service snapshot passes
  its dedicated Flutter tests and static analysis with no issues; analysis of
  the combined working tree also reported style notices in AC-4 callbacks.
- The security scanner does not support Rust (zero matching files). Manual
  review checked ancestor-only ownership, bounded cache eviction, unchanged
  URL validation, and workspace revocation; the HTTP tests exercise revocation.
- No Android/iOS device long-duration playback or network-loss soak test has
  been performed. Source inspection and host regression tests are not device proof.
