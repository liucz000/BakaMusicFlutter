//! Native roots for platform download runners. No source URL or file ownership.
use baka_core::workspace::{CurrentDownload, Permit};
use baka_plugin_host::workspace_transport::{WorkspaceRequestGuard, WorkspaceTransport};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::{HashMap, HashSet};

#[derive(Default)]
pub struct Owner {
    next: u64,
    tasks: HashMap<String, WorkspaceRequestGuard>,
    transfer_claimed: HashSet<String>,
    snapshots: HashMap<String, std::sync::Arc<crate::download_source::Snapshot>>,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Envelope {
    version: u8,
    command: Command,
}
#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "camelCase", deny_unknown_fields)]
enum Command {
    Start {
        #[serde(rename = "taskId")]
        task_id: String,
        generation: String,
        permit: Permit,
    },
    Check {
        lease: String,
    },
    Release {
        lease: String,
    },
}
impl Owner {
    pub fn guard(&self, lease: &str) -> Result<WorkspaceRequestGuard, String> {
        let guard = self
            .tasks
            .get(lease)
            .ok_or("workspace_download_task_expired")?;
        if !guard.is_current() {
            return Err("workspace_download_task_expired".into());
        }
        if let Some(snapshot) = self.snapshots.get(lease) {
            snapshot.check()?;
        }
        Ok(guard.clone())
    }

    pub(super) fn snapshots(&self) -> Vec<std::sync::Arc<crate::download_source::Snapshot>> {
        self.snapshots.values().cloned().collect()
    }
    pub(super) fn snapshot(
        &self,
        lease: &str,
    ) -> Option<std::sync::Arc<crate::download_source::Snapshot>> {
        self.snapshots.get(lease).cloned()
    }
    pub(super) fn freeze(
        &mut self,
        lease: &str,
        snapshot: std::sync::Arc<crate::download_source::Snapshot>,
    ) -> Result<(), String> {
        self.guard(lease)?;
        self.snapshots.entry(lease.to_owned()).or_insert(snapshot);
        Ok(())
    }
    pub fn claim_mv(&mut self, lease: &str) -> Result<WorkspaceRequestGuard, String> {
        self.claim_transfer(lease)
    }

    pub fn claim_transfer(&mut self, lease: &str) -> Result<WorkspaceRequestGuard, String> {
        let guard = self.guard(lease)?;
        if !self.transfer_claimed.insert(lease.to_owned()) {
            return Err("workspace_download_task_transfer_claimed".into());
        }
        Ok(guard)
    }

    pub fn command(&mut self, gate: &WorkspaceTransport, value: Value) -> Result<Value, String> {
        // Diagnose each identity field before deserializing the typed envelope.
        if value["command"]["op"] == "start" {
            let task_id = value["command"]["taskId"]
                .as_str()
                .ok_or("workspace_download_invalid_task_id")?;
            if !CurrentDownload::valid_task_id(task_id) {
                return Err("workspace_download_invalid_task_id".into());
            }
            let generation = value["command"]["generation"]
                .as_str()
                .ok_or("workspace_download_invalid_generation")?;
            let number = generation
                .parse::<u64>()
                .map_err(|_| "workspace_download_invalid_generation")?;
            if generation != number.to_string() {
                return Err("workspace_download_invalid_generation".into());
            }
        }
        let envelope: Envelope =
            serde_json::from_value(value).map_err(|_| "workspace_download_invalid_command")?;
        if envelope.version != 1 {
            return Err("workspace_download_unsupported_version".into());
        }
        match envelope.command {
            Command::Start {
                task_id,
                generation,
                permit,
            } => {
                if !CurrentDownload::valid_task_id(&task_id) {
                    return Err("workspace_download_invalid_task_id".into());
                }
                let number = generation
                    .parse::<u64>()
                    .map_err(|_| "workspace_download_invalid_generation")?;
                if generation != number.to_string() {
                    return Err("workspace_download_invalid_generation".into());
                }
                self.tasks.retain(|_, guard| guard.is_current());
                self.transfer_claimed
                    .retain(|lease| self.tasks.contains_key(lease));
                self.snapshots
                    .retain(|lease, _| self.tasks.contains_key(lease));
                if self.tasks.len() >= 128 {
                    return Err("workspace_download_owner_limit".into());
                }
                for guard in self.tasks.values() {
                    if guard.current_download()?.identity().0 == task_id {
                        return Err("workspace_download_task_active".into());
                    }
                }
                let next = self
                    .next
                    .checked_add(1)
                    .ok_or("workspace_download_owner_exhausted")?;
                let guard = gate
                    .admit_download_task(&permit, task_id.clone(), number)?
                    .guard();
                let scope = guard.cache_scope();
                let session = scope["session"]
                    .as_str()
                    .ok_or("workspace_download_owner_unmanaged")?;
                let lease = format!("{session}:{next}");
                self.next = next;
                self.tasks.insert(lease.clone(), guard);
                Ok(json!({"lease":lease,"taskId":task_id,"generation":generation}))
            }
            Command::Check { lease } => Ok(json!(self.guard(&lease).is_ok())),
            Command::Release { lease } => {
                self.transfer_claimed.remove(&lease);
                self.snapshots.remove(&lease);
                let Some(guard) = self.tasks.remove(&lease) else {
                    return Ok(json!(false));
                };
                guard.retire_download_task()?;
                Ok(json!(true))
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn online_gate() -> (WorkspaceTransport, Value) {
        let gate = WorkspaceTransport::default();
        gate.command(json!({"version":1,"command":{"op":"restore","preferences":null}}))
            .unwrap();
        for transition in [
            json!({"type":"unlock","confirmed":true}),
            json!({"type":"switch","mode":"online"}),
        ] {
            let revision = gate
                .command(json!({"version":1,"command":{"op":"snapshot"}}))
                .unwrap()["revision"]
                .clone();
            gate.command(json!({"version":1,"command":{"op":"commit","revision":revision,"transition":transition}})).unwrap();
        }
        let permit = gate
            .command(json!({"version":1,"command":{"op":"permit","capability":"download"}}))
            .unwrap();
        (gate, permit)
    }
    fn call(owner: &mut Owner, gate: &WorkspaceTransport, command: Value) -> Result<Value, String> {
        owner.command(gate, json!({"version":1,"command":command}))
    }
    #[test]
    fn owner_retains_root_checks_scope_and_releases_once() {
        let (gate, permit) = online_gate();
        let mut owner = Owner::default();
        let task = call(
            &mut owner,
            &gate,
            json!({"op":"start","taskId":"first","generation":"0","permit":permit}),
        )
        .unwrap();
        let lease = task["lease"].clone();
        assert_eq!(
            call(&mut owner, &gate, json!({"op":"check","lease":lease})).unwrap(),
            true
        );
        assert!(
            call(
                &mut owner,
                &gate,
                json!({"op":"start","taskId":"first","generation":"1","permit":permit})
            )
            .is_err()
        );
        let (foreign, _) = online_gate();
        let mut other = Owner::default();
        assert_eq!(
            call(&mut other, &foreign, json!({"op":"check","lease":lease})).unwrap(),
            false
        );
        assert_eq!(
            call(&mut owner, &gate, json!({"op":"release","lease":lease})).unwrap(),
            true
        );
        assert_eq!(
            call(&mut owner, &gate, json!({"op":"release","lease":lease})).unwrap(),
            false
        );
        assert_eq!(
            call(&mut owner, &gate, json!({"op":"check","lease":lease})).unwrap(),
            false
        );
    }
    #[test]
    fn fault_rejects_original_root_and_reentry_does_not_mint_old_task() {
        let (gate, permit) = online_gate();
        let mut owner = Owner::default();
        let task = call(
            &mut owner,
            &gate,
            json!({"op":"start","taskId":"first","generation":"1","permit":permit}),
        )
        .unwrap();
        gate.command(json!({"version":1,"command":{"op":"fault"}}))
            .unwrap();
        assert_eq!(
            call(
                &mut owner,
                &gate,
                json!({"op":"check","lease":task["lease"]})
            )
            .unwrap(),
            false
        );
        assert!(
            call(
                &mut owner,
                &gate,
                json!({"op":"start","taskId":"second","generation":"1","permit":permit})
            )
            .is_err()
        );
        assert_eq!(
            call(
                &mut owner,
                &gate,
                json!({"op":"release","lease":task["lease"]})
            )
            .unwrap(),
            false
        );
    }
    #[test]
    fn owner_limit_and_counter_exhaustion_do_not_allocate_extra_roots() {
        let (gate, permit) = online_gate();
        let mut owner = Owner::default();
        for index in 0..128 {
            call(&mut owner, &gate, json!({"op":"start","taskId":format!("task-{index}"),"generation":"0","permit":permit})).unwrap();
        }
        assert_eq!(
            call(
                &mut owner,
                &gate,
                json!({"op":"start","taskId":"extra","generation":"0","permit":permit})
            )
            .unwrap_err(),
            "workspace_download_owner_limit"
        );
        assert_eq!(owner.tasks.len(), 128);
        let lease = owner.tasks.keys().next().unwrap().clone();
        call(&mut owner, &gate, json!({"op":"release","lease":lease})).unwrap();
        owner.next = u64::MAX;
        assert_eq!(
            call(
                &mut owner,
                &gate,
                json!({"op":"start","taskId":"extra","generation":"0","permit":permit})
            )
            .unwrap_err(),
            "workspace_download_owner_exhausted"
        );
        assert_eq!(owner.tasks.len(), 127);
        assert!(owner.tasks.values().all(WorkspaceRequestGuard::is_current));
    }
    #[test]
    fn task_identity_and_generation_have_distinct_diagnostics() {
        let (gate, permit) = online_gate();
        let mut owner = Owner::default();
        for task_id in [
            json!(""),
            json!("  invalid"),
            json!(42),
            Value::Null,
            json!("x".repeat(129)),
        ] {
            assert_eq!(
                call(
                    &mut owner,
                    &gate,
                    json!({"op":"start","taskId":task_id,"generation":"1","permit":permit})
                )
                .unwrap_err(),
                "workspace_download_invalid_task_id"
            );
        }
        for generation in [
            json!(1),
            json!("01"),
            json!("-1"),
            json!("18446744073709551616"),
            Value::Null,
        ] {
            assert_eq!(
                call(
                    &mut owner,
                    &gate,
                    json!({"op":"start","taskId":"valid","generation":generation,"permit":permit})
                )
                .unwrap_err(),
                "workspace_download_invalid_generation"
            );
        }
        assert!(owner.tasks.is_empty());
    }
    #[test]
    fn malformed_generation_unknown_fields_and_missing_permits_reject_before_ownership() {
        let (gate, permit) = online_gate();
        let mut owner = Owner::default();
        for generation in [json!(0), json!("00"), json!("-1")] {
            assert!(
                call(
                    &mut owner,
                    &gate,
                    json!({"op":"start","taskId":"first","generation":generation,"permit":permit})
                )
                .is_err()
            );
        }
        for command in [
            json!({"op":"start","taskId":"first","generation":"0"}),
            json!({"op":"start","taskId":"first","generation":"0","permit":permit,"url":"http://unused.invalid"}),
        ] {
            assert!(call(&mut owner, &gate, command).is_err());
        }
        assert!(owner.tasks.is_empty());
    }
}
