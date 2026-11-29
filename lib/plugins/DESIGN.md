# Contract design

2026-11-28: the next LX alignment implements per-request native transport abort
with one error callback, ordered quality filtering and prepared git/local
musicUrl contexts. LX byte tools retain reference CESU-8, permissive Base64,
binary identity, MD5 guards and Java crypto IV behavior. Long script timers
chain bounded native waits without shortening the requested delay; ordinary V2
byte behavior remains standard. Product/UI boundaries stay in the parity matrix.

2026-11-28: LX initialization and playback compatibility repairs are recorded in
[the native parity matrix](../../docs/design/plugin-v2/LX_COMPATIBILITY.md).
Production loading waits for observed `inited`; recognized historical generated
wrappers receive the adapter fix without changing saved exports or identity.
Mobile environment, bounded console methods, HTTP startup budgets and encrypted
media responses have native regressions. API/product/device gaps remain explicit.

2026-11-28: source presentation uses `pluginDisplayName`, resolving the current
installed manifest, retained disabled metadata and saved installation name before
a localized generic fallback. Package IDs and source protocols never become
ordinary fallback captions. Shared collection/search subtitles, home/discovery,
song identity headings, system audio/video metadata and download `{platform}`
filenames use this policy. Creator/album text and typed ownership/copy payloads
retain their original meaning. Mounted collection pages observe catalog changes
without refetching or discarding their rows. Resolver management compatibility
descriptions match declared source protocols to installed eligible public main
providers, including disabled providers, and show uppercase series codes instead
of mutable names. Other families and unmatched protocols are omitted. Future
public series appear automatically. Retired plugin cards retain their own saved names even when a current
installation reuses the same ID. Logs, source URLs and identity clipboard JSON
remain technical metadata; logs and error messages retain canonical IDs. Active
audio/video source captions and retained music metadata observe catalog changes
without altering actual albums, lyrics, media identity or playback. Restore
publishes its revision after installed metadata is ready, including when the
already-applied runtime cannot checkpoint the registry; parse/activation failures
do not publish a new catalog. Host regressions cover these boundaries; device
verification remains separate.

2026-11-28: evaluate original LX documents without injecting named function
parameters, which conflict with scripts declaring lexical bindings such as
`const { env, lx } = globalThis`. Publish the module/exports facade and rejecting
require stub on the package's isolated compatibility global so indirect lookups
retain the same behavior. Preserve the original source and header metadata.
Announcement events do not impose an update gate; native regressions cover an
announcement followed by successful delayed initialization, settings, disabled
compilation, dynamic globals and denied Node access.

2026-11-28: playlist/chart browser headings resolve the current installed
manifest name without changing request ownership. Native discovery normalizes
both nested category groups and the flat `group`/`category` metadata emitted by
distributed public V2 providers. Flutter forwards page-level `pinned` lists
emitted by internal providers to that same native normalizer. Pagination merges
groups and pins with typed-ID deduplication; group members retain their original
filter metadata. Already-installed public V2 packages recover their grouped
picker through this app change; recovering their lost common-category markers
also requires the corrected provider output. Provider-specific HTTP/parsing
continues to live in the independently updatable plugins.

2026-11-28: phone import is a temporary foreground LAN handoff, rather than a
persistent remote-control service. Rust discovers eligible private IPv4
interfaces and owns the listener, HTTP validation and cancellation. A random
256-bit fragment token authenticates submissions; the phone page removes the
fragment from its address history, sends the token as a header, and has no
third-party scripts/resources. Exact local Host and Origin checks, no-store and
no-referrer headers, bounded socket workers, request deadlines, body/header
limits and rate limits constrain untrusted LAN traffic. One pending link is
retained per five-minute session. URLs with credentials or non-HTTP(S) schemes
are rejected. Plugin URLs may contain query credentials; they are never shown
or included in phone-import error messages.

The original workspace permit and receiver generation guard downloads,
inspection and registry publication. Flutter owns the sheet and confirmations;
the first confirmation permits download/inspection, while the second installs
the retained bytes as one registry update. Preview subscriptions allow at most
20 direct children, no nested subscriptions and 10 MiB total downloaded source;
the native 10 MiB per-response bound also applies. Registry changes invalidate
previews; loaded manifests must equal those shown before publication. Stopping
while the platform registry write is pending compensates that write and restores
the prior native registry. Native cancellation before publication does not
reinitialize previous plugins. Receiver URLs are QR/copy capabilities, distinct
from the submitted plugin URL. The latter is persisted only as ordinary source
metadata after an approved installation.

The receiver uses plain HTTP on a trusted local network; it provides handoff
authentication and local confirmation, not transport confidentiality. There is
no internet relay or automatic network/firewall configuration. Wi-Fi client
isolation, host firewalls, IPv6-only networks and physical phone/car/TV behavior
need separate device validation. Security scanner rules do not recognize Rust
or Dart, so manual protocol review and actual HTTP/cancellation tests provide
the relevant validation.

2026-11-28: current providers offer a user-confirmed data migration to another enabled provider with the exact same source protocol. Reuse the guarded identity conversion for library records, download ownership, preferences and native active/inactive queues without altering either installation or its settings. Persist the destination in `plugins.dataMigration.pending.v2` before crossing stores; reject overlapping moves and retain that destination across interrupted retries until every store and queue completes. Import and restore never trigger this explicit move. Host regression tests cover typed-ID collisions, persistence failures, interrupted retries, menu cancellation and target revalidation; device verification remains separate.

The canonical [specification](../../docs/design/plugin-v2/CANONICAL_CONTRACT.md) defines package IDs, source protocol namespaces and entity ownership. JSON factories validate before creating private state; recursive snapshots detach caller data and reject cyclic graphs. Public metadata, lists and nested maps are immutable.

Entity identity includes provider ID, kind and typed raw ID. Safe integral numeric JSON values normalize to integers; strings remain distinct. No display name or resolver identity enters the entity reference. Binding validation rejects disabled/missing packages, duplicate package IDs, kind confusion, missing provider `media.prepare` and incompatible protocol declarations.

Validation is repeated at native and publication boundaries, with shared positive/negative vectors to expose drift. Provider-specific lyric and resolver protocols stay in independently updated JavaScript.

2026-11-28: application resolver binding admission accepts every direct public `cc.baka.<series>` package that declares `media.prepare`, when its declared source protocol appears in the selected resolver's `sources`; UI, bridge and native registry enforce the same rule. This replaces the former five-package allowlist, including the AM/Bilibili restoration filter. Package IDs and protocols remain independent V2 identities; Soda and future protocol versions need no client update. Nested public IDs and internal `lyra.mesh.*` providers retain their own media handlers. Unsupported bindings still fail atomically, covering restored, disabled and lazily loaded packages. Historical public-label migrations remain independent of resolver eligibility.

2026-11-28: rename the LX-specific management section to **解析插件**, and its
selection sheet to **选择解析方式**, covering LX conversions and native V2 resolvers.
Reuse the historical extension/LX graphic-equalizer icons for tabs and cards;
derive per-card origin from saved `conversion.format == lx-to-v2` metadata, never
from a display name. Preserve LX-specific legacy upgrade wording.

2026-11-27: introduced executable V2-only contracts; tested JSON boundaries, immutable metadata, raw ID normalization and explicit binding. Physical-device behavior and runtime cutover are outside this slice.

2026-11-27: removed plugin document extension/MIME gates. The same content parser recognizes subscription objects for local, pasted and remote imports, including BOM-prefixed JSON. Shared-document inbox selection reads content without consuming unrelated backup/audio documents. HTTP paths and queries are passed unchanged; a key ending in `.json` is data.

2026-11-28: restored historical LX import admission alongside V2. `__pluginPrepareImport` identifies LX source and uses the existing observed Rust conversion host before registry publication; the runtime remains V2-only. The import panel restores automatic/V2/LX selection for paste, files, URLs and subscriptions. Explicit LX supports obfuscated scripts; marked V2 always remains on strict V2 validation. Shared open-in classification retains historical LX hints, while authoritative validation and initialization stay native. Named LX re-imports reuse the original installation identity (including previously migrated entries), variables and disabled state before initialization; URL updates pin the expected package ID even when headers change. Conversion or activation failure leaves the installed registry and bindings intact. Tests cover original-script resolution through a public provider, same-name replacement, restore, disabled imports, failed replacements, remote subscriptions and panel fallback. These are host tests, not device playback evidence.
