# Requirements

- Batch downloads must apply the saved missing-quality policy independently for each track.
- Add a persisted default download quality in the existing download settings card; initialize each batch from it, independently of playback quality.
- Preserve explicit per-batch selections, existing queued task identity and cancellation/security boundaries.
- Keep fallback ordering and provider error classification in the existing native architecture; never retry arbitrary authentication/network errors as quality failures.
- Cover lower/higher/skip policies, durable preferences, batch reopening and actual enqueue/resolve outcomes.
- No external Claude calls. Validate locally, review, archive the task and commit only this coherent fix.
