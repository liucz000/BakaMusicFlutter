# Shared testing and performance conventions

## Local original media edits

Silent queue restore must open the local library and restore saved source
bindings when the selected song is local, including an online-owned queue.
Read presentation metadata/artwork without preparing audio or changing workspace;
late resolver binding must also invalidate lyric consumers.

Search selections for a local song must embed into its authorized original
before publishing playback updates. Preserve unrelated tags and audio, validate
both track and asset identity, and scope Android writable descriptors through
the native operation. A refused write must not mark a readable source offline.
Verify actual tag readback and reopen, including a pre-existing lyric sidecar;
container-specific custom tags are not a portable selection preference.
Provider descriptors cannot offer filesystem atomic replacement: reconcile
the actual original observation after a late write error without reporting
success or substituting a copied music file.

## Embedded lyric download preferences

Treat absent per-job lyric options as the legacy export contract, never as a
request to read current settings. Persist an explicit migration sentinel for
legacy preferences and check a pre-existing download ledger before creating it:
users may have used default downloads without saving any download preferences.
Embedded selection/timing must serialize the repaired native model separately
from the independent LRC sidecar; test actual audio tags and sidecar bytes.

## LX initialization and generated compatibility packages

LX utility encodings are not interchangeable with the global Buffer or generic
V2 SDK. The original buffer encoder uses UTF-16 code units, while crypto strings
use Java UTF-8 and crypto arrays pass through the legacy decoder first. Preserve
those paths with fixed byte vectors. Request abort must both close transport and
settle the callback once. Register native cancellation before returning a promise,
and remove registrations by identity so an old guard cannot remove a successor.

LX startup HTTP deadlines, adapter inited watchdog, native JS interrupt budget
and deferred media caller budget must agree; a 60s HTTP timeout cannot complete
inside a 10s readiness or 30s native budget. Mark hosts ready only after observed
inited. Verify disposable conversion and the production loader using real stalled
sockets. Already-generated wrappers embed runtime code: refresh only recognized
bundled hashes with validated literal export grammar, preserving original source
and manifest exactly. Ordinary V2 must retain its lean globals and default budget.

## Await actual asynchronous completion

Optimistic UI labels and switch values do not prove a native operation has saved.
Widget tests must wait for the affected controls to become interactive again,
verify the bridge mutation has finished, and assert committed identity/state
before fixture cleanup. Drive real native/file I/O with tester.runAsync as needed;
pumpAndSettle alone only observes scheduled Flutter frames. Do not remove a
production concurrency guard to accommodate unfinished test work.

An awaited save may close its page only while the initiating ModalRoute is still
current. State can remain mounted during a pop animation; complete the held save
inside that animation in a regression and assert the origin route survives.
Keep selection mode explicit while saving: do not null a selection callback to
disable input when its presence also controls row rendering and playback actions.

Native workspace shutdown is terminal for its engine. Widget scenarios that
exercise application close must use separate test entrypoints/isolates rather
than restoring the same singleton engine or adding a production reset. Unmount
consumers, release held admissions and drive real I/O before disposing bindings,
even after a failed assertion.

## Preserve behavior during performance work

Download ledger refreshes must preserve existing order and prepend newly observed
jobs in reverse native enumeration order. Reuse task-map membership rather than
scanning the order list; do not remove native reload or revision fences to speed
up bulk actions. Progress-only UI updates should keep static header/settings
widgets while refreshing counts and action availability. Scoped statistics reads
retain per-query SQLite variable bounds and bounded transport/result batches;
use read-only batch application rather than introducing a write transaction.

Play-count browsing preflights use unsorted native track identities, while the
displayed index and playback share the frozen count snapshot. Keep the compact
preflight on the same membership query as the full index and charge the former
size-sort row/key budget, including titles retained inside Rust for admission.
Reducing the bridge payload must not relax entry/byte limits or change legacy
scope coercion, global duplicate visibility or unavailable-source membership.

Revision-driven local track-list refreshes coalesce same-frame mutation
notifications and action completion into one post-frame read. Explicit search,
source changes and manual refresh supersede a queued refresh, while request
fences still retire in-flight results and preserve retained metadata and scroll
position. A completed action must await the coalesced refresh before releasing
its busy state.

Local category sort changes reuse the current catalog snapshot only while the
library, source, kind and revision remain unchanged. Manual refreshes and scope
or revision changes must fetch a fresh index before applying the next sort.

Keep caches bounded and key all layout/metadata inputs. Text metric caches must
invalidate when system fonts change and release native paragraphs promptly.
PCM optimizations require comparison with the original converter at sample-bit
level, including signed zero, subnormals, endianness, mono duplication and invalid
sample rejection. Separate isolated CPU timings from app raster, sound and power
claims; record which paths actually ran on a device.

Evict completed lookup results separately from in-flight deduplication. Pending
callers must keep sharing their Future under completed-cache pressure. Fence
late success and failure by request identity so obsolete reads cannot republish
or remove a successor. Entry limits do not measure decoded image memory or cap
outstanding I/O.

Concurrent HTTP fixtures must observe every request whose count they later
assert before triggering cancellation. A cover-arrival barrier does not prove
a separately scheduled lyric request has arrived. Label timeout stages and keep
the original deadlines; do not attribute a sporadic timeout to CPU contention
without evidence.
A raw TCP HTTP fixture should not race a server-side close with native response
consumption. Hold the response connection through result verification and clean
it up explicitly; still test client-side socket closure on cancellation. Preserve
bounded request deadlines and verify changes against the original fixture.

## Codec scratch and paragraph indexes

Codec buffer reuse must preserve final filled sizes and reset encoded bit length;
compare complete encoded files across packet fragmentations, not only decoded
samples. Count allocations after warming both reference and candidate paths;
thread-local Rust requested-byte totals do not measure peak memory or C heaps.
Shared paragraph indexes are valid only for immutable shaped layouts. Preserve
physical line ordering and separately compact occupied rows for scene geometry;
include empty lines, CRLF, Unicode separators, fallback scripts and both text
directions in native-reference comparisons.

## Request borrowing and byte-range work

Borrow immutable parsed-request strings only within the resolver call; construct
owned output before releasing the request. Verify original validation diagnostics
as well as order/duplicate semantics. Do not cache mutable track IDs solely by
object identity.
Serde borrowed `&str` fields change expected-type error text from owned `String`.
Use a borrowed `Cow<str>` when retaining that diagnostic contract, and compare
malformed-field errors against the original decoder as well as valid output.
PCM range packing must preserve byte-level ranges, including empty EOF slices,
sub-sample intervals and partial first/last samples. Do not force alignment to
sample frames. Retained packet scratch reduces allocator churn but can keep more
capacity between reads; document that tradeoff instead of claiming lower RSS.

## Queue position fast paths

Exploit dense sequential playback order without adding a second mutable index.
Verify permutation/selection invariants across every structural edit and retained
candidate; compare shuffled results using the same generated order. Separate
position-lookup timings from compact commands, serialization and actual playback.

## Provider pagination and independent updates

Decode and validate an entire search page before publishing its rows, track
indexes, deduplication keys or cursor. A malformed provider item must leave the
page renderable and retryable, without a partial prefix or mismatched lists.
Provider display names do not belong in the canonical `platform` identity
field, including provider-specific lyric-search branches.

Discovery taxonomy must survive both sides of a V2 adapter: flat tags can carry
group/category labels, while grouped pages can carry a separate pinned list.
Preserve both through pagination and native normalization, including numeric
versus string tag IDs. Exercise actual distributed output shapes in UI tests;
handwritten nested fixtures alone can conceal flattening regressions. Display
the current manifest name while retaining the package ID for routing and checks.

V2 provider IDs remain stable across filename, URL and display-name changes.
Validate replacement identity before publication, including disabled metadata and
lazy snapshots. V2 full imports retain JSON ID types and source identity; old
identity mappings belong only in a versioned storage migration. Browsing fetches one bounded page; explicit
imports validate cursor progress and supplied totals/revisions before committing.
Account transitions retire in-flight page results as well as cached cursor tokens.
Test marked V2 sources in the lean runtime without npm globals. The V2 cutover must reject old Baka/MusicFree execution while preserving original LX script admission and scoped execution, including explicitly selected obfuscated LX input.
Native host tests do not constitute device evidence.

Provider-specific business mapping, lyric formatting and custom media key-envelope rules remain in independently updatable plugin code. The explicitly approved shared authenticated session protocol is implemented in Rust behind optional, plugin-activated session handles; this does not move source business methods into the host. Open/configure/idle never initiates network I/O. Wire platform is android and appVer is supplied from installed package metadata before plugin execution, with no plugin override or fallback. Preserve workspace/call cancellation, proxy policy, per-handle configuration isolation and bounded recovery. Test protocol vectors and real encrypted fixtures in the actual lean host as well as Node authoring fixtures.

## Canonical V2 cutover contracts

Provider package IDs, source protocol namespaces and typed entity references are separate concepts. Display names, URLs and resolver selections never alter entity ownership. V2-only replacement must remove runtime aliases; old user records can use an explicit versioned one-time mapping without keeping old Baka/MusicFree execution. Existing LX source compatibility is a separate required import/execution path and must remain.

Native, Dart and authoring validators share positive/negative JSON vectors. Normalize safe integral JSON numbers (including decimal/exponent notation) to integers while keeping strings distinct. Count display text limits by Unicode scalar, preserve complete immutable metadata, reject cycles/non-JSON values, and validate duplicate package IDs across the entire binding registry. A provider must supply media.prepare before an explicit resolver binding can be used.

## Durable download ownership and platform adapters

Download job IDs are independent of entity IDs. Keep all u64 generation/revision
and operation counters as canonical decimal strings across Dart/Swift/JSON;
only Rust increments them. Admit durably before starting workers, and wait for
actual writer exit before retry, deletion or opening the restore barrier.
Quality fallback requires an explicit provider error code; capability blocks
must not block unrelated audio/video capabilities on the same provider.

Retain serial command transport in its owner's zone, rather than the lifetime
of a page callback. Widget tests must alternate real native I/O with frame/
microtask pumping and await actual mutations before owner shutdown. Persisted
native events do not need a second Dart debounce-save timer.

A new standalone FFI lookup must regenerate the Apple production header and
RunnerTests inventory with `python scripts/ios_ffi.py generate`; verify the
packaged Android shared library exports it. A successful host inventory check
does not establish Apple linking, XCTest or device behavior.

## Independent public and internal plugin families

Public cc.baka.* and internal lyra.mesh.* providers may share sourceId catalog protocols while using different upstream request/import algorithms. Never migrate one family by copying the other. Application resolver binding admission accepts every direct cc.baka.<series> main provider with media.prepare and exact declared source compatibility; do not reintroduce a fixed series/version allowlist or infer protocol from package ID. The generic V2 contract remains reusable. Validate generated adapters through the real SDK: strict JSON transport rejects HTML before a later parser can recover, and transformed byte-helper names must not shadow provider variables. Explicit link imports must provide a bounded snapshot/reference that collections.members can enumerate without changing imported command IDs or losing share authorization.

Protocol parity must compare each family with its own final pre-rewrite source.
Comparing only adjacent V2 normalization revisions can preserve an earlier
regression undetected. Include legacy response alternatives such as complete
inline playlist lists and original metadata vocabularies; fixtures modeled only
on the replacement API do not prove preservation of the original behavior.

Plugin release versions follow the user's decimal carry rule: after `1.0.9`
comes `1.1.0`, rather than `1.0.10`. Increment the version of each changed
package and keep distribution metadata and documented versions synchronized.

## User-confirmed plugin upgrade recovery

Explicit moves between current providers require equal source protocols and an enabled destination; they retain both installations and settings. Persist a pinned destination before crossing stores and reject overlapping pending moves. If SharedPreferences rejects a write, reload its optimistic cache before exposing retry choices. Clear the pin only after durable stores and active/inactive native queues finish; retry must preserve typed IDs and avoid summing statistics twice.

Do not execute provider identity conversion merely because a new package imports or restores. Keep retired installations visible and stopped until the user selects a successor; persist the selected destination before crossing library/download/preferences stores so interrupted retries cannot split ownership. Prove typed business identity before coalescing SQLite unique rows, preserve all originals (including reused rowids), and drain/suppress old queue persistence while rewriting both native active and inactive drafts. Source-to-source LX adaptation remains a V2 artifact: initialize it in an observed revocable host before retiring enabled originals; disabled originals compile without executing, then refresh source/quality metadata on explicit enable. Preserve the original install identity across same-format remote updates.

## Plugin display metadata and binding-policy upgrades

Use the shared plugin display-name resolver for all ordinary source captions,
including entity fallbacks, system media metadata and filename variables. Read
current installed metadata even for disabled plugins; missing metadata falls
back to localized generic text, never package IDs or source protocols. Resolve
ordinary source protocols to installed provider names without assuming a
protocol uniquely identifies a package. Resolver management summaries instead
use uppercase codes for compatible installed direct cc.baka.<series> main
providers, including disabled metadata; omit other families and unmatched sources.
Retired/current plugin records can share
an ID, so retired management cards use their own saved name. Observe catalog
revision changes for mounted details while retaining rows and scroll state.
Keep canonical source IDs in logs and error messages. Active audio/video metadata
also observes catalog changes while preserving real albums and playback state;
restore notifications must follow installed metadata readiness, including a
failed checkpoint after runtime activation.

Keep LX original display versions separate from validated runtime semantic
versions. Narrowing binding eligibility must retire known formerly valid saved
selections before native activation; do not discard the entire installed registry
or suppress validation of arbitrary unknown bindings. Source selection opened
from an overflow menu must wait for that menu to close. Secondary plugin pages
paint the shared wallpaper themselves, with transparent scaffold layers and
stable ancestry so cosmetic toggles retain selection and scroll state.

## Foreground phone import sessions

Keep receiver authentication and cancellation in Rust, retaining the original workspace permit. A preview must pin both source bytes and the full manifest, since preserved variables can change a manifest at activation. Propagate session cancellation through downloads, inspection, registry activation and pending LX selection. Test actual stalled sockets and a held platform preference write: dismissal before publication must preserve originals, while cancellation during persistence must compensate the durable registry. Reject stale previews after any registry mutation. Foreground lifecycle and tab/route disposal stop the receiver independently of delayed Flutter disposal frames.

## LX document admission after V2 cutover

Keep the V2 execution contract strict while admitting original LX documents through the existing Rust source converter. Cover every entry (paste, local picker, URL, subscriptions, shared open-in) and explicit LX fallback for obfuscated scripts. Match historical named LX installations before initialization so replacements retain identity, settings, disabled state and resolver bindings; remote updates pin the existing ID even across header-name changes. Marked V2 documents must never fall back to LX.

## Independent V2 authoring documentation

Developer tutorials and the installable skill live in the sibling `baka-plugin-dev` repository; the Electron application keeps entry references only. Verify authoring claims against the actual QuickJS host and finished public `baka-plugins/plugins/v2` sources, while internal application design/history stays beside the implementation. Native source admission requires an exact first line without a UTF-8 BOM. The current native storage shim maps a missing `Option<String>` to `undefined` inside a handler even though the top-level JSON bridge can normalize it to `null`; authoring code must normalize missing values with `?? null`, and declarations/fixtures must not mask this difference.

## Versioned application identity storage

Keep one flat canonical entity identity at durable boundaries. Collection SQL ownership and imported remote metadata ownership are distinct; validate aliases only within their modeled boundary. Retain complete pre-upgrade recovery rows, and prove rollback/retry plus typed duplicate coalescing. Android system SQLite can predate column-rename support: preserve rowids, schema objects and AUTOINCREMENT high-water marks when rebuilding tables. Never rewrite opaque nested provider metadata. Current preferences block legacy fallback even when malformed or explicitly default.

## Download receipt retirement

Treat the accepted native ledger checkpoint as the handoff from publication recovery to cleanup. Persist cleanup intent in the accepting transaction and delete files only after COMMIT; test a real deferred-COMMIT failure. Keep the final ownership proof until dependent deletions succeed. Tags/conversion invalidate byte fingerprints as cleanup authority. Explicit discard requires drained writers and generation fencing; Flutter must not bypass a native decision to preserve an ambiguous proof.

## Comment sorting and reply threads

Keep comments.list as the shared operation with canonical hot|latest sorting, default hot, and opaque object replyContext. Bind pagination to the entity, normalized sort, limit and thread context. Generic normalization and context bounds belong in Rust; Flutter owns rendering and folding. Treat quoted parents, inline reply previews, upstream reply counts and independently paginated threads as different data. Preserve every reply author/avatar and never claim an incomplete preview is a complete thread. Missing thread metadata must not invalidate otherwise usable root comments. Preserve provider-family identity and never forward catalog authentication into unrelated comment gateways.

Selectable comment bodies inside an ExpansionTile need their own PageStorageKey, including quoted parents. Otherwise SelectableText can read the tile's saved bool as a double scroll offset and render an ErrorWidget. Regressions must expand a thread before its asynchronous replies arrive, then exercise short quotations and folded/expanded long quotations; prebuilt inline previews alone miss this collision.

## Last-resort startup diagnostics

Independent pre-frame work may overlap logging initialization. Keep native log
appends and reads behind the store initialization barrier, including debugPrint
trace hooks and immediate error flushes. Settle every started bootstrap task
before reporting failure; restore branding before the first frame and attach
shared lyric services after playback restore, before workspace activation.

Failure UI resolves the in-memory effective locale without restoring preferences. Use a passive system-bar annotation, never retry platform startup calls while presenting their failure. Keep the caught stack in memory and export it even when native diagnostics are unavailable or time out; distinguish fallback exports from complete logs and cancelled saves from failures.

## Legacy SQL ownership admission

Inspect actual owner columns during versioned library upgrades; a NULL row lookup cannot distinguish absent columns from NULL stored values. Reject missing or ambiguous owner schemas transactionally. After preserving recovery rows, isolate unreadable entity SQL ownership/snapshot values before casts; never invent SQL identity from JSON to hide a missing owner. Keep canonical/legacy column selection consistent in duplicate queries and local-key repair.

## V2 native media-license callback admission

Both playback and disposable download key providers must call media.license with {payload: request}. Preserve the complete payload, including any nested payload field; media.resolve refresh keeps its entity/quality request unchanged. Integration fixtures must read and validate actual callback fields before returning a key envelope. An argument-ignoring license stub cannot establish V2 contract parity.

## Runtime ownership in media callbacks

A callback retained by a media proxy must not own the Tokio Runtime scheduling that proxy. Hold the prepared plugin host and its registered-generation/workspace guards instead. Test callback release on an async worker after the synchronous engine owner is gone, and assert runtime/context reclamation plus listener closure after HLS teardown. A detached worker panic does not necessarily fail the caller or the test harness; observe the worker JoinHandle or clean subprocess stderr explicitly.

## Android presentation feature defaults

Keep the application EnableHcpp manifest policy explicit: Flutter host feature
configuration can inject HCPP into otherwise identical source builds. Compare
packaged metadata and executable hashes before attributing buffer callbacks to
Dart or Rust. HCPP/SurfaceControl and the main SurfaceView/TextureView selection
are separate controls. Preserve SurfaceView + Impeller Vulkan for the verified
policy; any future HCPP re-enable needs same-payload device callback regression
checks. Zero callback logs alone do not prove absence of GPU buffer leaks.

## Local engine archive and storage verification

Verify the artifact, patch and provenance archive before cleaning build inputs.
Resolve output symlinks before sizing or cleaning: engine outputs can occupy a
different Windows volume from the WSL checkout. Deleted Linux files and fstrim
output do not prove host storage recovery. Shut down WSL before offline VHDX
compaction; record the VHDX size and Windows volume free space before and after.

## Imported source totals versus unique snapshot totals

Keep worksNum as upstream display metadata. V2 page total describes the validated unique enumerated snapshot; duplicates or upstream unavailable slots can differ. Never weaken native incomplete-snapshot checks to hide provider pagination loss. Account-link providers must prove upstream exhaustion before reporting a smaller unique snapshot total, and preserve the original reference context across pages.

## Artist references, metadata and image loading

Song artist navigation preserves opaque provider artist fields through native identity normalization while keeping track-owned provider identity and canonical artist kind/type authoritative. Both More entry points and direct artist search share metadata hydration. Collection page responses contain the original request seed: merge enrichment deltas against that seed so later pagination cannot restore an old image over a hydrated header. Song/album/detail requests must update the same artist header without empty-field overwrite. Online artist portraits must not fall back to the first song's album cover; preserve explicit local artwork behavior.

The shared image loading ceiling is20MiB in Dart, native artwork transport and OS artwork publication. Preserve smaller explicit request limits and enforce both declared length and streamed body limits; rebuild/exercise the native library when these limits change. Download/tag-embedding policies are separate. A successful image GET alone does not prove client display compatibility: verify size against the actual loader and retain source thumbnail optimizations.

## Plugin capacity policy

Plugin source admission must stay consistent across native remote transfers,
Dart import/restore, and Android/iOS local document pickers. Native shared byte
ceilings live in `baka-plugin-host::limits`; V2 exposes a frozen `sdk.limits`
snapshot for independently updated providers. Count durable quota in UTF-8 key
and value bytes and preserve transactional rollback. A larger host quota does
not override individual provider snapshot budgets. Verify actual text/JSON/hex
round trips through QuickJS as well as declared and streamed HTTP boundaries;
hex/JSON copies can bind the heap before byte admission.

## Comment attachments

Comment media must survive provider mapping, native normalization and Dart/UI,
including image-only entries, nested replies and quoted parents. Providers own
service-specific image field parsing; shared Rust consumes reusable `images`
descriptors and checks remote references. Thumbnail and original URLs are
distinct: keep originals for zoom previews. Use the shared workspace-aware
artwork loader for both; direct Image.network bypasses revocation and byte caps.
Retained attachment widgets and root-level previews must observe `artworkEpoch`,
key their completed image state by scope, and reject fallbacks started by a
retired attempt. Test actual decoded frames and in-flight requests across
online/local/online, plus popup then page back under real WorkspaceShell.


## Download quality preferences and explicit retries

Keep the persisted download default independent from playback. Batch overrides are temporary; new batches read the saved download preference. A failed/cancelled audio job re-submitted from a batch must atomically refresh its requested quality and current missing-quality policy through the native ledger, after writers drain and under revision/generation guards. Preserve actual quality and completed transfer checkpoints; never relabel already transferred audio or resume partial bytes across qualities after restart.

Search quality metadata may be partial during playback. Restrict per-song candidate filtering to native download ordering, and use the frozen selected resolver's catalog for task-owned source admission. Never turn arbitrary plugin/network/authentication errors into quality fallback. Exercise real queue retry/reopen, distinct audio bytes and HTTP Range behavior rather than fixtures that ignore the requested quality.

## Durable lyric caching

Keep explicit source selection and saved lyric bodies independent of memory-cache eviction and elapsed time. A refresh may replace a saved successful body only while its publication fence is current; checking workspace/account ownership alone does not prevent a slower ordinary response overwriting a completed refresh. Bound individual bodies and in-memory retention separately. Persist provider/request identity with typed IDs, and retain existing sidecar direct reads.

## Durable browsing cache publication

Hydrate a disk body and install it under one cache publication fence; a separately read seed can resurrect a predecessor after refresh retirement. Followup transport admission must precede Cache::join: its factory executes under the cache mutex and must not acquire transport/registry/account locks. Memory hits skip SQLite hydration and writes; persistence uses remaining freshness and tracks successful writes to avoid sliding TTL. Retention budgets and concurrent execution limits are independent; queued requests remain owned by their consumers.

## Android bootstrap platform queries

Android playback engines can execute Dart before any Activity attaches. Register
platform queries used by bootstrap in the Application's engine initializer,
before Dart execution, on engine-owned channels. Keep interactive document
pickers on Activity-owned channels; a bounded retry cannot replace correct
registration ordering. Cover bootstrap queries with the Activity channel absent.

## Local diagnostic output placement

Write local test, analysis, build and crash diagnostic captures under
`artifacts/logs/<task>/`, creating the directory before redirecting output.
Do not redirect command output to loose log files in the repository root.
The existing `*.log` and `/artifacts/` ignore rules keep these captures local;
ignore rules do not relocate files already on disk. Preserve generated native
libraries needed by host tests when tidying the workspace.

## Android launcher shortcut icon validation

Static shortcut drawables must use explicit day/night color resources and shared app glyph shapes on a transparent canvas. MIUI can retain old shortcut glyph bitmaps across an APK upgrade: verify the installed APK identity and restart the launcher before judging an icon update; do not clear launcher data. Then toggle system light/dark with the launcher running and inspect actual menu colors in each mode. APK resource compilation or a standalone preview alone does not establish launcher rendering.

## Native lyric provider exports

Receiver normalization can rebuild an entire lyric line from its nonempty word list. Export word timing only when concatenated word text preserves the full original line; otherwise retain full text with line timing rather than lose untimed prefixes/tails or invent clocks. Background secondary channels need compatible containment/alignment and must not discard independent timing or auxiliary text. Preserve signed native lyric-clock offsets through the app boundary while observing receiver nonnegative-clock limits explicitly.

Durable lyric documents can predate derived export fields. Hydrate missing exports from the saved repaired model within the existing request-cache fence, retaining unreadable documents as-is. Hydration must not force a network refresh or write before the caller's publication fence.

## Float PCM playback speed

Android float/high-resolution PCM sinks must enable AudioOutput playback
parameters: float output bypasses the software speed processor. Share that
configuration across platform and native decoder sinks, including DSP float
output. Regressions must inspect the underlying AudioTrack speed and pitch for
slow/fast/normal playback and speeds selected before initialization; a player
clock or UI speed value alone does not prove audio output changed. Host shadow
tests do not establish real-device speed support or audible behavior.


## Shared audio-effects controls

Commit shuffle and repeat changes together in the native queue for the unified
playback-mode control. The player toolbar opens the shared
application-themed adaptive effects sheet, which consumes editor/preset back
navigation before dismissal. Preserve a selected preset only while its gain/filter values match.
Internal sheet transitions exclude outgoing controls from interaction and
semantics, and honor system reduced-motion settings for pages and disclosures.

Persist validated effect settings before publishing them. Keep first activation
retryable after a source-reload failure; raw PCM sinks must also admit enablement
at a complete buffer boundary. Slider changes must not restart the source. Verify
actual sample counts, timestamps, mapping, partial writes and Android JNI exports,
not only the settings values. AutoEQ text cannot retain nonzero postamp; offer JSON
without silently discarding it. Register bundled profile licenses in the app.


## System-first native audio fallbacks

Keep supported encoded media as the primary source and attach optional native
PCM through the existing compatibility source contract, except formats explicitly
selected as native-only by the sink policy. On iOS, recognized AC-4 and AV3A use
shared native PCM immediately; failed native admission must not return compressed
media to the system. Generic quality labels must not override an identified codec.
Quality tiers such as Pro are not codec identifiers. Inspect their actual bytes
even under misleading CDN extensions; do not route every Pro source to AV3A.
Keep native preparation diagnostics allowlisted and exclude raw provider errors,
URLs and headers; identify the attempted quality before a later fallback succeeds.
Unknown optional discovery must preserve unrelated formats until actual sample
entries establish codec ownership; stop at complete metadata rather than reading
unused media/tails. Android/iOS packet consumers must call the same application
packet decoder for core setup, bounds, reset, finite checks, channel order and PCM
serialization. Keep only buffer/mask/output adaptation at the platform boundary.
For optional fallbacks, defer network probing and native profile validation until
that fallback is requested. Container syntax validation at system-primary
admission must not impose a software decoder's narrower profile limits. Preserve decryption parents, workspace guards and cancellation
through lazy materialization. Retry explicit format failures only; network
failures and stale requests do not authorize a second playback attempt.

AV3A MP4 edits belong to the selected sound track. Convert movie durations and
media positions using their respective clocks; never treat media ticks as samples.
Replay coded history before trimming presentation PCM, map byte ranges after edits,
and emit gap-only ranges without original media reads. Bound edit count and EOF
rounding, and verify actual edited containers rather than only stripped fragments.

Separate causal codec delay from additional renderer presentation delay. Validate
container EOF length and unaligned replayed ranges against the core PCM rather
than trimming the entire reported processing latency.

Fragmented MP4 initialization can carry a rate-1 edit with unknown duration and
a positive media start that marks coded priming. Once flattening establishes the
sample timeline, materialize only the remaining edit duration; the decoder must
omit the priming samples and accept only nearest-movie-tick duration rounding.

## Playlist background identity and prewarming

Generated overview thumbnails must not be passed as explicit playlist artwork.
Automatic detail backgrounds follow saved member order independently of display
sort/filter, using the existing native ordering path. Prewarm the exact selected
hero bytes, decode and palette before navigation, and carry a nonauthoritative
initial cover while member order restores. Test distinct actual image bytes and
a cold palette on the first route frame; cached URL assertions alone miss
incorrect retained frames. Retire pending entry work when its route, tab,
workspace or newer selection supersedes it.

## Collection management ownership

Current-song titles and a static non-color marker persist through pause and move
with the current song's source and typed ID. Locator arrival tint is temporary
and subordinate to batch selection. Lazy metadata loading may recreate a list
without moving its target; preserve valid locates across those updates. Retire
arrival feedback when the target moves, changes or its page becomes inactive.
Check actual lazy metadata completion during scrolling, not only preloaded rows.

Window-level dropdowns must register local history on their source route and
notify the enclosing navigator when that history changes. Close the actual
overlay when its source route or tab becomes inactive; back must dismiss a
popup before leaving selection or consuming workspace tab history.

Retire ephemeral selection and sort drafts when their owner becomes hidden or
changes. Already-started transactional writes may finish, but fence their UI
callbacks by owner and refresh the visible owner afterwards. Freeze typed song
identities and metadata for a batch, retain failures for retry, and filter the
snapshot once after removals rather than once per item.

Batch selection keeps artwork and uses full-row/card highlighting without a separate selection control. Left swipes are paired start/end markers in visible snapshot order. Capture the start row's inverse selection state before changing it, then apply that same select/clear intent to the inclusive range; never invert mixed members individually. Taps do not establish an anchor or reverse a pending range intent. Clear pending anchors on select-all, retirement and owner changes. A horizontal selection gesture must not move/dismiss rows or consume vertical scrolling; regress both directions and busy state through real widget input.


## Dock transition performance

Keep expanded/compact player scopes fixed while their outer layers animate.
Updating inherited progress each frame rebuilds player listeners and artwork.
Drive height interpolation in the small dock render wrapper, and keep
scale/fade children cached. Animate the expanded player's horizontal glass
insets with a cached child, bounding contraction so progress and controls fit.
Regress build and layout counts separately: player contraction and compact
control width changes legitimately relayout text without rebuilding listeners.
Fence outgoing layers from pointer input, focus and semantics; retire them when
all transition clocks finish, and snap every clock when reduced motion changes.

Do not fade a live glass backdrop through an ancestor Opacity saveLayer. Keep
the capture on the scene and fade tint, highlight and content independently;
separate backdrop groups for overlapping transition layers. Verify actual pixels
near opacity endpoints in both themes: settled geometry misses compositing
brightness jumps. Stop subpixel spring tails without changing the visible curve.


## Playback visualization ownership

Serialize EventChannel cancellation across changing artwork/control surfaces; per-widget cancellation alone cannot prevent an old owner from cancelling a successor. Stop capture on pause and retire display-only release motion when hidden, even when its capture key is already null. Native borrowed buffers mutate in place, so paint invalidation cannot rely on list identity. Preserve physical-pixel motion coefficients through explicit device-pixel-ratio conversion.

## Player seek interaction ownership

Retire active seek previews by track identity as well as duration/notifier changes;
a shared position clock can outlive equal-duration track changes. Cancel the
whole seek on secondary pointer contact, route removal, or parent gesture wins.
A retired pointer can still deliver up through its original hit-test path, so
disposal must clear ownership before animation controllers are released.
Shader tests must await actual program/image loading and inspect off-track glow
pixels, accounting for physical-pixel head geometry and antialiasing at each DPR.

Lyric clocks must observe the full transport seek lifecycle. Pending seeks fence
queued old positions and interpolation; completion reconciles the native position
even without another periodic sample. Fence completions by request and source,
retire them on stop/selection/video/disposal, and never replay a completed seek
snapshot when reopening a player. Test late samples independently of seek events.


## Initial music input identity

Play-by-ID input is a lookup seed, not an established track identity. Use the provider-resolved typed ID for the initial music entity, keep provider ownership bound, and retain opaque link context. Ordinary metadata refresh continues to protect existing identity. Link handlers may support only collections, so allow music metadata fallback; never publish an unchanged echoed share caption as a resolved song ID. Reuse canonical queue IDs without collapsing JSON numeric and string identities, and do not let an old caption-ID entry bypass resolution.

## Local original audio preparation

Playback tests that reach source loading must supply a real audio fixture with
an absolute file URI. Native preparation can replace that URI with a leased
local stream; verify the served original bytes rather than requiring URI
identity. Keep native source validation enabled in queue and lifecycle tests.

Prepare local playback while the OS asset binding is live, then retain an owned
original handle through the installed source lease. Feed authorized original
ranges into the shared codec preparation and compatibility-source policy;
keep format discovery and decoder decisions independent of source scheme and
workspace. Platform sink capabilities belong in the common preparation policy.
Use positional original reads and separate I/O permits
from decoder permits so nested local range reads cannot starve decoder workers.

An unpublished prepared lease must be retired on stale selections, failed asset
adapter cleanup, failed pause/load and abandoned queued loads. Pin the original,
primary and fallback chain before publication; fail and clean up if capacity
removed a candidate during construction. Compare decoded PCM and seek ranges
with the online path, and keep host decoding proof separate from device output.

## Large landscape display presentation

Display presets must scale layout constraints, MediaQuery size/DPR, all insets,
display features and display corner radii together. Transform pointer and
semantics coordinates with the same stable root ancestry; preserve the system
TextScaler and mounted Navigators/popups across mode and orientation changes.
Native rounded-corner method results use host dp, so divide them by the scene
scale at paint time. Auto selection is a conservative low-density Android
landscape heuristic, not device identification; always retain Standard override.
Regress real WorkspaceShell transitions and editor keyboard displacement in
physical pixels, including frame zero and intermediate frames. Keep estimated
head-unit profiles separate from actual vehicle evidence.

## Collapsed player font metrics

Fixed-height collapsed players must pass finite vertical constraints to their
content. A centered Column still top-aligns overflowing children when remaining
space becomes negative. Regress actual font metrics and system text scaling,
not only the default test font; keep artwork centered independently of metadata.
Width-only queue reveal wrappers must also shrink-wrap their height. A Row's
loose but finite landscape height can make an Align without heightFactor fill
the workspace; regress the real shell and rotation during the portrait morph.

Landscape artwork shares a height budget with the lyric preview. Reserve the
preview's enabled secondary tracks and ruby metrics before async lyrics arrive,
including empty/error results. Check cover size and pane-relative position from
route frame zero through lyric completion; settled-only layout tests miss jumps.

## Startup work and discovery measurements

Remembered online quality belongs to the native queue and exact requested song identity. Record the actual resolved tier only after a current source loads successfully. Restore it separately from active-source diagnostics and global quality preferences; silent restore must not resolve or prepare media. Source requests for that song use explicit per-request quality first, then its remembered tier, then the global preference, with the existing fallback policy. Preserve it through checkpoint progress writes and inactive workspace drafts.

Silent restore publishes queue readiness before optional tag/artwork hydration;
keep required source binding awaited and fence late presentation by selection and
resolver ownership. Tests observe eventual presentation explicitly and hold I/O
to prove readiness does not await it. MP4 discovery can retain bounded already-read
prefix bytes and a suspended Range response across tail seeks and parser fallback;
keep both independent parser budgets and cancellation before cached hits. Compare
against a retention-disabled original reader, include fragmented-response resume,
EOF/backward replay and parked cancellation. Requested range lengths do not prove
actual network transfer, peak memory or device latency.

When reusing an admission response, transfer an unread body only to a fresh reader
at offset zero and request its exact bounded window. Preserve initial range,
length and encoding checks and pin subsequent reads to its observed strong ETag.
Test slow-body readiness and caller cancellation before required metadata arrives;
assert origin closure rather than only task cancellation.

Local lyric reads share serialized original-asset access with audio preparation.
After required library binding and original-write barriers, reserve playback
resolution before publishing the track to synchronous lyric consumers. Do not
wait for preparation before publishing the selection. Regress a held lyric read,
an already-open consumer and superseded prepared-lease cleanup with real audio.
Keep online concurrency and existing stale-selection guards intact.

When MP4 discovery already parsed an ALAC format, consume that format to produce
the validated compact layout on the same worker and share normal registration.
Carry the discovery response's length/strong ETag into playback and preserve the
ALAC-only Range requirement. Do not retain decoder bodies or add a URL cache.
Measure the complete metadata-free preparation chain separately from declared
codec admission; keep unrecognized-container discovery best effort.

## Semantic embedded lyric roundtrips

Embedded lyrics default to ELRC. Share the saved format/content/timing preference between new download snapshots and local manual writes; missing per-job formats use fixed ELRC defaults rather than current preferences. Freeze committed options before fetching local replacements, including while SharedPreferences has an optimistic pending write; serialize setting saves and preserve the previous choice throughout rollback.

The optional complex-only strategy classifies selected repaired vocal layout in Rust, not the source extension: duet/background roles and independent overlapping vocal rows require TTML. Ordinary original/romanization tracks use ELRC regardless of whether either track is word-timed. Translation, token readings, ruby, word gaps/overlaps and word-end differences alone do not trigger TTML; a singer-label flag alone is not a second vocal. Exact secondary relationships and independent word-end clocks require the explicit all-TTML policy. ELRC simplification cannot promise equivalent semantic re-import. Keep the external LRC output independent.

A matching generated companion may yield to embedded structure after recognized metadata headers are removed; edited text/timestamps stay authoritative. Apply word-mode flags per vocal/secondary track rather than document-wide, and never infer word timing from a synthesized paragraph-clock token. Validate both serialized formats against the same byte/parser bounds used for local reads. Windows directory tagging prefers ordinary atomic replacement, retaining POSIX replacement for held original readers; verify publication as well as preparation.

## Shared Miuix pull-to-refresh

Miuix browsing pages reuse BakaPullToRefresh for translated feedback and pending
operation lifetime; retain page-owned callbacks and original scroll controllers.
Keep short/empty children always scrollable. Pass only insets still owned by the
scroll content: physically consumed shell/header padding must not be added twice.
Discovery browse and comments retain their Material refresh presentation.


## Download manager settings and bulk record cleanup

Keep the UI concurrency choice synchronized with the native coordinator's own
admission limit before publishing success; updating only a Dart pump does not
change native admission. Bulk record cleanup must verify snapshot state,
generation and native revision after awaited operations, and must never cancel
a task retried by another caller. Use the page-owned Miuix feedback host on
standalone MiuixScaffold pages; a ScaffoldMessenger alone has no registered
Material Scaffold there.

Native task revisions advance for visible snapshot mutations. Full ledger reloads
must remain intact; when an existing task's revision is unchanged, reuse its
immutable Dart snapshot and continue hydrating tasks whose revision changed.
Preserve any newer live Track binding when deciding whether a snapshot is reusable.

## Browsing categories over wallpaper

Page-level categories use transparent text, theme-primary selected text, stronger
selected weight and a short rounded underline. Reuse BakaCategoryTab for playlist
categories, chart groups, artist songs/albums and comment sorting. Local browse
retains TabBar with a transparent backing and rounded label underline. Keep the
same presentation with wallpaper enabled or disabled; do not restore solid chip
fills, full-width bar backings or opaque selection blocks.

Compact filters and category pickers use BakaFilterChip or BakaFilterChipTheme:
light translucent selection tint, a thin border and a checkmark. Keep the existing
high-contrast opaque fallback. Material RawChip can paint an opaque canvas under
its fill: clear both within the filter scope, without changing global palettes.
Verify actual composited pixels in light/dark themes, wallpaper on/off and large
text. Retain selected/button semantics, disabled behavior and 48px tap targets.

Center the artist songs/albums tabs as a group, keeping wrap support for narrow
panes and large text. Re-selecting an active artist tab must preserve batch
selection; switching to another tab retires it. Preserve local browse
TabController/TabBarView ownership,
retained state, callbacks and typed category IDs. These browsing rules do not
automatically redesign settings cards, dialogs or the desktop lyric window.

## Wallpaper header boundaries

With custom wallpaper enabled, shared small and collapsing top bars must meet
content without black seams, dark bands, solid bottom strips or decorative
separators. Preserve genuine blur behind every title row, including scaled text
and intermediate animation frames; foreground controls remain sharp.

Use HeaderBackdrop with two private bounded stages: horizontal capture, then
two-axis blur of that intermediate. Split horizontal sigma by sqrt(2) across
both stages, preserving the nominal combined variance, and keep the full
vertical sigma in the second stage. That stage needs a real horizontal pass to
normalize bounded vertical sampling on Impeller. The outer capture also isolates
dark content below the header on raster backends that ignore Gaussian bounds.
Keep both stages ungrouped under BackdropGroup: two layers, three nonzero axis
passes. Do not restore segmented variable-radius filters or scale filter passes
with density/height. Do not reduce the configured sigma for short headers.

Apply dstIn with drawPaint after both stages, inside the outer private layer,
then paint normal tint across the full header. Masking only the inner stage
reveals horizontal-only blur underneath; an extra ancestor saveLayer can lose
the live source. Cover fractional edge pixels without an antialiased mask fringe.
Feather only the known blank padding below titles (8dp with subtitle, 4dp
without), reducing that extent while the small title rises into the padding.
Drive foreground and mask from one animation consumer. Do not change title
geometry or navigation/scroll ownership to conceal an edge. Caller-supplied
bottom content does not itself guarantee trailing blank padding.
Disable the feather when arbitrary bottom content is present; keep full blur
through that content instead of assuming its last pixels are blank.

Build title text and its width constraints outside the header animation consumer.
Scroll/title clocks update position, opacity and feather only; parent updates
still refresh text, theme, accessibility metrics and accessory widths.
Reuse the latest backdrop widget subtree while its feather extent is unchanged;
reset it on parent updates. Cache neither backdrop pixels nor a separate paint
layer: moving content behind a retained header must still update the blur.

Preserve no-wallpaper tint, high-contrast fallback and zero-blur bypass. Test
both blur axes, tint, adjacent dark content, patterned edge gradients and fixed
layer count. Mount the actual shared title layout, expose its background pixels
without glyph contamination, and cover title/subtitle rectangles in settled and
animated expanded/collapsed states, large text, light/dark and fractional DPR.
Keep host results separate from repaired-build device pixels and frame timings.

## Explicit original deletion

Download deletion drains the writer and rereads its finalized path before deleting;
an admission-time filename can differ after format detection or conversion. Remove
the ledger record only after successful deletion; retain ownership on I/O failure.
Local list removal and original deletion are separate commands. Provider consent
must complete before native index removal, and accepted deletion/completion work
must drain before service close. Recheck route ownership before starting deletion.
Keep serialized native calls in their owner's zone, but deliver results/errors via
caller-owned futures so separate error zones cannot swallow command failures.

## Collection artwork handoff

Search-to-detail navigation warms already-cached entry bytes at the exact header decode size and palette without awaiting another HTTP request. Retain the entry artwork URL independently of hydrated originals. Let a pending preview fill an empty header even after the original URL changes; publish an original only after successful decoding, and never let late previews/responses or palettes overwrite a newer image. Preserve the preview on original fetch/decode failure, clear invalid replacements without a preview, and discard remote frames/completions when the artwork workspace epoch changes. Keep network bytes in the existing bounded shared cache. Widget regressions must await real codec work as well as route frames.
