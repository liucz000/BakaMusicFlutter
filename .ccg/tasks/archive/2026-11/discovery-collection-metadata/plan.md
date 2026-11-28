# Plan

1. Root owns shared discovery cards, home preview sizing, browse three-column layout and automatic guarded cursor pagination, localization and task record.
2. Worker owns new metadata unit/widget regression file only. No recursive delegation.
3. Root updates existing native discovery integration tests for scroll pagination, tests real metadata through the provider bridge, verifies light/dark screenshots and runs relevant regression suites.
4. Local review (Claude disabled), archive task and atomic commit. No plugin source edits, no navigation/theme behavior changes.
