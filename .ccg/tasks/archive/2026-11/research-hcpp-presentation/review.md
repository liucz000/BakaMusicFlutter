# Local research review

Cross-checked official Flutter guidance, pinned local engine sources, upstream PRs #192969/#194591 and AOSP/NDK buffer callback behavior. Explicitly separated activation, observed device behavior, source hypotheses and unexecuted engine experiments. Complete merged #194591 patch passed git apply --check against the exact pinned SDK, with no application to the shared SDK. No engine compilation, unit tests or patched-device validation was performed. Production application code and presentation policy were unchanged. External Claude calls were not run per user instruction.

Key limitation: #194591 is a technically relevant missing fix, not yet a demonstrated solution to the Xiaomi callback error. Research is complete; actual engine-fix implementation and device acceptance remain future work.
