# Plugin routing parity — 2026-09-11

Reference: local BakaMusic `src/shared/plugin-manager/main/{plugin,plugin-methods,lx-plugin-manager}.ts` and `lx-adapter.ts`.

## Implemented contracts

- Ordinary plugins own search, metadata, lyrics, comments, lists and their original playback API. LX overrides only music URLs and declared quality capabilities for supported platforms. Disabling LX restores ordinary quality choices.
- Quality menus use the complete active LX source capability list, not its intersection with ordinary track metadata. Existing per-quality sizes remain available; absent sizes stay unknown.
- LX request conversion mirrors upstream `replaceLxMusicQualities(..., true)` before `toLxMusicInfo`, retaining known hashes and creating supported quality descriptors.
- Lyrics start at track selection, independent of URL resolution and player-page visibility. Player and desktop lyrics retain the original track (or explicitly associated lyric source), rather than following automatic audio fallback. A bounded shared request cache avoids duplicate requests; errors and empty results are retryable.
- Ordinary source resolution and metadata hydration run concurrently in Rust. Direct results do not wait for metadata; failed resolution retries with enriched metadata while preserving identity. Request cancellation drops both futures.
- Per user preference, each quality URL attempt retains its 3-second timeout and immediately proceeds to the next supported quality; the existing total request budget remains 30 seconds. LX menus use known capabilities immediately without waiting for ordinary metadata.

## Verification and remaining parity

`test/lx_plugin_routing_test.dart` covers LX Master descriptors/menu/playback, ordinary API routing, restoration and concurrent lyric/metadata requests. Existing source, download and lyric suites remain part of validation.

This change is not a claim that all plugin management behavior is byte-for-byte equivalent. Upstream LX URL probing/retry policy, update lifecycle and all real-provider behaviors still need a separate parity audit. The supplied paid script was inspected locally for its declared capabilities; it and its embedded credentials are not copied into fixtures. Live playback across every platform/quality and Android device verification remain outstanding.

## Call-owned native I/O (2026-10-20)

Each `PluginHost::call_entry` owns a Rust scope until completion, failure or
cancellation. Axios/LX HTTP and timers inherit its opaque job context across
`await`, `then` and timer callbacks. A small vendored QuickJS extension carries
the context on jobs and promise subscriptions; subscription ownership survives
even when another call settles a shared promise. No JS framework or application
logic is introduced. The private engine helpers must ship with the Rust host.

I/O runs as independently abortable Tokio tasks, with no JS values or runtime
pointers in the tasks. Dropping the entry scope aborts its current I/O even if
the JS scheduler is no longer polled. Work created by a retired continuation is
rejected before polling the transport. Completed scopes also stop unfinished
fire-and-forget work started by that entry. Background initialization/evaluation
uses scope zero and survives unrelated foreground cancellation; terminal host
shutdown stops both background and foreground scopes. Inactive timer handles
are removed from the JS timer map.

This is a lifetime boundary for stale requests, not a replacement for workspace
admission, redirects, transport limits or TLS checks. Existing policy guards
remain inside every native transport operation. Scope retirement, task admission
and terminal shutdown synchronize native handles; no credentials or URLs enter
the scope registry. The only raw runtime access is synchronous while holding
the QuickJS context lock, with nested contexts restored on exit.

Offline regressions cover Axios/LX header/body waits, cancellation before timer
completion, a shared promise with cancelled/live subscribers, concurrent HTTP,
independent background timers/HTTP and terminal shutdown. An engine/FFI test
checks that a new playback selection closes the previous plugin HTTP request
and resolves the next track. Apple builds and iOS/Android device evidence remain
pending; the offline results do not quantify real-network startup gains.

## Shared playback metadata (2026-10-20)

The player supplies its native selection token to `getMusicInfo`. The bridge
dispatches `__playbackMusicInfo` through the existing `baka_call` ABI. Rust
rejects an obsolete token before initializing the plugin, waits at most three
seconds including initialization, and drops that consumer on a new selection
or deadline. The UI retains the original display metadata on failure. Ordinary
`getMusicInfo` callers have their own lifetime and survive unrelated selections.

Each immutable `RegisteredPlugin` owns an in-flight metadata map. Its key retains
the complete plugin arguments and original workspace session/epoch; engine and
plugin generation isolation follow from registry ownership. The fixed metadata
operation may be joined by independently admitted Stream (source hydration) and
Plugin (display) consumers in that same epoch. Only the capability discriminator
is omitted from the shared key, not admission or publication checks. The shared
work retains its original workspace follow-up admission, and each consumer
rechecks its own guard and plugin lease before publishing. Download-only plugin
contexts remain separate and do not participate in this map.

The map stores `WeakShared` futures, not tasks or completed values. A dropped
consumer releases its reference; remaining consumers continue the same entry.
The last consumer dropping destroys the entry future and its existing I/O scope.
Successful source resolution therefore cancels unused hydration without killing
a simultaneous display/detail consumer. Completed successes and errors are not
cached; changed hashes, inputs, epochs and plugin replacements cannot reuse old
results. This merges overlapping requests only; later requests still refresh.
Lyrics, comments and import-specific internal enrichment keep their existing
contracts; this change does not claim global coalescing of every metadata call.

Native regressions cover coalescing, last-waiter socket closure on selection and
deadline, a surviving independent consumer, full-input separation, fresh retries,
late tokens and managed workspace revocation/re-entry. Flutter covers the bridge
token path and existing player/routing journeys. Apple builds and device network
measurements remain pending.

Presentation metadata returned through `__musicInfo` / `__playbackMusicInfo`
uses Rust's existing `quality_request::merge_metadata` before crossing FFI.
Flutter constructs the display Track directly, preserving identity, non-null
tokens and nested quality/source fields. Raw plugin `getMusicInfo` responses
retain their original contract. The existing metadata lifetime and sharing
rules apply to both presentation entries; no C ABI symbols are added.

Playback lyric consumers pass the current native selection through
`__playbackLyric`; its 30-second total deadline includes initialization and
metadata fallback. Reading `__playbackToken` does not start a new selection.
Ordinary bridge consumers use `__lyric` and survive playback changes. Rust
shares in-flight work through weak registrations and cancels the entry when its
last consumer leaves. Successful parsed lyrics are cached up to 32 results per
immutable plugin instance, keyed by the original workspace permit and complete
arguments. Empty/error results remain retryable; stale tokens are rejected even
on cache hits. This replaces Dart's global 32-entry Future cache. Raw plugin calls
and download-specific contexts retain their contracts. No public C ABI symbols
were added. IOS_STATUS.md records pending Apple/device verification and the
intermittent metadata fixture scheduling failure in combined Flutter runs.
