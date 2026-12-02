# Review

Media3 1.11.1 AudioSinkConfig.buildUpon() does not support replacing Format. Retain legacy buffer forwarding in a small compatibility helper with method-local deprecation suppression, matching the upstream copy-builder approach. Channel mapping, timeline and media period identity are preserved. No external Claude review was invoked, following the machine-wide override.

Validation: :just_audio:testDebugUnitTest passed (26 tests, zero failures/errors). Production Java compilation ran without the two reported deprecation warnings. git diff --check passed. Existing unrelated Rust changes were excluded from the commit.

No new general specification required; existing PCM metadata preservation rules apply.
