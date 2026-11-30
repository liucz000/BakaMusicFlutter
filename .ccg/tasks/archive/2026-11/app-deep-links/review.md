# DeepLink local review

Implemented Android custom-scheme reception and Rust admission through the existing ABI, four existing shortcuts plus common application destinations, selected-provider/type/keyword search, typed V2 entity details and selected-provider HTTP(S) sharing-link resolution. Existing V2 capabilities suffice; no manifest capability or apiVersion change was needed. The authoring repository documents this contract and provides URL-building examples.

Verification:
- Isolated feature-only checkout at the preceding shortcut commit: 82 Flutter tests passed, including real native decoding, search selection, provider capability/identity failures, entity preview/hydration/no automatic playback, lifecycle/route ownership, local home and all three navigation regression suites.
- Additional final host test run: 8 passed, including a busy/nonoperational transition while a blocked online link is awaiting the user's workspace switch, disposal/cancellation and preservation of unrelated routes.
- Native app_link targeted suite: 8 passed, including the existing ABI envelope. Host DLL rebuilt. Android ARM64 release Cargo build completed successfully. No new FFI symbol was introduced.
- Android AppLinkIntentPolicy JVM tests and resource processing passed. Declaration/shortcut contract: 3 passed. Public VIEW intake is distinct from audio content and exact launcher actions; Flutter automatic deep-link handling is disabled to avoid duplicate routing.
- Scoped Flutter analyzer exited successfully with no errors/warnings; informational Material import deprecations and brace-style suggestions remain.
- Authoring npm test: 30 passed, 1 native suite skipped because no configured real probe; no provider JavaScript/example protocol changed. Authoring commit d25dbe5.
- Scoped diff whitespace check passed. Staged shared files were reconstructed from the isolated tested snapshot, preserving the concurrent unrelated cache implementation in the working tree.

Security review: strict 8192-byte URI admission, raw authority validation before normalization, strict percent/UTF-8 decoding, duplicate/unknown query rejection, canonical package/type/typed IDs, no ownership override through metadata, installed capability admission, workspace/catalog revocation guards. URL receipt does not import/install a provider, unlock or switch workspace, autoplay or mutate the queue. Only explicit user playback actions use existing playback admission. Native parser does not perform network operations.

Review findings resolved: direct links.resolve response shape, chart canonical identity, settings scope loss across a root route, genuine local home reuse, keeping blocked requests through an explicit transition, and retired entity actions. No outstanding critical finding. Public URLs were checked against Flutter/Android official deep-link configuration guidance. External Claude was not invoked, as required by the user override.

Limits: no new test APK was distributed and no cold/warm Android device UI run was performed for this change. Host/widget/compile results are not device evidence. iOS and desktop URL registration were not changed. Isolated checkout remains available for review, and the unrelated in-progress cache work remains unstaged.
