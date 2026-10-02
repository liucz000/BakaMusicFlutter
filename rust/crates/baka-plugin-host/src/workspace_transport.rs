//! Engine-scoped policy and cancellation for native plugin transports.
//! Legacy callers remain compatible until the first valid workspace command.
use baka_core::workspace::{NetworkCapability, Permit, Workspace};
use futures_util::future::{AbortHandle, AbortRegistration, Abortable};
use serde_json::Value;
use std::{
    future::Future,
    sync::{Arc, Mutex, Weak},
};

#[derive(Default)]
struct State {
    policy: Workspace,
    managed: bool,
    active: Vec<Weak<Request>>,
}

struct Request {
    permit: Option<Permit>,
    capability: NetworkCapability,
    abort: AbortHandle,
}

impl State {
    fn current(&self, request: &Request) -> bool {
        match &request.permit {
            Some(permit) => self.managed && self.policy.permits(permit, request.capability),
            None => !self.managed,
        }
    }
}

#[derive(Clone, Default)]
pub struct WorkspaceTransport(Arc<Mutex<State>>);

/// One request chain's original epoch. Publication shares the policy lock so a
/// completed artifact cannot be published after a concurrent mode transition.
#[derive(Clone)]
pub struct WorkspaceRequestGuard {
    transport: WorkspaceTransport,
    request: Arc<Request>,
}

impl WorkspaceRequestGuard {
    /// Immutable original session/epoch for caches; never consult newer policy.
    pub fn cache_scope(&self) -> Value {
        serde_json::to_value(&self.request.permit).expect("permit is serializable")
    }

    /// A stream range/decoder read retains this request's original capability
    /// and epoch. It must never acquire a permit from the new active mode.
    pub fn admit_followup(&self) -> Result<WorkspaceRequest, String> {
        self.transport.admit_expected(
            self.request.capability,
            self.request.permit.as_ref(),
            true,
        )
    }

    pub fn is_current(&self) -> bool {
        self.transport
            .0
            .lock()
            .map(|state| state.current(&self.request))
            .unwrap_or(false)
    }

    /// The closure must not re-enter policy APIs while this lock is held.
    pub fn publish<T>(&self, publish: impl FnOnce() -> Result<T, String>) -> Result<T, String> {
        let state = self
            .transport
            .0
            .lock()
            .map_err(|_| "workspace_policy_poisoned")?;
        if !state.current(&self.request) {
            return Err("workspace_request_expired".into());
        }
        publish()
    }
}

/// Admission is synchronous: scheduling work must not recapture a newer epoch.
pub struct WorkspaceRequest {
    guard: WorkspaceRequestGuard,
    registration: AbortRegistration,
}

impl WorkspaceRequest {
    pub fn guard(&self) -> WorkspaceRequestGuard {
        self.guard.clone()
    }

    pub async fn run<T>(
        self,
        future: impl Future<Output = Result<T, String>>,
    ) -> Result<T, String> {
        let result = Abortable::new(future, self.registration)
            .await
            .map_err(|_| "workspace_request_cancelled".to_string())?;
        self.guard.publish(|| result)
    }
}

impl WorkspaceTransport {
    /// Command processing and invalidation share the same lock as admission.
    /// A malformed command does not opt a legacy engine into managed mode.
    pub fn command(&self, value: Value) -> Result<Value, String> {
        let mut state = self.0.lock().map_err(|_| "workspace_policy_poisoned")?;
        let result = state.policy.command(value)?;
        state.managed = true;
        state.active.retain(|request| request.strong_count() > 0);
        for request in state.active.iter().filter_map(Weak::upgrade) {
            if !state.current(&request) {
                request.abort.abort();
            }
        }
        Ok(result)
    }

    /// Used by redirect callbacks as well as the initial client boundary.
    pub fn allowed(&self) -> bool {
        self.0
            .lock()
            .map(|s| !s.managed || s.policy.network_allowed())
            .unwrap_or(false)
    }

    /// Reserve the original capability/epoch before scheduling a producer.
    pub fn admit(&self, capability: NetworkCapability) -> Result<WorkspaceRequest, String> {
        self.admit_expected(capability, None, false)
    }

    /// Platform callers pass their original opaque permit across the ABI. Never
    /// recapture a newer epoch when their worker eventually reaches admission.
    pub fn admit_permit(
        &self,
        capability: NetworkCapability,
        permit: &Permit,
    ) -> Result<WorkspaceRequest, String> {
        self.admit_expected(capability, Some(permit), false)
    }

    /// Managed platform workers must supply their original permit. Legacy
    /// engines may omit it, but a delayed worker cannot adopt a newer epoch.
    pub fn admit_platform(
        &self,
        capability: NetworkCapability,
        permit: Option<&Permit>,
    ) -> Result<WorkspaceRequest, String> {
        self.admit_expected(capability, permit, true)
    }

    fn admit_expected(
        &self,
        capability: NetworkCapability,
        expected: Option<&Permit>,
        platform: bool,
    ) -> Result<WorkspaceRequest, String> {
        let mut state = self.0.lock().map_err(|_| "workspace_policy_poisoned")?;
        if platform && state.managed && expected.is_none() {
            return Err("workspace_permit_required".into());
        }
        if let Some(expected) = expected {
            if !state.managed || !state.policy.permits(expected, capability) {
                return Err("workspace_request_expired".into());
            }
        }
        let permit = if state.managed {
            Some(state.policy.permit(capability)?)
        } else {
            None
        };
        let (abort, registration) = AbortHandle::new_pair();
        let request = Arc::new(Request {
            permit,
            capability,
            abort,
        });
        state.active.retain(|request| request.strong_count() > 0);
        state.active.push(Arc::downgrade(&request));
        Ok(WorkspaceRequest {
            guard: WorkspaceRequestGuard {
                transport: self.clone(),
                request,
            },
            registration,
        })
    }

    /// The future is never polled when admission fails. Dropping an aborted
    /// request drops its response/body too. Re-entry cannot revive old results.
    pub async fn run<T>(
        &self,
        capability: NetworkCapability,
        future: impl Future<Output = Result<T, String>>,
    ) -> Result<T, String> {
        self.admit(capability)?.run(future).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::sync::atomic::{AtomicBool, Ordering};

    fn command(gate: &WorkspaceTransport, command: Value) -> Value {
        gate.command(json!({"version":1,"command":command}))
            .unwrap()
    }

    fn transition(gate: &WorkspaceTransport, transition: Value) {
        let revision = command(gate, json!({"op":"snapshot"}))["revision"].clone();
        command(
            gate,
            json!({"op":"commit","revision":revision,"transition":transition}),
        );
    }

    fn online(gate: &WorkspaceTransport) {
        command(gate, json!({"op":"restore","preferences":null}));
        transition(gate, json!({"type":"unlock","confirmed":true}));
        transition(gate, json!({"type":"switch","mode":"online"}));
    }

    #[tokio::test]
    async fn fault_cancels_pending_requests_and_blocks_future_transport() {
        let gate = WorkspaceTransport::default();
        online(&gate);
        let request = gate.run(
            NetworkCapability::Plugin,
            std::future::pending::<Result<(), String>>(),
        );
        tokio::pin!(request);
        assert!(
            request
                .as_mut()
                .poll(&mut std::task::Context::from_waker(
                    futures_util::task::noop_waker_ref()
                ))
                .is_pending()
        );
        command(&gate, json!({"op":"fault"}));
        assert!(!gate.allowed());
        assert_eq!(request.await.unwrap_err(), "workspace_request_cancelled");
        assert!(
            gate.run(NetworkCapability::Plugin, async {
                panic!("transport polled after fault");
                #[allow(unreachable_code)]
                Ok(())
            })
            .await
            .is_err()
        );
        assert_eq!(command(&gate, json!({"op":"snapshot"}))["faulted"], true);
    }

    #[tokio::test]
    async fn unready_and_local_never_poll_transport() {
        let gate = WorkspaceTransport::default();
        command(&gate, json!({"op":"snapshot"}));
        let polled = AtomicBool::new(false);
        for restored in [false, true] {
            if restored {
                command(&gate, json!({"op":"restore","preferences":null}));
            }
            let result = gate
                .run(NetworkCapability::Plugin, async {
                    polled.store(true, Ordering::SeqCst);
                    Ok(())
                })
                .await;
            assert!(result.is_err());
            assert!(!polled.load(Ordering::SeqCst));
        }
    }

    #[tokio::test]
    async fn switch_cancels_pending_body_and_reentry_never_revives_it() {
        let gate = WorkspaceTransport::default();
        online(&gate);
        let request = gate.run(
            NetworkCapability::Plugin,
            std::future::pending::<Result<(), String>>(),
        );
        tokio::pin!(request);
        assert!(
            request
                .as_mut()
                .poll(&mut std::task::Context::from_waker(
                    futures_util::task::noop_waker_ref()
                ))
                .is_pending()
        );
        transition(&gate, json!({"type":"switch","mode":"local"}));
        transition(&gate, json!({"type":"switch","mode":"online"}));
        assert_eq!(request.await.unwrap_err(), "workspace_request_cancelled");
        assert_eq!(
            gate.run(NetworkCapability::Plugin, async { Ok(42) })
                .await
                .unwrap(),
            42
        );
    }

    #[tokio::test]
    async fn changed_policy_rejects_same_poll_completion() {
        let gate = WorkspaceTransport::default();
        online(&gate);
        let result = gate
            .run(NetworkCapability::Plugin, async {
                transition(&gate, json!({"type":"switch","mode":"local"}));
                transition(&gate, json!({"type":"switch","mode":"online"}));
                Ok("stale")
            })
            .await;
        assert!(result.is_err());
    }

    #[tokio::test]
    async fn prepare_and_startup_preference_do_not_cancel_requests() {
        let gate = WorkspaceTransport::default();
        online(&gate);
        let result = gate
            .run(NetworkCapability::Plugin, async {
                command(
                    &gate,
                    json!({"op":"prepare","transition":{"type":"switch","mode":"local"}}),
                );
                transition(&gate, json!({"type":"startup","mode":"rememberLast"}));
                Ok(42)
            })
            .await;
        assert_eq!(result.unwrap(), 42);
    }

    #[tokio::test]
    async fn activating_policy_cancels_legacy_requests_but_is_engine_scoped() {
        let gate = WorkspaceTransport::default();
        let other = WorkspaceTransport::default();
        assert!(gate.command(json!({"version":99})).is_err());
        assert!(gate.allowed());
        let request = gate.run(
            NetworkCapability::Plugin,
            std::future::pending::<Result<(), String>>(),
        );
        tokio::pin!(request);
        assert!(
            request
                .as_mut()
                .poll(&mut std::task::Context::from_waker(
                    futures_util::task::noop_waker_ref()
                ))
                .is_pending()
        );
        command(&gate, json!({"op":"snapshot"}));
        assert_eq!(request.await.unwrap_err(), "workspace_request_cancelled");
        assert!(other.allowed());
        assert_eq!(
            other
                .run(NetworkCapability::Plugin, async { Ok(42) })
                .await
                .unwrap(),
            42
        );
    }

    #[tokio::test]
    async fn synchronous_admission_cannot_recapture_a_new_epoch_before_first_poll() {
        let gate = WorkspaceTransport::default();
        online(&gate);
        let request = gate.admit(NetworkCapability::Download).unwrap();
        let guard = request.guard();
        transition(&gate, json!({"type":"switch","mode":"local"}));
        transition(&gate, json!({"type":"switch","mode":"online"}));
        assert!(!guard.is_current());
        let published = AtomicBool::new(false);
        assert_eq!(
            guard
                .publish(|| {
                    published.store(true, Ordering::SeqCst);
                    Ok(())
                })
                .unwrap_err(),
            "workspace_request_expired"
        );
        assert!(!published.load(Ordering::SeqCst));
        let polled = AtomicBool::new(false);
        assert_eq!(
            request
                .run(async {
                    polled.store(true, Ordering::SeqCst);
                    Ok(())
                })
                .await
                .unwrap_err(),
            "workspace_request_cancelled"
        );
        assert!(!polled.load(Ordering::SeqCst));
    }

    #[test]
    fn synchronous_publication_rejects_local_fault_and_relocked_epochs() {
        for transition_value in [
            json!({"type":"switch","mode":"local"}),
            json!({"type":"relock"}),
        ] {
            let gate = WorkspaceTransport::default();
            online(&gate);
            let request = gate.admit(NetworkCapability::Download).unwrap();
            let guard = request.guard();
            assert_eq!(guard.publish(|| Ok(42)).unwrap(), 42);
            transition(&gate, transition_value);
            assert!(guard.publish(|| Ok(42)).is_err());
        }
        let gate = WorkspaceTransport::default();
        online(&gate);
        let request = gate.admit(NetworkCapability::Download).unwrap();
        command(&gate, json!({"op":"fault"}));
        assert!(request.guard().publish(|| Ok(42)).is_err());
    }

    #[test]
    fn publication_and_mode_commit_share_one_lock() {
        let gate = WorkspaceTransport::default();
        online(&gate);
        let request = gate.admit(NetworkCapability::Download).unwrap();
        let guard = request.guard();
        let (started_tx, started_rx) = std::sync::mpsc::channel();
        let (release_tx, release_rx) = std::sync::mpsc::channel();
        let policy = gate.clone();
        let worker = std::thread::spawn(move || {
            release_rx
                .recv_timeout(std::time::Duration::from_secs(5))
                .unwrap();
            started_tx.send(()).unwrap();
            transition(&policy, json!({"type":"switch","mode":"local"}));
        });
        let artifact = guard
            .publish(|| {
                release_tx.send(()).unwrap();
                started_rx
                    .recv_timeout(std::time::Duration::from_secs(5))
                    .unwrap();
                // The competing transition cannot invalidate an in-progress publish.
                Ok("completed artifact")
            })
            .unwrap();
        worker.join().unwrap();
        assert_eq!(artifact, "completed artifact");
        assert!(!guard.is_current());
        assert!(guard.publish(|| Ok("late artifact")).is_err());
    }
}
