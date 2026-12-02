# Assessment and local review

Recommend a shared Rust protocol client for plugins using the same wire protocol:
handshake, authenticated envelopes, session lifecycle, clock correction, bounded
recovery, cancellation and transport. Retain provider business mapping and
plugin-supplied wire metadata in plugins. Prefer an independently reusable crate
and capability-versioned SDK method; do not claim PC integration is implemented.
Scope sessions by runtime owner, origin, credential/config revision and account.
Do not automatically share credentials or sessions between plugins.

The current project spec favors plugin-owned provider protocols; implementing
this recommendation requires an explicit scoped exception for this shared
protocol. Native wire changes may require client releases. Configuration can
cover compatible endpoint/key/version changes, not arbitrary new algorithms.

Current code already executes new crypto primitives in Rust. Moving orchestration
should reduce bridge/hex copies and avoid virtualized JS protocol control flow,
but no phone benchmark establishes latency or power gains. Compare cold/warm
requests, concurrent renewal, protected JS and CPU-only versus network timing.

Validation: cargo test -p baka-plugin-host --test v2_crypto failed to compile
(E0618 at tests/v2_crypto.rs:75 and :79: local host shadows helper function).
This is existing unfinished work; no production or test source changed here.
External Claude calls were skipped per user instruction. No credentials read
from private configuration or included. Existing dirty files remain untouched.
