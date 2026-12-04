# Scope and plan
1. Service: persist configurable concurrency (1–5, default 2) with durable publication, apply to real dispatch; batch failed cleanup/retry via existing ownership/lifecycle operations. Retain downloaded files for record cleanup. Test persistence, invalid values, held download dispatch and mixed-state cleanup.
2. UI: existing wallpaper, transparent scaffold/header and shared cards; summary/configuration card, status filters, contextual task actions, top-right shared operation menu. Preserve lazy rows, errors and exports. Test light/dark wallpaper, narrow/landscape, filters/menu/config/error feedback.
3. Integrate localization for new copy using established catalog workflow. Run navigation guards and focused download suites. Local review only; external Claude forbidden.
4. Update private iOS status to distinguish host validation from device proof; archive task and make atomic commit with reviewed files only.

# Value and copy analysis
## Value clarity — ready
Listeners want to save music and recover interrupted downloads. Use “同时下载数”, “重试失败任务”, “清除失败记录”, and explicit file-preservation copy. Challenge: can someone predict whether a cleanup deletes their music? Explain that it only removes records.
## Value timeline — ready
Settings apply after save; higher limits admit queued work and lower limits allow existing writers to finish. Challenge: does the label promise immediate cancellation or faster speeds? Avoid speed claims and explain that running tasks continue.
## Value perception — implementation pending
State counts, filters, progress and action success/error feedback expose actual outcomes. Challenge: can the listener tell whether a save or retry really completed? Await durable operations before success feedback.
## Value discovery — ready
A visible configuration row exposes the current limit; the familiar overflow menu collects batch actions. Challenge: must users discover a hidden icon to resolve errors? Keep each failed task’s retry action and an explicit failed filter.

Design follows the established BakaMusic/Miuix listening UI and wallpaper surfaces, for existing listeners managing offline saves. No new visual system or marketing claims. No external case studies needed.
