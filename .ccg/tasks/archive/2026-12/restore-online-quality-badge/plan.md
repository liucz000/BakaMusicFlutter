1. Native worker owns playback_queue.rs, workspace_queues.rs and queue tests: qualityRecord command with track+quality, lastPlayedQuality snapshot string/null, separate quality record in durable snapshot; exact identity validation, legacy compatibility, workspace isolation and checkpoint invalidation.
2. Service worker owns player_service.dart and service regression tests: lastPlayedQualityNotifier from native snapshots; record successful remote resolved quality only, preserve activeQuality semantics and preferences; verify silent legacy/workspace restore and failed/stale requests.
3. Lead owns player_page.dart and player_landscape_test.dart: observe restored-quality notifier; display/select actual ?? lastPlayed ?? preferred; mount regression proving UI updates while inactive.
4. Native unit tests/build, service and player Flutter suites, analysis and independent local review. No Claude per machine-wide override.
5. Archive and atomic commit after verification.
