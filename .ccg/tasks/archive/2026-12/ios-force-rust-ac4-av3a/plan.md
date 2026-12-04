1. Implement AV3A virtual PCM source using existing Rust decoder/container libraries, bounded original/HTTP reads, cancellation and source ownership. Worker owns new av3a.rs and av3a_tests.rs only.
2. Root owns proxy session/stream integration, target policy, input discovery, dependencies and asset delivery. Use existing framework; do not add a public FFI API.
3. Separate worker owns AC-4 preparation policy helper/tests in ac4.rs only, coordinating call signatures with root.
4. Verify core/native tests and focused Flutter metadata/compatibility tests, inspect iOS packaging contract, then independent local code review and resolve findings. No external Claude.
5. Update private iOS status/spec, archive task and atomically commit only this task's changes. Do not include pre-existing staged work.
