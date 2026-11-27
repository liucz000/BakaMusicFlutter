//! Workspace generation for loaded and still-initializing plugin contexts.
use baka_plugin_host::{PluginHost, workspace_transport::WorkspaceRequestGuard};
use std::sync::{Arc, Mutex, Weak};

struct State {
    generation: u64,
    active: bool,
    guard: Option<WorkspaceRequestGuard>,
    hosts: Vec<Weak<PluginHost>>,
}

pub(super) struct Owner(Mutex<State>);
impl Default for Owner {
    fn default() -> Self {
        Self(Mutex::new(State {
            generation: 0,
            active: true,
            guard: None,
            hosts: Vec::new(),
        }))
    }
}

#[derive(Clone)]
pub(super) struct Lease {
    owner: Arc<Owner>,
    generation: u64,
    guard: Option<WorkspaceRequestGuard>,
}

impl Owner {
    pub fn for_task(guard: WorkspaceRequestGuard) -> Arc<Self> {
        Arc::new(Self(Mutex::new(State {
            generation: 0,
            active: true,
            guard: Some(guard),
            hosts: Vec::new(),
        })))
    }
    pub fn stop(&self) {
        let mut state = self.0.lock().unwrap_or_else(|p| p.into_inner());
        state.active = false;
        for host in std::mem::take(&mut state.hosts)
            .into_iter()
            .filter_map(|host| host.upgrade())
        {
            host.shutdown();
        }
    }
    #[cfg(test)]
    pub fn observed_hosts(&self) -> Vec<Arc<PluginHost>> {
        self.0
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .hosts
            .iter()
            .filter_map(Weak::upgrade)
            .collect()
    }

    pub fn capture(self: &Arc<Self>) -> Result<Lease, String> {
        let state = self.0.lock().unwrap_or_else(|p| p.into_inner());
        if !state.active {
            return Err("workspace_plugins_suspended".into());
        }
        Ok(Lease {
            owner: self.clone(),
            generation: state.generation,
            guard: state.guard.clone(),
        })
    }

    /// Called under the transport policy lock. Never re-enter transport here.
    /// The action replaces slots while generation publication is excluded.
    pub fn apply(
        self: &Arc<Self>,
        guard: Option<WorkspaceRequestGuard>,
        action: impl FnOnce(Lease),
    ) -> Result<(), String> {
        let mut state = self.0.lock().unwrap_or_else(|p| p.into_inner());
        let active = guard.is_some();
        let scope = guard.as_ref().map(WorkspaceRequestGuard::cache_scope);
        if state.active == active
            && state.guard.as_ref().map(WorkspaceRequestGuard::cache_scope) == scope
        {
            return Ok(());
        }
        state.active = false;
        for host in std::mem::take(&mut state.hosts)
            .into_iter()
            .filter_map(|host| host.upgrade())
        {
            host.shutdown();
        }
        state.generation = state
            .generation
            .checked_add(1)
            .ok_or("workspace_plugin_generation_exhausted")?;
        state.active = active;
        state.guard = guard;
        action(Lease {
            owner: self.clone(),
            generation: state.generation,
            guard: state.guard.clone(),
        });
        Ok(())
    }
}

impl Lease {
    pub fn is_active(&self) -> bool {
        let state = self.owner.0.lock().unwrap_or_else(|p| p.into_inner());
        state.active && state.generation == self.generation
    }

    pub fn observe(&self, host: &Arc<PluginHost>) -> Result<(), String> {
        let register = || {
            let mut state = self.owner.0.lock().unwrap_or_else(|p| p.into_inner());
            if !state.active || state.generation != self.generation {
                return Err("workspace_plugin_generation_expired".into());
            }
            state.hosts.retain(|host| host.strong_count() > 0);
            state.hosts.push(Arc::downgrade(host));
            Ok(())
        };
        let result = match &self.guard {
            Some(guard) => guard.publish(register),
            None => register(),
        };
        if result.is_err() {
            host.shutdown();
        }
        result
    }

    /// Publication always locks transport before registry, matching apply.
    pub fn publish<T>(&self, action: impl FnOnce() -> Result<T, String>) -> Result<T, String> {
        let publish = || {
            let state = self.owner.0.lock().unwrap_or_else(|p| p.into_inner());
            if !state.active || state.generation != self.generation {
                return Err("workspace_plugin_generation_expired".into());
            }
            action()
        };
        match &self.guard {
            Some(guard) => guard.publish(publish),
            None => publish(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use baka_plugin_host::workspace_transport::WorkspaceTransport;
    use serde_json::json;
    use std::time::{Duration, Instant};

    fn command(owner: &Arc<Owner>, gate: &WorkspaceTransport, value: serde_json::Value) {
        gate.command_observe(json!({"version":1,"command":value}), |guard| {
            owner.apply(guard, |_| {})
        })
        .unwrap();
    }
    fn switch(owner: &Arc<Owner>, gate: &WorkspaceTransport, mode: &str) {
        let revision = gate
            .command(json!({"version":1,"command":{"op":"snapshot"}}))
            .unwrap()["revision"]
            .clone();
        command(
            owner,
            gate,
            json!({"op":"commit","revision":revision,"transition":{"type":"switch","mode":mode}}),
        );
    }
    fn online(owner: &Arc<Owner>, gate: &WorkspaceTransport) {
        command(owner, gate, json!({"op":"restore","preferences":null}));
        let revision = gate
            .command(json!({"version":1,"command":{"op":"snapshot"}}))
            .unwrap()["revision"]
            .clone();
        command(
            owner,
            gate,
            json!({"op":"commit","revision":revision,"transition":{"type":"unlock","confirmed":true}}),
        );
        switch(owner, gate, "online");
    }
    #[test]
    fn reentry_cannot_revive_old_context_or_publish_old_generation() {
        let rt = tokio::runtime::Runtime::new().unwrap();
        let owner = Arc::new(Owner::default());
        let gate = WorkspaceTransport::default();
        online(&owner, &gate);
        let old = owner.capture().unwrap();
        let host = Arc::new(rt.block_on(PluginHost::new("test")).unwrap());
        old.observe(&host).unwrap();
        rt.block_on(host.eval("globalThis.n=1")).unwrap();
        switch(&owner, &gate, "local");
        assert!(owner.capture().is_err());
        assert!(rt.block_on(host.eval("globalThis.n=2")).is_err());
        switch(&owner, &gate, "online");
        assert!(old.publish(|| Ok(())).is_err());
        assert!(old.observe(&host).is_err());
        assert!(owner.capture().unwrap().publish(|| Ok(())).is_ok());
        assert!(rt.block_on(host.eval("globalThis.n=3")).is_err());
    }
    #[test]
    fn switch_cancels_initializing_context_before_it_can_publish() {
        let rt = Arc::new(tokio::runtime::Runtime::new().unwrap());
        let owner = Arc::new(Owner::default());
        let gate = WorkspaceTransport::default();
        online(&owner, &gate);
        let lease = owner.capture().unwrap();
        let host = Arc::new(rt.block_on(PluginHost::new("test.loading")).unwrap());
        lease.observe(&host).unwrap();
        let worker_host = host.clone();
        let worker_rt = rt.clone();
        let worker = std::thread::spawn(move || {
            worker_rt.block_on(
                worker_host.load_v2_script("// @baka-provider 2\nconsole.log('started'); setTimeout(()=>{},3600000);module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.loading',sourceId:'fixture.v1',name:'Loading',author:'Tests',version:'1.0.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}}"),
            )
        });
        let deadline = Instant::now() + Duration::from_secs(5);
        while host.logs().is_empty() {
            assert!(Instant::now() < deadline);
            std::thread::yield_now();
        }
        switch(&owner, &gate, "local");
        let deadline = Instant::now() + Duration::from_secs(5);
        while !worker.is_finished() {
            assert!(Instant::now() < deadline);
            std::thread::yield_now();
        }
        assert!(worker.join().unwrap().is_err());
        switch(&owner, &gate, "online");
        assert!(lease.publish(|| Ok(())).is_err());
    }
}
