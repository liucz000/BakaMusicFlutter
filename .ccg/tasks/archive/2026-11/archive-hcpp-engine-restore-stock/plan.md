# Plan

1. Inventory the existing integration diff, WSL engine checkouts, Windows
   artifacts and temporary diagnostics. Record exact sizes and disk locations.
2. Save and verify an archive containing the completed engine artifacts,
   original patch/lock/build scripts, integration diff and evidence index.
3. Delegate restoration of the official release integration to a worker with
   exclusive file ownership; retain the archived experiment outside release CI.
4. Validate the source policy and release-script regressions locally. Build a
   fresh official arm64 APK and assert packaged HCPP-off metadata, ABI and engine
   provenance; preserve the APK before cleaning its build intermediates.
5. Remove only verified experiment-specific rebuildable paths after archive
   verification; reclaim WSL host storage if supported without risking other data.
6. Record achieved storage recovery and limits, close the superseded experiment,
   review all changes, archive task records and commit only finished work.
