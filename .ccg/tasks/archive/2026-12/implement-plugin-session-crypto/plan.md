# Implementation plan

## Scope and ownership

1. Native SDK worker: bounded generic X25519, HKDF-SHA256 and
   ChaCha20-Poly1305 functions, frozen JS SDK wrappers, native/QuickJS tests.
2. Private protocol worker: provider handshake, memory-only sessions, request
   envelopes and offline protocol regressions outside all Git repositories.
3. Developer-contract worker: portable SDK typings, reference docs and shared
   tests; no PC client implementation.
4. Lead: offline bytecode virtualization and obfuscation, protected artifact
   distribution, release metadata, cross-repository validation and commits.

## Constraints

- No external Claude calls.
- The plugin owns wire platform/version metadata; iOS uses the plugin's Android
  wire identifier as expressly requested. Do not add host metadata APIs.
- New provider protocol source, build inputs and source maps must never enter
  the plugin repository's Git history. Keep them outside that repository.
- Only protected provider artifacts may be committed; existing frozen legacy
  distribution stays unchanged. Preserve unrelated working changes.
- Never commit real credentials or use golden-test credentials in production.
- No push or deployment; no PC application changes.

## Verification gates

Native reference vectors, malformed inputs and auth failures; actual lean
QuickJS execution; protected-versus-source protocol parity, renewal/concurrency,
encrypted errors and credential redaction; affected distribution regressions;
developer npm and native suites; staged-file and protected artifact review.
Live acceptance requires separately supplied real configuration and credentials.
