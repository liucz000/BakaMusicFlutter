# Requirements and plan

User explicitly requests multiple genuinely performant, efficient and simple alternatives, considering all practical architectures without assuming Dart/JS. Reassess prior Wasm recommendation as candidate, not settled decision. Compare native/bundled vs native dynamic, Wasm, Lua/Luau/Rhai, V2 JS, declarative adapters, out-of-process and remote execution. Distinguish computation from end-to-end network/user performance. Rank by explicit product assumptions, preserve old JS compatibility and complete capability parity. Deliver decision document and concise actionable recommendation, with measurable selection gates rather than made-up benchmarks. Planning only, no runtime/dependency implementation. Reuse prior multi-agent inventories; agents previously reported workspace credit exhaustion. No external Claude calls.

1. Verify primary runtime sources and local existing proposal.
2. Write comparisons by execution architecture and core tradeoffs, assess full capabilities, choose realistic finalists, baseline/benchmark design, migration constraints.
3. Revise previous proposal to indicate open runtime selection. Check links/fences/coverage/diff, archive task, commit documentation only.

Accepted steering: plugins MUST independently install/update/rollback after app release. Bundled native/Dart AOT and native-first dual-artifact routing are excluded as default. Main finalists: Wasm, Lua/Luau, QuickJS V2; no language preset.
