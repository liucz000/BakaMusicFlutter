# Plan
1. Lead: create lib/widgets/baka_pull_to_refresh.dart and focused gesture/lifecycle tests; migrate home while preserving its loading state and shell inset.
2. Local worker: migrate five local refresh wrappers and affected local tests/helper; preserve original scan callbacks and insets.
3. Keep discovery browse and comments unchanged per user clarification; their existing MD3 refresh is intentional.
4. Lead: review all diffs, run focused Flutter tests and analyzer, archive task and commit only task files and owned changes.

Shared contract: BakaPullToRefresh({key, required Future<void> Function() onRefresh, required Widget child, EdgeInsets contentPadding = EdgeInsets.zero, bool isRefreshing = false}). Tracks pending callback internally; combines with external busy state, common translated labels, MiuixPullToRefresh only. Consumers pass existing content insets to position feedback below shell headers.
