# Diagnostic review

Independent local agents audited each repository against its own V1 baseline.
No external Claude calls, plugin edits, commits in either plugin repository or
server changes occurred. Root separately inventoried all seven URL-path sets
per family, inspected dispatch/rendering, compared NetEase charts and used git
history to locate the introduction of internal QQ/KG removals.

## Findings

- Internal KG 22 SSO catalog plus three bootstrap endpoints and signing remain
  equivalent. Anonymous session reuse changed to invocation-local initialization.
- Internal KG inline command import loses a formerly working complete-list
  branch and active lite enrichment. Same fixture old=1 song, current=identity
  unavailable. Introduced initial V2 rewrite 2301365.
- Internal QQ playlist upstream changed from own GET cp.fcg to POST musicu.fcg.
  Own-original metadata mapping is also lost; deterministic old/current fixture
  proves creator, visit count, creation time and cover normalization regression.
- Empty QQ page before declared total is a provider-boundary inconsistency,
  not evidence that the actual client commits incomplete data.
- Public QQ/KG retain own legacy protocols/branches; no internal SSO in either
  public version. Other public providers show no wholesale internal replacement.
- NetEase chart categories collapse to one group in each family independently.

## Validation

- Internal 40 existing Node tests passed; supplementary read-only VM fixtures
  expose KG inline-list and QQ metadata/pagination gaps their current tests miss.
- Public 102 focused tests: 92 passed, 10 optional sibling-fixture skips, zero
  failures. Actual native distributed load/HTTP pagination ran successfully.
- Public native importer enumerated exactly 250 tracks with one fixture fetch.
  Initial loopback request failed through inherited proxy; process-only bypass
  rerun passed. This is not a plugin parity defect.
- Root endpoint_inventory.py completed for seven providers in each family.

## Limits

No live production-template readback, upstream account validation or device
playback. Current server loads configured shared resources, so source audit alone
does not establish live deployed bytes. URL path equality is not full semantic
equivalence. This task delivers diagnosis and repair boundaries only.
