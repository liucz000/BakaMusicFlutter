# Plan
1. Inspect pre-V2 panel and detection against current converter and import pipeline.
2. Parallel ownership: UI worker restores panel and widget regression tests; lead restores shared content detection, import conversion and bridge regression tests.
3. Validate native conversion and Flutter import, bindings, update and UI regressions. Local code review; external Claude calls explicitly disabled.
4. Stage only task changes, archive task, inspect staged diff and commit coherent fix.
