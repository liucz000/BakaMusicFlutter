# Android startup failure diagnosis

Scope: inspect the supplied startup export and current source; no runtime code changes.

## Confirmed evidence

- Reported release: 0.6.0+6000; Android build PKJ110_17.0.1.201(CN01).
- The failing session records audioServiceInit failure at 1796299231773 and Startup failure at 1796299231802. Library, engine/plugins and appearance stages complete.
- An earlier session records audioServiceInit success at 1796299050955, accepted own-app controllers and subsequent playback. This is not evidence of a universal missing-service configuration.
- Current AndroidManifest declares AudioService. The generic manifest advice comes from ClientInterface.configure checking serviceConnectionFailed.
- connect() starts before Dart configure. If the connection future fails before configureResult exists, its exception is discarded and a boolean is set. configure then throws the generic advice. No successful-connect path clears that boolean. configure does not itself start a fresh connection.
- The current export does not preserve the underlying connection exception. The failed session contains no controller acceptance or rejection event.

## Interpretation and limits

Confirmed immediate cause: Android audio-service connection failure propagates through AudioService.init and the startup failure barrier.
The initiating OS/Media3 connection failure cannot be identified from this export. Background restrictions, service recreation and transient binding failure remain hypotheses, not findings. Source reviewed is the current checkout; exact shipped artifact parity has not been established.

## Recommended fix scope

Preserve native connection exception/cause and connection lifecycle diagnostics; make connection state recoverable with bounded retry and correct lifecycle/cancellation handling. Do not treat missing manifest configuration as established, suppress initialization failure, or assume a Dart-only retry repairs native state. Verify failure-before-configure, failure-during-configure, successful recovery and detach/cancellation with native connection tests, then reproduce on the affected device.

Temporary user triage: force-stop and reopen, or reboot and reopen if necessary. Recovery is unverified. Do not require clearing app data or reinstalling.

## Review

Local review only. External Claude calls disabled by user instruction. Existing unrelated working-tree changes excluded. No new reusable convention identified.

Validation: flutter test test/startup_tasks_test.dart passed (8 tests). This verifies the existing startup barrier only; no affected-device or native connection reproduction was performed.
