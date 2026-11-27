//! Native proof that a platform acknowledgement selects a resolved source.
//! Raw chain/permit descriptors never cross the platform ownership boundary.
use super::*;
use baka_core::workspace::CurrentStream;

#[derive(Clone)]
pub(super) struct Candidate {
    token: u64,
    track: Value,
    sources: Vec<(String, WorkspaceRequestGuard)>,
}

#[derive(Clone)]
pub(super) struct Installed {
    pub(super) token: u64,
    track: Value,
    url: String,
    pub(super) guard: WorkspaceRequestGuard,
}

#[derive(Default)]
pub(super) struct PlatformPlayback {
    pub(super) prepared: Option<Candidate>,
    pub(super) installed: Option<Installed>,
}

impl Playback {
    pub(super) fn prepare_installation(
        &self,
        engine: &BakaEngine,
        input: &Value,
        result: &Value,
        request_guard: &WorkspaceRequestGuard,
    ) -> Result<(), String> {
        let Some(token) = input["token"].as_u64() else {
            return Ok(());
        };
        if input["prefetch"] == true || request_guard.cache_scope().is_null() {
            return Ok(());
        }
        let proxy = engine
            .media_proxy
            .get()
            .ok_or("playback_managed_source_missing")?;
        let mut sources = Vec::new();
        let mut source = &result["source"];
        while source.is_object() {
            let url = source["url"].as_str().ok_or("playback_source_missing")?;
            sources.push((url.to_owned(), proxy.playback_guard(url)?));
            source = &source["compatibilitySource"];
        }
        let candidate = Candidate {
            token,
            track: json!({"providerId":input["providerId"],"kind":"music","id":input["track"]["id"]}),
            sources,
        };
        let _selection = self.selection.lock().unwrap_or_else(|p| p.into_inner());
        request_guard.publish(|| {
            let mut platform = self.platform.lock().unwrap_or_else(|p| p.into_inner());
            if token != *self.generation.borrow() {
                return Err("playback_installation_expired".into());
            }
            platform.prepared = Some(candidate);
            Ok(())
        })
    }

    /// Called only after setAudioSource succeeds, before issuing platform play.
    pub fn acknowledge_installation(&self, input: &Value) -> Result<Value, String> {
        let _selection = self.selection.lock().unwrap_or_else(|p| p.into_inner());
        let token = input["token"]
            .as_u64()
            .ok_or("playback_installation_invalid")?;
        let url = input["url"]
            .as_str()
            .ok_or("playback_installation_invalid")?;
        let track = &input["track"];
        let (candidate, guard) = {
            let platform = self.platform.lock().unwrap_or_else(|p| p.into_inner());
            let candidate = platform
                .prepared
                .as_ref()
                .ok_or("playback_source_not_prepared")?;
            if candidate.token != token || candidate.track != *track {
                return Err("playback_installation_identity_mismatch".into());
            }
            let guard = candidate
                .sources
                .iter()
                .find(|(source, _)| source == url)
                .map(|(_, guard)| guard.clone())
                .ok_or("playback_installation_source_mismatch")?;
            (candidate.clone(), guard)
        };
        guard.publish(|| {
            let mut platform = self.platform.lock().unwrap_or_else(|p| p.into_inner());
            if token != *self.generation.borrow()
                || !platform.prepared.as_ref().is_some_and(|prepared| {
                    prepared.token == token
                        && prepared.track == candidate.track
                        && prepared.sources.iter().any(|(source, _)| source == url)
                })
            {
                return Err("playback_installation_expired".into());
            }
            platform.installed = Some(Installed {
                token,
                track: candidate.track,
                url: url.to_owned(),
                guard: guard.clone(),
            });
            Ok(json!({"playbackSession":token.to_string()}))
        })
    }

    fn current_stream(&self, engine: &BakaEngine, session: &str) -> Result<CurrentStream, String> {
        let installed = self
            .platform
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .installed
            .clone()
            .ok_or("playback_source_not_installed")?;
        if installed.token.to_string() != session || installed.token != *self.generation.borrow() {
            return Err("playback_installation_expired".into());
        }
        // An inactive URL may have expired from the bounded media registry.
        // A retained request guard alone is not proof of a usable installed URL.
        let guard = engine
            .media_proxy
            .get()
            .ok_or("playback_managed_source_missing")?
            .playback_guard(&installed.url)?;
        guard.current_stream(session.to_owned(), installed.track)
    }

    /// Validate selection and commit policy under the same playback lock as
    /// begin/acknowledge. An old selection cannot win a concurrent switch.
    pub fn continue_current(
        &self,
        engine: &BakaEngine,
        mut envelope: Value,
    ) -> Result<Value, String> {
        let _selection = self.selection.lock().unwrap_or_else(|p| p.into_inner());
        let transition = &envelope["command"]["transition"];
        if !transition.as_object().is_some_and(|value| value.len() == 2) {
            return Err("workspace_current_stream_invalid".into());
        }
        let session = transition["playbackSession"]
            .as_str()
            .ok_or("workspace_current_stream_invalid")?;
        let stream = self.current_stream(engine, session)?;
        envelope["command"]["transition"] = json!({"type":"continueStream","stream":stream});
        engine
            .plugin_network
            .workspace
            .command_observe(envelope, |guard| engine.apply_plugin_policy(guard))
    }

    /// A late terminal callback from an older song cannot release a newer song.
    pub fn release_installation(&self, input: &Value) -> Result<Value, String> {
        let _selection = self.selection.lock().unwrap_or_else(|p| p.into_inner());
        let token = input["token"]
            .as_u64()
            .ok_or("playback_installation_invalid")?;
        let current = *self.generation.borrow();
        if token == current {
            // Also supersede a still-resolving/failed-to-install source. An
            // acknowledgement arriving after this terminal event must fail.
            self.generation.send_modify(|value| *value += 1);
        }
        let old = {
            let mut platform = self.platform.lock().unwrap_or_else(|p| p.into_inner());
            if platform
                .prepared
                .as_ref()
                .is_some_and(|prepared| prepared.token == token)
            {
                platform.prepared = None;
            }
            if platform
                .installed
                .as_ref()
                .is_some_and(|installed| installed.token == token)
            {
                platform.installed.take()
            } else {
                None
            }
        };
        match old {
            Some(old) => old.guard.release_current_stream(&token.to_string()),
            None => Ok(Value::Null),
        }
    }
}
