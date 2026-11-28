# Release validation

- Version-only change: pubspec.yaml 0.5.5+5005 -> 0.5.6+5006.
- Local review: existing main push/version-change gate triggers the Android and iOS workflow. No manual tag/dispatch needed.
- python -m unittest discover -s scripts -p test_mobile_ci.py -v: 31 tests passed (includes publication, handoff and version gating).
- python scripts/ci_mobile.py version --always: build=true, version=0.5.6+5006.
- git diff --check: passed.
- External Claude review skipped under machine-wide user override.
- CI compilation, package verification and publication remain pending the push-triggered workflow; local tests do not establish package or device success.
