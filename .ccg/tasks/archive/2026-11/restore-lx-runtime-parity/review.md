# Review and validation

Local independent reference audit and code review completed; no external Claude
calls, per machine-wide user override.

Resolved findings:

- Mobile environment incorrectly identified as desktop; version already present.
- Missing console grouping broke script requests. Complete bounded methods now
  tolerate circular log arguments; SDK logging capture precedes facade install.
- Default 15s HTTP vs 10s readiness deadline prevented legitimate initialization.
  Restore 13s LX HTTP default, 65s watchdog, 70s native/caller startup budget.
- Independent review caught native 30s JS deadline despite the longer adapter
  watchdog. Native-only configurable entry budget plus observed production
  initialization resolves this; ordinary V2 retains default30s.
- Final review caught startup allowance leaking into the media budget. Outer
  allowance is now separate; media retains its original budget with only measured
  LX startup time excluded. A deferred real200ms initializer succeeds with an
  immediate media response under a100ms media budget, whereas a250ms response
  still times out. Independent re-review found no remaining blockers.
- Async inited rejection initially waited for watchdog; invalid initialization
  now rejects ready immediately. Final negative fixture suite passes promptly.
- Existing generated adapters embedded old JS; exact grammar + pinned hashes
  refresh known wrappers without changing manifest/original export bytes.
- HTTP test fixture FIN raced Windows response consumption. Hold the socket
  through assertion and release explicitly; full host suite passes.

No unresolved Critical finding. Remaining compatibility boundaries are recorded
in docs/design/plugin-v2/LX_COMPATIBILITY.md. This is a concrete compatibility
repair, not proof that every external LX source or the entire original product
API is supported. git/local routes, per-request native abort, UI announcements,
some byte/timer/guard semantics and device/remote evidence remain outstanding.

Final verification:

- FFI full lib suite: 496 passed, 17 explicit ignores.
- Plugin host full suite: 105 passed, 2 explicit ignores.
- Current Windows cdylib built; targeted Flutter suite: 9 passed, 1 private
  source probe skipped. No APK/device verification.
- Real default13s stalled initializer repeated for disposable conversion and
  fresh playback. Real31s stalled initializer passes through production loader.
- rustfmt --check on changed Rust modules, node --check on changed JS,
  git diff --check pass. Existing unused baka_reload_plugins warning remains.
- verify-security JS scanner: FFI3 and host4 JS files, no findings. Rust changes
  reviewed manually (generic scanner does not establish Rust security).
- verify-quality: pass, 28 module-level warnings in the FFI tree, largely existing
  file lengths/format; no errors. verify-change passes, README informational
  suggestion addressed by linking the parity matrix from plugin DESIGN.
- Skill JS launchers needed a CommonJS loader because machine package.json sets
  type=module; script files and machine configuration were not modified.

Validation commands and source reference commit are in the parity matrix.
