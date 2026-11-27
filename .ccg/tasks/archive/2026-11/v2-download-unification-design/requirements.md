# Requirements

Design first under the canonical V2-only plugin architecture. Unify entity ownership, download job identity, retry attempts, Rust admission, scheduling, persistence, recovery and file provenance to resolve the reported invalid-generation/download failure storm P0. Diagnose from actual current source; do not claim the historical log proves which field was invalid or that batch failures prove a same-task infinite loop.

Prioritize native Rust domain logic. Preserve independently updated provider algorithms and exact resolver binding, typed raw IDs, user records/files, workspace revocation and cancellation. Include audio/MV/lyrics/conversion/native iOS execution boundaries and migration. Define implementation slices and concrete release gates. This task changes design/docs only; no runtime changes, deployment, push or device-proof claims. External Claude analysis/review is prohibited.
