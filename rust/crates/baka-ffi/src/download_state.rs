//! Native download lifecycle rules shared by foreground and future iOS
//! background transfer adapters.
//!
//! The state machine is deliberately side-effect free. URLSession/Flutter
//! adapters provide events and persist the returned snapshot; this module
//! decides whether an event belongs to the current task generation.

use baka_core::download::Sequence;
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::ffi::c_char;

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub(crate) enum Phase {
    Queued,
    Resolving,
    Transferring,
    WaitingForForeground,
    Postprocessing,
    Completed,
    Failed,
    Cancelled,
}

impl Phase {
    pub(crate) fn is_terminal(self) -> bool {
        matches!(self, Self::Completed | Self::Failed | Self::Cancelled)
    }
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub(crate) struct Snapshot {
    pub phase: Phase,
    pub generation: u64,
    pub error: Option<String>,
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub(crate) enum Event {
    StartResolve,
    TransferStarted,
    NeedsForeground,
    ForegroundResumed,
    TransferFinished,
    PostprocessFinished,
    Failed(String),
    Cancelled,
    Retry,
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub(crate) struct Outcome {
    pub snapshot: Snapshot,
    pub accepted: bool,
    pub reason: Option<&'static str>,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct TransitionRequest {
    phase: Phase,
    generation: Sequence,
    event: String,
    #[serde(default, alias = "eventGeneration")]
    event_generation: Option<Sequence>,
    #[serde(default)]
    error: Option<String>,
}

fn parse_event(name: &str, error: Option<String>) -> Result<Event, String> {
    match name {
        "start_resolve" => Ok(Event::StartResolve),
        "transfer_started" => Ok(Event::TransferStarted),
        "needs_foreground" => Ok(Event::NeedsForeground),
        "foreground_resumed" => Ok(Event::ForegroundResumed),
        "transfer_finished" => Ok(Event::TransferFinished),
        "postprocess_finished" => Ok(Event::PostprocessFinished),
        "failed" => Ok(Event::Failed(
            error.unwrap_or_else(|| "download_failed".to_string()),
        )),
        "cancelled" => Ok(Event::Cancelled),
        "retry" => Ok(Event::Retry),
        other => Err(format!("unknown download state event: {other}")),
    }
}

fn response_json(outcome: Outcome) -> serde_json::Value {
    json!({
        "phase": outcome.snapshot.phase,
        "generation": outcome.snapshot.generation.to_string(),
        "error": outcome.snapshot.error,
        "accepted": outcome.accepted,
        "reason": outcome.reason,
    })
}

/// Apply one download lifecycle event through the stable JSON C ABI.
///
/// The input and output are UTF-8 JSON strings. Returned memory belongs to the
/// caller and must be released with `baka_string_free`; failures return null
/// and set the calling thread's `baka_last_error` value.
///
/// # Safety
/// `input` must be a valid NUL-terminated UTF-8 string, or null to report an
/// error through `baka_last_error`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_download_state_transition(input: *const c_char) -> *mut c_char {
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| unsafe {
        let text = crate::read_str(input, "input")?;
        let request: TransitionRequest = serde_json::from_str(&text)
            .map_err(|error| format!("invalid state request: {error}"))?;
        let event = parse_event(&request.event, request.error)?;
        if request.event_generation.is_none()
            && !matches!(
                request.event.as_str(),
                "start_resolve" | "retry" | "needs_foreground" | "foreground_resumed" | "cancelled"
            )
        {
            return Err("invalid state request: missing eventGeneration".into());
        }
        let event_generation = request.event_generation.unwrap_or(request.generation).get();
        let outcome = transition(
            Snapshot {
                phase: request.phase,
                generation: request.generation.get(),
                error: None,
            },
            event,
            event_generation,
        );
        let response =
            serde_json::to_string(&response_json(outcome)).map_err(|error| error.to_string())?;
        crate::to_c_string(response)
    })) {
        Ok(Ok(result)) => result,
        Ok(Err(error)) => {
            crate::set_last_error(error);
            std::ptr::null_mut()
        }
        Err(panic) => {
            crate::set_last_error(format!("download state panic: {panic:?}"));
            std::ptr::null_mut()
        }
    }
}

fn accepted(snapshot: Snapshot) -> Outcome {
    Outcome {
        snapshot,
        accepted: true,
        reason: None,
    }
}

fn rejected(snapshot: Snapshot, reason: &'static str) -> Outcome {
    Outcome {
        snapshot,
        accepted: false,
        reason: Some(reason),
    }
}

/// Apply one event. Events from a previous task generation are retained as a
/// no-op so duplicate URLSession callbacks cannot overwrite current state.
pub(crate) fn transition(mut current: Snapshot, event: Event, event_generation: u64) -> Outcome {
    if event_generation != current.generation {
        return rejected(current, "stale_generation");
    }
    if matches!(event, Event::Retry) {
        if !matches!(current.phase, Phase::Failed | Phase::Cancelled) {
            return rejected(current, "retry_requires_terminal");
        }
        let Some(next_generation) = current.generation.checked_add(1) else {
            return rejected(current, "counter_exhausted");
        };
        current.phase = Phase::Queued;
        current.generation = next_generation;
        current.error = None;
        return accepted(current);
    }

    if matches!(event, Event::Cancelled) {
        if current.phase.is_terminal() {
            return rejected(current, "terminal_state");
        }
        current.phase = Phase::Cancelled;
        current.error = None;
        return accepted(current);
    }

    if current.phase.is_terminal() {
        return rejected(current, "terminal_state");
    }

    let next = match (&current.phase, event) {
        (Phase::Queued, Event::StartResolve) => Phase::Resolving,
        (Phase::Resolving, Event::TransferStarted) => Phase::Transferring,
        (Phase::Resolving | Phase::Transferring, Event::NeedsForeground) => {
            Phase::WaitingForForeground
        }
        (Phase::WaitingForForeground, Event::ForegroundResumed) => Phase::Transferring,
        (Phase::Transferring, Event::TransferFinished) => Phase::Postprocessing,
        (Phase::Postprocessing, Event::PostprocessFinished) => Phase::Completed,
        (_, Event::Failed(message)) => {
            current.error = Some(message);
            Phase::Failed
        }
        _ => return rejected(current, "invalid_transition"),
    };
    current.phase = next;
    if next != Phase::Failed {
        current.error = None;
    }
    accepted(current)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn state(phase: Phase, generation: u64) -> Snapshot {
        Snapshot {
            phase,
            generation,
            error: None,
        }
    }

    fn apply(current: Snapshot, event: Event) -> Snapshot {
        let generation = current.generation;
        let result = transition(current, event, generation);
        assert!(result.accepted, "rejected: {:?}", result.reason);
        result.snapshot
    }

    #[test]
    fn retry_counter_exhaustion_and_completed_retry_are_rejected() {
        let original = state(Phase::Failed, u64::MAX);
        let outcome = transition(original.clone(), Event::Retry, u64::MAX);
        assert_eq!(outcome.snapshot, original);
        assert_eq!(outcome.reason, Some("counter_exhausted"));
        assert!(!transition(state(Phase::Completed, 1), Event::Retry, 1).accepted);
        assert!(!transition(state(Phase::Failed, 2), Event::Retry, 1).accepted);
    }

    #[test]
    fn ffi_sequence_codec_is_strict_and_worker_events_require_generation() {
        for input in [
            r#"{"phase":"queued","generation":1,"event":"start_resolve"}"#,
            r#"{"phase":"queued","generation":"01","event":"start_resolve"}"#,
            r#"{"phase":"queued","generation":"18446744073709551616","event":"start_resolve"}"#,
            r#"{"phase":"transferring","generation":"1","event":"transfer_finished"}"#,
        ] {
            let input = std::ffi::CString::new(input).unwrap();
            assert!(unsafe { baka_download_state_transition(input.as_ptr()) }.is_null());
        }
        let value = ffi_json(
            r#"{"phase":"queued","generation":"18446744073709551615","event":"start_resolve"}"#,
        );
        assert_eq!(value["generation"], "18446744073709551615");
    }

    #[test]
    fn direct_background_eligible_task_reaches_completion() {
        let snapshot = state(Phase::Queued, 0);
        let snapshot = apply(snapshot, Event::StartResolve);
        let snapshot = apply(snapshot, Event::TransferStarted);
        let snapshot = apply(snapshot, Event::TransferFinished);
        let snapshot = apply(snapshot, Event::PostprocessFinished);
        assert_eq!(snapshot.phase, Phase::Completed);
    }

    #[test]
    fn foreground_wait_can_resume_transfer() {
        let snapshot = apply(state(Phase::Queued, 0), Event::StartResolve);
        let snapshot = apply(snapshot, Event::NeedsForeground);
        let snapshot = apply(snapshot, Event::ForegroundResumed);
        assert_eq!(snapshot.phase, Phase::Transferring);
    }

    #[test]
    fn stale_callbacks_are_noops_and_do_not_change_generation() {
        let snapshot = apply(state(Phase::Queued, 3), Event::StartResolve);
        let result = transition(snapshot.clone(), Event::TransferStarted, 2);
        assert!(!result.accepted);
        assert_eq!(result.reason, Some("stale_generation"));
        assert_eq!(result.snapshot, snapshot);
    }

    #[test]
    fn retry_advances_generation_and_clears_error() {
        let mut snapshot = state(Phase::Failed, 7);
        snapshot.error = Some("network".into());
        let result = transition(snapshot, Event::Retry, 7);
        assert!(result.accepted);
        assert_eq!(result.snapshot.phase, Phase::Queued);
        assert_eq!(result.snapshot.generation, 8);
        assert_eq!(result.snapshot.error, None);
    }

    #[test]
    fn failure_records_reason_and_blocks_late_progress() {
        let snapshot = apply(state(Phase::Queued, 2), Event::StartResolve);
        let result = transition(snapshot, Event::Failed("HTTP 503".into()), 2);
        assert!(result.accepted);
        assert_eq!(result.snapshot.phase, Phase::Failed);
        assert_eq!(result.snapshot.error.as_deref(), Some("HTTP 503"));
        let late = transition(result.snapshot.clone(), Event::TransferStarted, 2);
        assert!(!late.accepted);
        assert_eq!(late.reason, Some("terminal_state"));
    }

    #[test]
    fn invalid_order_and_retry_of_active_task_are_rejected() {
        let active = state(Phase::Transferring, 0);
        let result = transition(active.clone(), Event::PostprocessFinished, 0);
        assert!(!result.accepted);
        assert_eq!(result.reason, Some("invalid_transition"));
        let result = transition(active, Event::Retry, 0);
        assert!(!result.accepted);
        assert_eq!(result.reason, Some("retry_requires_terminal"));
    }

    #[test]
    fn cancellation_is_terminal_and_late_completion_is_rejected() {
        let snapshot = state(Phase::Transferring, 4);
        let cancelled = apply(snapshot, Event::Cancelled);
        assert_eq!(cancelled.phase, Phase::Cancelled);
        let result = transition(cancelled.clone(), Event::TransferFinished, 4);
        assert!(!result.accepted);
        assert_eq!(result.snapshot, cancelled);
    }

    fn ffi_json(input: &str) -> serde_json::Value {
        let input = std::ffi::CString::new(input).unwrap();
        let output = unsafe { baka_download_state_transition(input.as_ptr()) };
        assert!(!output.is_null());
        let value = unsafe { std::ffi::CStr::from_ptr(output) }
            .to_str()
            .unwrap()
            .to_owned();
        unsafe { crate::baka_string_free(output) };
        serde_json::from_str(&value).unwrap()
    }

    #[test]
    fn ffi_json_returns_snapshot_and_acceptance() {
        let value = ffi_json(r#"{"phase":"queued","generation":"2","event":"start_resolve"}"#);
        assert_eq!(value["phase"], "resolving");
        assert_eq!(value["generation"], "2");
        assert_eq!(value["accepted"], true);
        assert!(value["reason"].is_null());
    }

    #[test]
    fn ffi_json_rejects_stale_generation_without_mutation() {
        let value = ffi_json(
            r#"{"phase":"resolving","generation":"4","event":"transfer_started","eventGeneration":"3"}"#,
        );
        assert_eq!(value["phase"], "resolving");
        assert_eq!(value["generation"], "4");
        assert_eq!(value["accepted"], false);
        assert_eq!(value["reason"], "stale_generation");
    }

    #[test]
    fn ffi_json_validates_unknown_event_and_fields() {
        let unknown =
            std::ffi::CString::new(r#"{"phase":"queued","generation":"0","event":"mystery"}"#)
                .unwrap();
        let output = unsafe { baka_download_state_transition(unknown.as_ptr()) };
        assert!(output.is_null());
        let error = crate::baka_last_error();
        let message = unsafe { std::ffi::CStr::from_ptr(error) }
            .to_str()
            .unwrap()
            .to_owned();
        unsafe { crate::baka_string_free(error) };
        assert!(message.contains("unknown download state event"));

        let fields = std::ffi::CString::new(
            r#"{"phase":"queued","generation":"0","event":"start_resolve","extra":true}"#,
        )
        .unwrap();
        let output = unsafe { baka_download_state_transition(fields.as_ptr()) };
        assert!(output.is_null());
        let error = crate::baka_last_error();
        let message = unsafe { std::ffi::CStr::from_ptr(error) }
            .to_str()
            .unwrap()
            .to_owned();
        unsafe { crate::baka_string_free(error) };
        assert!(message.contains("unknown field"));
    }
}
