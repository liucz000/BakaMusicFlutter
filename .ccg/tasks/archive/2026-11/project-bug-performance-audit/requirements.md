# Cross-project bug and performance audit

Continue the user-requested project review after the V2 persistence cutover. Inspect real entry points across backup/restore, library/history/statistics, playback/queue, downloads, plugin lifecycle, UI state and native boundaries. Reproduce concrete defects before changing behavior. Preserve typed identity, original-file local playback and opaque provider metadata.

Fix confirmed issues in coherent changes with regression coverage. Measure meaningful performance candidates against equivalent behavior. Record unverified candidates and device-only acceptance separately; source inspection and host tests do not establish device performance or whole-project completeness.

External Claude calls are forbidden. Use local parallel agents already assigned to migration, then independent cross-reviews with non-overlapping ownership. Do not overlap Flutter test processes or replace the host DLL while it is in use.
