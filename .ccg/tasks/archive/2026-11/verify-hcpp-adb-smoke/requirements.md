# Scope

Use the existing pinned HCPP engine build and current app sources. Refresh the stripped artifact bundle, verify and build only arm64 release, then install as an update preserving user data. Run a short device check for startup, playback and foreground/background restoration; inspect app-scoped logs for crashes and release-buffer errors. Do not infer leak freedom or complete device coverage from this smoke test. Keep raw device diagnostics out of Git. Leave pre-existing implementation changes untouched. External Claude is disabled by explicit user instruction.
