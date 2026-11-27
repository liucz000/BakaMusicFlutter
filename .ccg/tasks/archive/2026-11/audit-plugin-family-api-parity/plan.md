# Plan
- Identify independent legacy baselines and current served V2 entrypoints in LyraMesh and baka-plugins.
- Compare internal KG SSO family and QQ playlist import endpoints, request shape, auth and pagination against LyraMesh own pre-V2 sources.
- Independently check public providers against their own V1 baseline and inspect cross-family contamination.
- Reproduce discrepancies through relevant existing tests/fixtures without publishing or modifying plugin behavior.
- Record concrete paths/history evidence and missing behavior; commit diagnostic documentation and archive task.
- No external Claude; no server changes or deployment in this diagnostic task.
