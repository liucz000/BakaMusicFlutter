# Kuwo import recovery plan

1. Public worker owns baka-plugins KW V1/V2 plus tests/docs/task and release. Internal worker owns LyraMesh KW[T] implementation/tests/goldens. Root owns native import audit/integration/docs and internal publication. No shared provider source replacements.
2. Reproduce actual supplied authenticated nplserver links locally with full source query; private inputs stay ignored. Synthetic fixtures only in Git. Compare total, source page width, identity/order, errors and old fallback behavior.
3. Distinguish source pagination/cap/missing authorization from native uniqueness/completeness checks. Preserve full link authentication context across resolve/members/cursors; never forward it to another origin. Do not weaken incomplete-snapshot protection to accept a truncated collection.
4. Implement verified minimal fixes and regressions: exact auth query preservation, multipage/fullimport, partial failures, repeated/capped pages, real source totals and duplicate semantics as applicable.
5. Run each repository appropriate full suite and actual native import/HTTP evidence; local independent review only, external Claude forbidden.
6. Commit/push/deploy each provider independently under persistent user authorization, no backend release unless required. Internal template API uses backup+If-Match+exact readback and native downloaded-artifact validation.
7. Report per-source/per-link verified counts, remaining upstream availability limits, versions/commits and deployment. Archive all tasks without credentials.
