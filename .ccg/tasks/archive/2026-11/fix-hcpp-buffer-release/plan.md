# Implementation plan

Historical experiment plan, closed as superseded on 2026-11-29. Unfinished
packaging/device gates are preserved as limitations in review.md.

1. Keep shared Flutter stable 3.50.1. Patch the pinned engine SurfaceTransaction and AHB swapchain to dynamically select API36 per-buffer releases with exactly one recycling owner; preserve the legacy API on older devices.
2. Gate HCPP by actual device SDK before any engine is initialized. Fail closed without the patched engine. Maintain SurfaceView and Vulkan capability fallback.
3. Version the engine patch and integrate reproducible local/CI engine builds with engine provenance checks. Never claim a stock engine contains this patch.
4. Exercise policy boundaries and callback/fence ownership, build arm64 release, verify engine packaging, and run device lifecycle/playback checks.
5. Locally review, record limitations and evidence, archive the task and commit coherent finished work. External Claude is unavailable by instruction.
