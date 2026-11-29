# Experiment closed as superseded

On 2026-11-29 the user selected the official Flutter engine with explicit HCPP
off. The custom native engine is archived; it is not a production dependency.
This task is closed by that scope decision, not by satisfying every original
device and packaging acceptance criterion.

The private archive D:/Backups/BakaMusicFlutter/hcpp-engine-20261129.zip contains
the completed engine artifacts, exact source patch and integration snapshots,
native tests, symbols, selected findings and the tested unstripped patched APK.
SHA256: 5f882d4afc26a8188a57719f05d6ea2902461997fa3d50cedcfbfd050acda643.
Archive integrity and manifest checks passed. See the sibling README and the
archive-hcpp-engine-restore-stock task report for restoration and cleanup details.

External Claude review was never invoked. Earlier local agent review covered
startup JNI ordering, SDK/symbol gating, callback and fence ownership, and build
wiring. The native build and short API37 callback/lifecycle validation produced
the archived evidence; those do not establish long-duration leak safety or
performance benefits. API34/35 device coverage remains unverified.

The later stripped APK was not completed/device-tested. The old bundle verifier
rejects the extra LICENSE.android_symbols.md member in the upstream symbols ZIP;
the archive preserves that known limitation rather than claiming it passed.
The symbol library matches the actual tested unstripped APK. The archived
historical stock control lacks explicit HCPP metadata; a fresh official
explicit-off APK was built and verified during the restoration task.

All experiment-specific tracked integration changes and untracked production
startup/engine-CI wiring were removed after verified snapshotting. The shared
Flutter SDK was kept intact. Large build inputs were cleaned and Ubuntu's VHDX
compacted; smaller policy-blocked residuals are listed in the restoration report.

Upstream issue: https://github.com/flutter/flutter/issues/197561
