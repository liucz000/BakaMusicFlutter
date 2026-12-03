# Scope

Review the latest eight commits, prioritizing the shared local catalog introduced
in 3756ad4a and adjusted in 4f2b4609. Their category sliver remaps each retained
child with a linear scan, repeats query filtering on unrelated rebuilds, and
rescans caption metadata during layout. Other recent changes cover lyric export,
quality restoration, bounded concurrent plugin updates and shared refresh.

Concrete local P0 journey: browsing a large original-file library, searching
categories and switching presentation must preserve card identity/artwork and
remain responsive. This work improves that existing journey; it does not close
the P0 device acceptance matrix or start additional product features.

Cache only the current page presentation snapshot, keyed by immutable catalog
list identity, normalized query, category kind and active application language.
Replace repeated child scans with a scoped identity map. Preserve existing
matching, source separation, ordering, caption space and lazy artwork loading.
Keep all native catalog/business operations unchanged.

Compare the original filter/remap algorithm with the candidate at 1k/10k/50k
categories. Report cache construction separately from unchanged rebuilds, and
keep CPU timings distinct from widget rendering and Android device evidence.
Run focused unit/widget checks, static analysis and local diff review. External
Claude calls are disabled by the user's machine-wide override.
