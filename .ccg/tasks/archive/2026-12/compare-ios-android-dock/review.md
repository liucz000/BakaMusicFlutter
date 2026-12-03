# Comparison findings

Current online and local shells both instantiate ScrollNavigationDock. Its scale/fade, glass inset and spring implementations have no iOS-specific legacy branch. Platform-specific shell code only adjusts the bottom safe-area viewport and dock padding. Latest dock adjustments are committed through 1b24067; installed iOS artifact provenance was not inspected.

Current Android-only gates cover desktop lyric overlays, audio-reactive FFT capture and PCM audio effects. Shared player and lyric presentation do not imply complete platform capability or device parity. iOS original-file access uses Files authorization and coordinated access.

Validation: D:\flutter\bin\flutter.bat test test/scroll_navigation_test.dart --reporter compact: 20 passed. Local source review only; no Apple/device verification or external Claude call. No production code changed and no new specification rule is needed.
