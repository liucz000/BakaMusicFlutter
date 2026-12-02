# Assessment and local review

## Recommendation

Retain provider-specific handshake framing, AAD, endpoint mappings, quality
mapping, session renewal, bounded retries and response normalization in V2 plugin
code. Add reusable native X25519, HKDF-SHA256 and ChaCha20-Poly1305 primitives to
the SDK. Existing HTTP byte bodies/responses, headers, status codes, cancellation,
HMAC-SHA256, random bytes and plugin-local durable storage are already available.
HKDF can technically be composed from existing HMAC; a native primitive is cleaner.

This follows the existing spec's provider-protocol ownership rule. Native crypto
does not imply provider-specific native session logic. The host should not gain
a dedicated provider request function or compile upstream endpoints into the app.
Expose truthful, minimal generic runtime platform/application metadata if needed;
use a plugin-scoped random installation identity rather than hardware identifiers.

Pure JS crypto is technically possible but would add crypto implementation and
runtime cost without using the existing native SDK boundary. A full native
provider engine offers stronger key containment but couples protocol fixes and
credential rotation to app releases. Treat native opaque key handles as a future
generic facility only if a concrete secret-isolation requirement appears.

## Credentials and actual constraints

The application proof credential, user subscription credential and ephemeral
session keys are distinct. The documented wire messages do not prove where the
client executes its crypto. Native storage is an optional client policy unless
the service imposes additional admission requirements. No server implementation
or production acceptance was verified here.

Plugin-visible credentials are extractable; native embedded credentials also
cannot be assumed unextractable. A JS-readable key handle cannot prevent an
authorized plugin from using that handle as a signing/decryption oracle. Merely
wrapping a shared credential with an app-shipped key does not solve distribution.
If distributing a shared proof credential is unacceptable, credential issuance
or an explicitly permitted intermediary needs separate agreement with the owner.
Do not introduce an intermediary by default.

Session keys stay in memory, never sdk.storage or diagnostic logs. Existing
plugin storage is SQLite string storage, not a secret vault. Proof provisioning
and rotation remain explicit unresolved operational inputs; do not invent values
or reuse credentials extracted from another application.

## Existing integration and migration scope

The V2 generator currently derives its transport from a frozen legacy generator,
and sends plain JSON for media. Its common POST wrapper parses JSON immediately
and throws on non-2xx before the new encrypted envelope can be interpreted.
Implement a dedicated V2 source adapter; preserve frozen legacy distribution.

Apple catalog, lyric and key callbacks currently use older route/authentication
conventions. Review all of them against the new app routes. Preserve the existing
media.license callback and native HLS/decryption/decoder path. Compare /app/url
against /app/getUrl using supported tiers and returned media; do not blindly
switch and lose encrypted-source quality coverage. Retain IDs and provider
ownership, verify quality mappings rather than carrying old inversions forward.

Session singleflight can be plugin-instance scoped initially. Do not add native
cross-plugin sharing merely because several platform packages use one service.
Bind sessions to origin, credential/configuration revision and runtime owner.
Retain request-specific session snapshots across renewal; late old responses or
401s must not use or clear newer session generations. Cancellation of one waiter
must not poison other callers' shared handshake.

The reference client checks serverTime before needHandshake in a 401 response;
when both occur it may retry the stale session. Its blocking and suspending
handshakes use separate locks for one engine. Response opening reads the current
session instead of the request's session. These are source-derived integration
hazards, not demonstrated production failures. Reimplement the state machine
with targeted tests rather than copying these choices.

The reference native environment probe checks its own process name and signing
identity. Do not transplant those checks or present client-supplied flags as
remote attestation. The documented platform whitelist excludes iOS; this is a
service compatibility issue independent of native Rust compilation.

## Validation

Read-only baseline: node --test tests/ikun-source.test.cjs
tests/ikun-quality-table.test.cjs in the sibling plugin repository: 105 passed.
These fixtures exercise the previous plaintext contract, not new-protocol or
device acceptance. No business code changed; no application build required.

Implementation gates: supplied golden vectors in native and real lean QuickJS
hosts; encrypted binary POST and empty GET tags; exact raw query/AAD and HTTP
status; encrypted errors; bounded clock/session recovery; concurrent renewal,
cancellation and old-generation responses; unavailable SDK capability; media
resolution plus actual Apple license callback; separate authorized live/device
acceptance. Never downgrade a required encrypted business route to plaintext.

External library documentation checked for X25519, ChaCha20-Poly1305 and zeroize.
Prefer maintained implementations over copying custom cryptographic primitives.
No external Claude review ran. No production endpoints or credentials were used.
