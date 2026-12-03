# Plan
1. Inspect native container discovery and Dart source preparation independently.
2. Optimize bounded MP4 discovery reads in Rust, with request-count and codec regression coverage (native worker owns probe.rs and new probe integration tests).
3. Implement any independently evidenced Dart/local preparation bottleneck in its own files, retaining stale-request and ownership guards.
4. Review combined diffs, run focused then broader native/player tests, record limits and results.
5. Commit coherent fixes and archive the completed task. Preserve pre-existing lyrics.rs edits.
