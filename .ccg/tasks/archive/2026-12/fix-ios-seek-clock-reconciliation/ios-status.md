# iOS status

Progress/direct seek lyric synchronization is implemented and host verified in this commit. The shared transport now publishes seek lifecycle state; the lyric clock protects pending targets against old position delivery and reconciles native completion. Continuous/reversed requests and retired sources cannot publish obsolete completion times. Existing Rust timeline and lyric rendering remain in place.

Validation: 163 focused player/lyric/slider/iOS-event regressions passed; a post-review lifecycle/loading subset passed 36 tests (overlapping coverage). Scoped analysis has no errors/warnings and two existing informational deprecations. Real pointer tap/drag is exercised through an iOS-configured Flutter host widget, not an iPhone.

Apple compilation, simulator and affected-iPhone acceptance remain pending. Next: build a new IPA and verify playing/paused progress dragging, progress tapping, repeated forward/backward seeks and lyric-row taps. Existing platform parity and free-account signing/renewal limitations remain open.
