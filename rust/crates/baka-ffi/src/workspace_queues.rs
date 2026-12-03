//! Source-owned queue drafts. A workspace view switch never replaces playback.
use super::playback_queue::Queue;
use serde_json::{Value, json};

pub const LOCAL_KEY: &str = "player.local.state.v1";
pub const ONLINE_KEY: &str = "player.state.v1";
pub const OWNER_KEY: &str = "player.queue.owner.v1";
pub const LOCAL_PROGRESS_KEY: &str = "player.local.progress.v1";
pub const ONLINE_PROGRESS_KEY: &str = "player.progress.v1";
#[derive(Clone, Copy, PartialEq)]
enum Lane {
    Local,
    Online,
}
impl Lane {
    fn index(self) -> usize {
        if self == Self::Local { 0 } else { 1 }
    }
    fn name(self) -> &'static str {
        if self == Self::Local {
            "local"
        } else {
            "online"
        }
    }
    fn parse(value: &Value) -> Result<Self, String> {
        match value.as_str() {
            Some("local") => Ok(Self::Local),
            Some("online") => Ok(Self::Online),
            _ => Err("queue_invalid_workspace".into()),
        }
    }
}
#[derive(Clone, Default)]
struct Draft {
    queue: Queue,
    position: i64,
    dirty: bool,
    invalid: bool,
    checkpoint: Checkpoint,
}
/// A checkpoint is retried until the platform confirms its ordered writes.
/// Its random identity prevents stale progress from matching a replaced queue.
#[derive(Clone, Default)]
struct Checkpoint {
    id: Option<String>,
    acknowledged: bool,
    encoded: Option<String>,
}

impl Checkpoint {
    fn acknowledge(&mut self, id: &Value) {
        if self.id.as_deref().is_some_and(|current| id == current) {
            self.acknowledged = true;
            self.encoded = None;
        }
    }

    fn writes(
        &mut self,
        queue: &Queue,
        position: i64,
        key: &str,
        progress_key: &str,
    ) -> Result<Vec<Value>, String> {
        let mut writes = Vec::new();
        if !self.acknowledged {
            if self.id.is_none() {
                let mut bytes = [0u8; 16];
                getrandom::fill(&mut bytes).map_err(|e| e.to_string())?;
                self.id = Some(bytes.iter().map(|byte| format!("{byte:02x}")).collect());
            }
            if self.encoded.is_none() {
                self.encoded = Some(queue.stored_checkpoint(position, self.id.as_deref())?);
            }
            writes.push(json!({"key":key,"encoded":self.encoded}));
        }
        writes.push(json!({"key":progress_key,
            "encoded":json!({"version":1,"checkpointId":self.id,"positionMs":position}).to_string()}));
        Ok(writes)
    }
}
struct Managed {
    owner: Lane,
    drafts: [Draft; 2],
}
#[derive(Default)]
pub struct Queues {
    active: Queue,
    managed: Option<Managed>,
    legacy_checkpoint: Checkpoint,
}

fn position(input: &Value, field: &str) -> i64 {
    input[field].as_i64().unwrap_or(0).max(0)
}
fn track_lane(track: &Value) -> Result<Lane, String> {
    super::playback_queue::canonical_track(track)?;
    if track["providerId"] == "__local_library__" {
        if ["id", "assetId"]
            .iter()
            .any(|key| track[*key].as_str().is_none_or(|v| v.trim().is_empty()))
        {
            return Err("invalid local queue track".into());
        }
        Ok(Lane::Local)
    } else {
        Ok(Lane::Online)
    }
}

/// Versions absent/1 stored wrapped queue entries. Interpret only this known
/// boundary; nested provider data is retained unchanged by the shared codec.
fn legacy_track(track: &Value) -> Result<Value, String> {
    use baka_core::entity_snapshot::migrate_legacy;
    if let Some(raw) = track.get("raw").filter(|_| track.get("id").is_none()) {
        let owner = track
            .get("providerId")
            .or_else(|| track.get("platform"))
            .and_then(Value::as_str)
            .ok_or("invalid queue track owner")?;
        // Check both wrapper aliases as well as metadata owner fields.
        if track
            .get("providerId")
            .zip(track.get("platform"))
            .is_some_and(|(a, b)| a != b)
        {
            return Err("entity_snapshot_conflicting_provider".into());
        }
        migrate_legacy(raw, Some(owner))
    } else {
        migrate_legacy(track, None)
    }
}

fn migrate_saved(value: &mut Value) -> Result<bool, String> {
    let legacy = match value.get("version") {
        None | Some(Value::Null) => true,
        Some(v) if v == 1 => true,
        Some(v) if v == 2 => false,
        _ => return Err("queue_unsupported_snapshot_version".into()),
    };
    if !legacy {
        return Ok(false);
    }
    let tracks = value["queue"]
        .as_array()
        .ok_or("missing tracks")?
        .iter()
        .map(legacy_track)
        .collect::<Result<Vec<_>, _>>()?;
    value["queue"] = json!(tracks);
    for field in ["lyricSources", "lyricOffsets", "artworkOverrides"] {
        let records = value
            .get(field)
            .filter(|v| !v.is_null())
            .map(|records| {
                records
                    .as_array()
                    .ok_or("invalid queue overrides")?
                    .iter()
                    .map(|record| {
                        let mut record = baka_core::entity_snapshot::migrate_legacy(record, None)?;
                        if field == "lyricSources" && !record["source"].is_null() {
                            record["source"] = legacy_track(&record["source"])?;
                        }
                        Ok(record)
                    })
                    .collect::<Result<Vec<_>, String>>()
            })
            .transpose()?
            .unwrap_or_default();
        value[field] = json!(records);
    }
    value["version"] = json!(2);
    Ok(true)
}

fn restore(raw: &Value, progress: &Value, local: bool) -> Draft {
    if raw.is_null() {
        return Draft::default();
    }
    let result = (|| -> Result<Draft, String> {
        let text = raw.as_str().ok_or("invalid queue storage")?;
        let mut value: Value = serde_json::from_str(text).map_err(|e| e.to_string())?;
        if !value.is_object() {
            return Err("invalid queue storage".into());
        }
        let migrated = migrate_saved(&mut value)?;
        let tracks = value["queue"].as_array().ok_or("missing tracks")?;
        for track in tracks {
            track_lane(track)?;
        }
        let mut queue = Queue::default();
        queue.command(&json!({"command":if local {"restoreLocal"} else {"restore"},"tracks":tracks,
            "index":value["index"],"shuffle":value["shuffle"],"loopMode":value["loopMode"],
            "lyricOffsets":value["lyricOffsets"],"lyricSources":value["lyricSources"],"artworkOverrides":value["artworkOverrides"],
            "lastPlaybackQuality":value["lastPlaybackQuality"]}))?;
        let checkpoint_id = value["checkpointId"]
            .as_str()
            .filter(|id| id.len() == 32 && id.bytes().all(|c| c.is_ascii_hexdigit()))
            .map(str::to_owned);
        let progress = progress
            .as_str()
            .and_then(|text| serde_json::from_str::<Value>(text).ok());
        let resume = progress.filter(|p| {
            p["version"] == 1
                && checkpoint_id
                    .as_deref()
                    .is_some_and(|id| p["checkpointId"] == id)
                && p["positionMs"]
                    .as_i64()
                    .is_some_and(|position| position >= 0)
        });
        // Read progress using the original checkpoint before invalidating its
        // acknowledgement. Both migrated drafts must publish canonical bytes.
        Ok(Draft {
            queue,
            position: position(resume.as_ref().unwrap_or(&value), "positionMs"),
            dirty: migrated,
            checkpoint: if migrated {
                Checkpoint::default()
            } else {
                Checkpoint {
                    acknowledged: checkpoint_id.is_some(),
                    id: checkpoint_id,
                    encoded: None,
                }
            },
            ..Draft::default()
        })
    })();
    result.unwrap_or_else(|_| Draft {
        invalid: true,
        ..Draft::default()
    })
}
impl Queues {
    pub fn next_track(&self) -> Option<&Value> {
        self.active.next_track()
    }
    fn snapshot(&mut self) -> Result<Value, String> {
        let mut value = self.active.command(&json!({"command":"snapshot"}))?;
        if let Some(managed) = &self.managed {
            value["workspace"] = json!(managed.owner.name());
        }
        Ok(value)
    }
    fn checkpoint(&mut self, input: &Value) {
        if let Some(managed) = &mut self.managed {
            let draft = &mut managed.drafts[managed.owner.index()];
            draft.queue = self.active.clone();
        }
        self.checkpoint_position(input);
    }
    fn checkpoint_position(&mut self, input: &Value) {
        if let Some(managed) = &mut self.managed {
            let draft = &mut managed.drafts[managed.owner.index()];
            draft.position = position(input, "positionMs");
            if !draft.invalid && !self.active.is_empty() {
                draft.dirty = true;
            }
        }
    }
    #[cfg(test)]
    pub fn command(&mut self, input: &Value) -> Result<Value, String> {
        self.command_checked(input, true)
    }
    pub fn command_checked(
        &mut self,
        input: &Value,
        online_allowed: bool,
    ) -> Result<Value, String> {
        let name = input["command"]
            .as_str()
            .ok_or("missing queue command name")?;
        if name == "migrateProviderIdentities" {
            let aliases = super::playback_queue::provider_aliases(input)?;
            let active_changed = self.active.migrate_provider_identities(aliases);
            let mut changed = active_changed;
            if let Some(managed) = &mut self.managed {
                for (index, draft) in managed.drafts.iter_mut().enumerate() {
                    let updated = if index == managed.owner.index() {
                        draft.queue = self.active.clone();
                        active_changed
                    } else {
                        draft.queue.migrate_provider_identities(aliases)
                    };
                    if updated {
                        draft.dirty = true;
                        draft.checkpoint = Checkpoint::default();
                    }
                    changed |= updated;
                }
            } else if changed {
                self.legacy_checkpoint = Checkpoint::default();
            }
            let mut state = self.snapshot()?;
            state["identitiesChanged"] = json!(changed);
            return Ok(state);
        }
        if self.managed.is_none() {
            match name {
                "queueRestore" => {
                    let draft = restore(
                        &input["stored"],
                        &input["progress"],
                        input["localOnly"] == true,
                    );
                    if draft.invalid {
                        return Err("queue_invalid_saved_draft".into());
                    }
                    self.active = draft.queue;
                    self.legacy_checkpoint = draft.checkpoint;
                    let mut state = self.snapshot()?;
                    state["resumePositionMs"] = json!(draft.position);
                    return Ok(state);
                }
                "queuePersist" => {
                    let (key, progress_key) = match input["key"].as_str() {
                        Some(LOCAL_KEY) => (LOCAL_KEY, LOCAL_PROGRESS_KEY),
                        Some(ONLINE_KEY) => (ONLINE_KEY, ONLINE_PROGRESS_KEY),
                        _ => return Err("queue_invalid_storage_key".into()),
                    };
                    let writes = self.legacy_checkpoint.writes(
                        &self.active,
                        position(input, "positionMs"),
                        key,
                        progress_key,
                    )?;
                    return Ok(json!({"writes":writes,"checkpoint":self.legacy_checkpoint.id}));
                }
                "queuePersistAck" => {
                    self.legacy_checkpoint.acknowledge(&input["checkpoint"]);
                    return Ok(json!({}));
                }
                _ => {}
            }
        }
        if name == "workspaceRestore" {
            if self.managed.is_some() || input["version"] != 1 {
                return Err("queue_workspace_already_restored".into());
            }
            let drafts = [
                restore(&input["local"], &input["localProgress"], true),
                restore(&input["online"], &input["onlineProgress"], false),
            ];
            let saved_owner = input["owner"].as_str().and_then(|encoded| {
                let value: Value = serde_json::from_str(encoded).ok()?;
                (value["version"] == 1)
                    .then(|| Lane::parse(&value["workspace"]).ok())
                    .flatten()
            });
            let requested = saved_owner
                .or_else(|| Lane::parse(&input["startupWorkspace"]).ok())
                .unwrap_or(Lane::Local);
            let owner = if requested == Lane::Online && input["onlineUnlocked"] != true {
                Lane::Local
            } else {
                requested
            };
            let resume = drafts[owner.index()].position;
            self.active = drafts[owner.index()].queue.clone();
            self.managed = Some(Managed { owner, drafts });
            let mut state = self.snapshot()?;
            state["resumePositionMs"] = json!(resume);
            return Ok(state);
        }
        if name == "workspacePersistAck" {
            let managed = self
                .managed
                .as_mut()
                .ok_or("queue_workspace_not_restored")?;
            for (index, draft) in managed.drafts.iter_mut().enumerate() {
                draft.checkpoint.acknowledge(&input["checkpoints"][index]);
            }
            return Ok(json!({}));
        }
        if name == "workspacePersist" {
            self.checkpoint_position(input);
            let managed = self
                .managed
                .as_mut()
                .ok_or("queue_workspace_not_restored")?;
            let mut writes = Vec::new();
            for (index, draft) in managed.drafts.iter_mut().enumerate() {
                if draft.dirty && !draft.invalid {
                    writes.extend(draft.checkpoint.writes(
                        &draft.queue,
                        draft.position,
                        if index == 0 { LOCAL_KEY } else { ONLINE_KEY },
                        if index == 0 {
                            LOCAL_PROGRESS_KEY
                        } else {
                            ONLINE_PROGRESS_KEY
                        },
                    )?);
                }
            }
            writes.push(json!({"key":OWNER_KEY,"encoded":serde_json::to_string(
                &json!({"version":1,"workspace":managed.owner.name()})
            ).map_err(|e| e.to_string())?}));
            return Ok(
                json!({"writes":writes,"checkpoints":managed.drafts.iter().map(|draft| &draft.checkpoint.id).collect::<Vec<_>>()}),
            );
        }
        if name == "workspaceDraft" {
            let lane = Lane::parse(&input["workspace"])?;
            let managed = self
                .managed
                .as_mut()
                .ok_or("queue_workspace_not_restored")?;
            if lane == managed.owner {
                return self.snapshot();
            }
            let mut value = managed.drafts[lane.index()]
                .queue
                .command(&json!({"command":"snapshot"}))?;
            value["workspace"] = json!(lane.name());
            return Ok(value);
        }
        if self.managed.is_none() {
            if name == "selectTrack" {
                let track = &input["track"];
                super::playback_queue::canonical_track(track)?;
                let found = self.active.find_track(track);
                let changed = if found.is_some() {
                    self.active.update_track(track)?
                } else {
                    false
                };
                let mut result = self.active.command(&if let Some(index) = found {
                    json!({"command":"play","index":index})
                } else {
                    json!({"command":"appendPlay","track":track})
                })?;
                if changed {
                    let action = result["action"].clone();
                    result = self.active.command(&json!({"command":"snapshot"}))?;
                    result["action"] = action;
                }
                self.legacy_checkpoint = Checkpoint::default();
                return Ok(result);
            }
            let result = self.active.command(input)?;
            if !matches!(name, "snapshot" | "lyricOffsetGet" | "lyricSourceGet") {
                self.legacy_checkpoint = Checkpoint::default();
            }
            return Ok(result);
        }
        if name == "restore" || name == "restoreLocal" {
            return Err("queue_workspace_restore_required".into());
        }
        let owner = self.managed.as_ref().unwrap().owner;
        let lane = match name {
            "workspaceActivate" => Lane::parse(&input["workspace"])?,
            "replace" => {
                let tracks = input["tracks"].as_array().ok_or("missing tracks")?;
                if tracks.is_empty() {
                    return Err("empty workspace selection".into());
                }
                let mut lane = Lane::Local;
                for track in tracks {
                    if track_lane(track)? == Lane::Online {
                        lane = Lane::Online;
                    }
                }
                lane
            }
            "appendPlay" | "insert" | "selectTrack" | "updateTrack" => track_lane(&input["track"])?,
            "move" | "remove" | "clear" if input.get("workspace").is_some() => {
                Lane::parse(&input["workspace"])?
            }
            _ => owner,
        };
        let inactive_edit =
            lane != owner && matches!(name, "insert" | "move" | "remove" | "clear" | "updateTrack");
        let read_only = matches!(name, "snapshot" | "lyricOffsetGet" | "lyricSourceGet");
        if read_only {
            if name == "snapshot" {
                return self.snapshot();
            }
            return self.active.command(input);
        }
        let managed = self.managed.as_ref().unwrap();
        if name == "workspaceActivate" && managed.drafts[lane.index()].invalid {
            return Err("queue_invalid_saved_draft".into());
        }
        let mut queue = if lane == owner {
            self.active.clone()
        } else {
            managed.drafts[lane.index()].queue.clone()
        };
        let resume = if lane == owner {
            position(input, "positionMs")
        } else {
            managed.drafts[lane.index()].position
        };
        if matches!(name, "remove" | "move")
            && let Some(expected) = input.get("expectedTrack")
        {
            track_lane(expected)?;
            let index = input["index"]
                .as_u64()
                .and_then(|v| usize::try_from(v).ok())
                .ok_or("queue_invalid_draft_index")?;
            let track = queue
                .track_at(index)
                .ok_or("queue_draft_selection_expired")?;
            if track["providerId"] != expected["providerId"] || track["id"] != expected["id"] {
                return Err("queue_draft_selection_expired".into());
            }
        }
        let mut result = if name == "workspaceActivate" {
            if queue.is_empty() {
                return self.snapshot();
            }
            if input.get("index").is_some() {
                let index = input["index"]
                    .as_u64()
                    .and_then(|v| usize::try_from(v).ok())
                    .ok_or("queue_invalid_draft_index")?;
                let track = queue.track_at(index).ok_or("queue_invalid_draft_index")?;
                if let Some(expected) = input.get("expectedTrack") {
                    track_lane(expected)?;
                    if track["providerId"] != expected["providerId"]
                        || track["id"] != expected["id"]
                    {
                        return Err("queue_draft_selection_expired".into());
                    }
                }
                queue.command(&json!({"command":"play","index":index}))?;
            }
            let mut state = queue.command(&json!({"command":"snapshot"}))?;
            state["action"] = json!("play");
            state["resumePositionMs"] = json!(if input.get("index").is_some() {
                0
            } else {
                resume
            });
            state
        } else if name == "selectTrack" {
            let track = &input["track"];
            let found = queue.find_track(track);
            let changed = if found.is_some() {
                queue.update_track(track)?
            } else {
                false
            };
            let mut state = queue.command(&if let Some(index) = found {
                json!({"command":"play","index":index})
            } else {
                json!({"command":"appendPlay","track":track})
            })?;
            if changed {
                let action = state["action"].clone();
                state = queue.command(&json!({"command":"snapshot"}))?;
                state["action"] = action;
            }
            state
        } else {
            queue.command(input)?
        };
        if queue
            .current_track()
            .is_some_and(|track| track["providerId"] != "__local_library__")
            && !online_allowed
            && !inactive_edit
            && matches!(
                result["action"].as_str(),
                Some("play" | "repeat" | "seekStart")
            )
        {
            return Err("workspace_network_disabled".into());
        }
        if lane != owner && !inactive_edit && !result["tracks"].is_array() {
            let mut full = queue.command(&json!({"command":"snapshot"}))?;
            full["action"] = result["action"].clone();
            if let Some(position) = result.get("resumePositionMs") {
                full["resumePositionMs"] = position.clone();
            }
            result = full;
        }
        self.checkpoint(input);
        let managed = self.managed.as_mut().unwrap();
        let draft = &mut managed.drafts[lane.index()];
        draft.queue = queue.clone();
        draft.invalid = false;
        draft.dirty = true;
        draft.checkpoint = Checkpoint::default();
        if result["action"] == "stop" {
            draft.position = 0;
        }
        if result["action"] == "play" {
            draft.position = if name == "workspaceActivate" && input.get("index").is_none() {
                resume
            } else {
                0
            };
        }
        if inactive_edit {
            // Editing another draft cannot replace the actual audio session.
            let mut value = self.snapshot()?;
            if name == "insert" {
                value["queuedWorkspace"] = json!(lane.name());
                value["queuedIntoDraft"] = json!(true);
            }
            return Ok(value);
        }
        self.active = queue;
        managed.owner = lane;
        result["workspace"] = json!(lane.name());
        if name == "insert" {
            result["queuedWorkspace"] = json!(lane.name());
            result["queuedIntoDraft"] = json!(false);
        }
        Ok(result)
    }
}

#[cfg(test)]
#[path = "workspace_queues_tests.rs"]
mod tests;

#[cfg(test)]
#[path = "workspace_queue_quality_tests.rs"]
mod quality_tests;
