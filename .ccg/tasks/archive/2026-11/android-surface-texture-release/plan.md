# Plan
1. Lead: update scripts/build-release.ps1, .github/workflows/android-release.yml and scripts/publish_mobile.py. Explicit Surface standard build followed by optional ARM64 Texture build, shared Rust compilation and independent symbol directories.
2. Worker (parallel): update scripts/test_mobile_ci.py and docs/CI.md for the exact three-APK contract, missing/corrupt compatibility-package rejection, and release handoff coverage.
3. Run mobile CI tests, PowerShell syntax validation, workflow lint if available; locally review final diff. External Claude reviews disabled by user.
4. Record results, archive task and commit coherent changes without pushing.
