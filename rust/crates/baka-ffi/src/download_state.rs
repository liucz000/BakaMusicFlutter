//! Native download lifecycle rules shared by foreground and future iOS
//! background transfer adapters.
//!
//! The state machine is deliberately side-effect free. URLSession/Flutter
//! adapters provide events and persist the returned snapshot; this module
//! decides whether an event belongs to the current task generation.

use serde::{Deserialize, Serialize};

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
    if matches!(event, Event::Retry) {
        if !current.phase.is_terminal() {
            return rejected(current, "retry_requires_terminal");
        }
        current.phase = Phase::Queued;
        current.generation = current.generation.saturating_add(1);
        current.error = None;
        return accepted(current);
    }

    if event_generation != current.generation {
        return rejected(current, "stale_generation");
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
        let result = transition(snapshot, Event::Retry, 999);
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
}
