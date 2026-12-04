# Local review

No correctness blockers found. `_acceptJob` still records the latest native job
before reusing a task. Reuse requires an unchanged native revision and no newer
live Track binding; changed revisions continue through the existing hydration
and state-transition logging path. Full list reloads, order reconciliation and
revision-fenced commands remain unchanged.

The Rust coordinator advances task revisions for visible snapshot mutations,
including accepted events, retries, cancellation and restoration transitions.
The new regression checks object reuse for an unchanged revision and observes a
changed generation, revision and cancelled state after an external native
mutation.

# Validation and performance evidence

- `flutter test --no-pub --concurrency=1 test/download_ledger_performance_test.dart test/download_manager_service_test.dart --reporter expanded`: all 19 tests passed, including the optional 1,000/4,000-task benchmark and batch retry races.
- `flutter test --no-pub --concurrency=1 test/download_manager_page_test.dart --reporter expanded`: all 14 tests passed.
- Targeted `flutter analyze --no-pub --no-fatal-infos`: passed. The file reports 14 existing infos; no new diagnostics were reported. The default analyzer invocation exits nonzero because infos are fatal by default.
- Dart format and `git diff --check`: passed.

Warmed host reload medians before/after:

| Tasks | Before | After |
| --- | ---: | ---: |
| 1,000 | 47,823 us | 45,478 us |
| 4,000 | 236,771 us | 192,934 us |

The observed reductions were about 4.9% and 18.5%, respectively. These are
host timings of native list transport and Dart hydration, not device latency,
frame rate, storage throughput or power measurements. External Claude review
was not run under the user's machine-wide preference.
