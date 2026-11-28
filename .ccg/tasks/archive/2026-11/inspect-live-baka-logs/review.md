# ADB log inspection

- Connected to the running Android app and verified installed version 0.5.6.
- Captured buffered app logs and started a hidden, PID-filtered live logcat capture in temporary storage.
- Observed repeated SurfaceComposerClient release-buffer errors and notification update rate-limit warnings.
- No Flutter exception, Rust panic or app fatal stack was observed in the inspected app logs. System crash-buffer entries were not evidence of a Baka crash.
- Verified the live capture process remained active and the output file received data. Capture follows the current app PID; restarting the app requires a new capture.
- No application code changed. Runtime diagnostics and device identifiers are excluded from version control.
- External Claude calls were skipped under the machine-wide user override.
