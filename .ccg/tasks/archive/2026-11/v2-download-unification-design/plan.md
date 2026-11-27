# V2 unified download implementation plan

This task delivers the design only. Runtime implementation is a separate sequence; none of the gates below are marked passed by this document. External Claude calls are disabled. Parallel source analysis and document review use two local read-only agents.

## S1 — Native identity and explicit admission (first P0 behavior slice)

Ownership: baka-core new download identity/error types; baka-ffi workspace_download_tasks and download coordinator entry; Dart DownloadTask wire codec and enqueue/retry/cancel commands; shared JSON vectors. No transport rewrite.

Deliver independent Rust-generated job IDs, typed EntityRef indexing, one canonical string generation codec, explicit invalid_task_id versus invalid_generation diagnostics, native committed admission before UI running state. Audio and MV share job lifecycle. A narrow adapter may invoke existing workers, but only Rust allocates generations and accepts transitions. Stop all new starts if durable admission fails. Update iOS descriptions/decoders atomically before emitting new values there; supported managed downloads retain foreground execution.

Gate: long IDs and scalar typing pass native/adapter vectors; cancel-retry and remove-enqueue cannot accept old events; invalid fields never invoke provider/network; existing ownership/workspace tests retained. This slice may unblock normal valid downloads but does not close the entire P0.

## S2 — Durable jobs, migration and startup barrier

Ownership: baka-ffi download_store/coordinator; Dart restore/ios storage projection; existing rooted download_paths; iOS adapter protocol/reconciliation; docs/IOS_STATUS.md and IOS_WORK_PLAN.md updated with evidence.

Versioned native SQLite ledger with atomic commands/events/outbox. Back up old preferences/ledger, isolate invalid rows, persist one-to-one legacy job/location mapping, preserve completed and partial files. Await platform/file reconciliation before new work. Never auto-requeue terminal or unknown-owner records. Keep original files/paths; no name inference. Implement idempotent restart and publication receipt recovery.

Gate: failed migration/commit/crash injection cannot delete records/start unrecorded workers; iOS container roots and unresolved mappings survive; old callbacks do not resurrect state. Apple host/device evidence is separate. Unsupported old native jobs can be safely cancelled/quarantined instead of being resumed blindly.

## S3 — Native scheduling, dependency snapshots and bounded retries

Ownership: core reducer/policy; FFI coordinator + plugin registry snapshot/source dispatch; V2 error extraction and publication types/docs; primary/pilot provider error declarations; Dart scheduling removal and projection.

Freeze provider/resolver/package/settings/account revisions in admission. Explicit dependency blocks and source/target scoped errors. Only quality_unavailable advances quality candidates. Persist the shared two-retry budget/timers (signature refresh and integrity restart consume it, with individual subcaps), retain the finite independent quality cursor, and cap all network suboperations. Move concurrency slots, status transitions and retry scheduling to Rust; remove the second Dart authority. Keep permit/task-root revocation and one transfer claim per authorized operation. Classify transport errors before integrity handling so transient failure preserves verified bytes.

Gate: 100/6000 shared-root failures do not produce N×Q requests; other providers progress; plugin/binding/account updates cannot mix snapshots; no busy loop and no budget reset across restart. Tests assert exact calls/events rather than absence of a crash.

## S4 — Artifact provenance and recoverable publication

Ownership: native artifact/resume manifest, audio integrity/HTTP, MV streams, postprocess/checkpoints; Dart/Swift staging path consumers and local download-presence lookup.

Native artifact ID and rooted location per writer; controlled transfer subleases. Resume with strong validators/If-Range or verified immutable content proof; otherwise restart into a new artifact. Handle 200/206/416 without mixed content. Publish via durable intent, no-clobber file operation and receipt; recovery reconciles DB/file gap. Keep source bytes if optional postprocess fails. Retire generation+1 state-update exceptions and 31-bit ownership hashes.

Gate: same-quality/same-length/different-content, URL refresh, missing validator, cancel/delete/write race, crash after rename/conversion and retry all preserve correct contents without overwrite or duplicate publication.

## S5 — Cross-platform release gate and cleanup

Run appropriate Rust native suites plus Dart download/workspace/quality/MV/postprocess/migration and large-batch suites. Build arm64-only Android release APK; run real Android batch/offline/cancel/resume/restart/path tests. Validate supported Swift protocol and reconciliation on Apple runner, and record physical device limits. Do not enable managed URLSession background as part of this P0; full durable background inbox and authorization product enablement are a separately gated continuation unless required to retire an existing supported worker safely.

Remove old queue/state/codec code after all supported producers/consumers switch together; retain only the explicit versioned user-data migration. Update SPEC.md status, source/provider authoring docs and iOS status with actual results. Atomic commits per verified coherent slice, no push/deploy by implication.

## Ordering and review

S1 -> S2 -> S3 -> S4 -> S5. S1 foundations remain non-default until the durable admission and recovery work of S2 is connected; commit boundaries are not permission to release a half-upgrade. API/codec changes ship with all affected adapters together. Parallel implementation only after assigning disjoint file ownership from the final plan; shared coordinator files have one writer. Review identity/recovery and scheduling/integrity independently after each applicable slice. No external Claude calls.

No completion percentages from commit/test counts. P0 identity/admission, storm prevention and content/recovery gates are tracked independently. Optional product features cannot silently expand this P0.
