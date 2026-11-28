# Implementation plan

1. Add focused Dart tests for provider sorting, pagination reset, retired requests, reply avatars, content folding and user-facing failure text.
2. Add native contract tests for hot/latest validation and forwarding, nested reply identities and newline normalization with URL/path regressions.
3. Implement the native normalization and typed Dart sort mapping; add the smallest comment page changes following existing visual conventions.
4. Update only comment translations and regenerate the catalog.
5. Run focused Flutter/Rust tests, targeted analyzer and diff checks. Review the exact diff locally; external Claude is disabled by user instruction.
6. Archive this subtask and commit only its complete changes atomically. Parent owns plugin/build/device integration.
