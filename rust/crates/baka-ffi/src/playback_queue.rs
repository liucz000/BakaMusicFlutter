//! Authoritative queue, shuffle and repeat state. Flutter holds a UI snapshot.
use baka_core::entity_snapshot::canonicalize;
use serde::Serialize;
use serde_json::{Value, json};
use std::sync::Arc;

#[derive(Clone, Default)]
pub struct Queue {
    // Cloning a candidate/draft shares immutable payloads. Only actual edits
    // detach the affected buffer, so denied commands still roll back atomically.
    tracks: Arc<Vec<Value>>,
    index: Option<usize>,
    order: Arc<Vec<usize>>,
    shuffle: bool,
    repeat: u8,
    artwork_overrides: Arc<Vec<Value>>,
    lyric_offsets: Arc<Vec<Value>>,
    lyric_sources: Arc<Vec<Value>>,
    // Playback evidence is separate from untrusted provider presentation data.
    last_playback_quality: Option<Value>,
}
/// Alias evidence and installed-provider admission belong to the caller. Reject
/// malformed destinations and local-library retargeting before any mutation.
pub(super) fn provider_aliases(input: &Value) -> Result<&serde_json::Map<String, Value>, String> {
    let aliases = input["aliases"]
        .as_object()
        .ok_or("invalid provider aliases")?;
    for (old, target) in aliases {
        if old.trim().is_empty()
            || old == "__local_library__"
            || target
                .as_str()
                .is_none_or(|id| !baka_core::plugin_contract::valid_package_id(id))
        {
            return Err("invalid provider alias identity".into());
        }
    }
    Ok(aliases)
}

fn rewrite_provider_fields(value: &mut Value, aliases: &serde_json::Map<String, Value>) -> bool {
    // This is a known entity root. Provider-owned nested data is opaque.
    if let Some(target) = value["providerId"].as_str().and_then(|id| aliases.get(id)) {
        if value["providerId"] != *target {
            value["providerId"] = target.clone();
            return true;
        }
    }
    false
}

pub(super) fn canonical_track(value: &Value) -> Result<Value, String> {
    let track = canonicalize(value)?;
    if track["kind"] != "music" {
        return Err("invalid queue track kind".into());
    }
    Ok(track)
}

fn same_identity(left: &Value, right: &Value) -> bool {
    ["providerId", "kind", "id"]
        .iter()
        .all(|key| left[*key] == right[*key])
}

fn playback_quality_record(track: &Value, quality: &Value) -> Result<Value, String> {
    let track = canonical_track(track)?;
    if track["providerId"] == "__local_library__" {
        return Err("online playback quality requires an online track".into());
    }
    match quality.as_str() {
        Some(
            "master" | "atmos_pro" | "atmos_plus" | "atmos" | "dolby" | "dts" | "vinyl" | "hires"
            | "flac24bit" | "flac" | "320k" | "192k" | "128k" | "96k",
        ) => {}
        _ => return Err("invalid playback quality".into()),
    }
    Ok(
        json!({"providerId":track["providerId"],"kind":track["kind"],"id":track["id"],"quality":quality}),
    )
}

fn overrides(input: &Value, field: &str) -> Result<Arc<Vec<Value>>, String> {
    let Some(values) = input.get(field).filter(|v| !v.is_null()) else {
        return Ok(Arc::default());
    };
    values
        .as_array()
        .ok_or("invalid queue overrides")?
        .iter()
        .map(|value| {
            let mut value = canonical_track(value)?;
            if field == "lyricSources" && !value["source"].is_null() {
                value["source"] = canonical_track(&value["source"])?;
            }
            Ok(value)
        })
        .collect::<Result<Vec<_>, String>>()
        .map(Arc::new)
}

impl Queue {
    /// Change ownership only; retain exact queue/shuffle order and selection.
    pub fn migrate_provider_identities(
        &mut self,
        aliases: &serde_json::Map<String, Value>,
    ) -> bool {
        let mut changed = false;
        for values in [
            &mut self.tracks,
            &mut self.artwork_overrides,
            &mut self.lyric_offsets,
            &mut self.lyric_sources,
        ] {
            for value in Arc::make_mut(values) {
                changed |= rewrite_provider_fields(value, aliases);
            }
        }
        for value in Arc::make_mut(&mut self.lyric_sources) {
            if let Some(source) = value.get_mut("source") {
                changed |= rewrite_provider_fields(source, aliases);
            }
        }
        if let Some(record) = &mut self.last_playback_quality {
            changed |= rewrite_provider_fields(record, aliases);
        }
        changed
    }
    #[cfg(test)]
    pub fn stored(&self, position_ms: i64) -> Result<String, String> {
        self.stored_checkpoint(position_ms, None)
    }

    pub fn stored_checkpoint(
        &self,
        position_ms: i64,
        checkpoint_id: Option<&str>,
    ) -> Result<String, String> {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct StoredQueue<'a> {
            version: u8,
            #[serde(skip_serializing_if = "Option::is_none")]
            checkpoint_id: Option<&'a str>,
            queue: &'a [Value],
            index: i64,
            loop_mode: &'static str,
            shuffle: bool,
            position_ms: i64,
            lyric_sources: &'a [Value],
            lyric_offsets: &'a [Value],
            artwork_overrides: &'a [Value],
            #[serde(skip_serializing_if = "Option::is_none")]
            last_playback_quality: Option<&'a Value>,
        }
        serde_json::to_string(&StoredQueue {
            version: 2,
            checkpoint_id,
            artwork_overrides: &self.artwork_overrides,
            index: self.index.map(|index| index as i64).unwrap_or(-1),
            loop_mode: ["off", "one", "all"][self.repeat as usize],
            lyric_offsets: &self.lyric_offsets,
            lyric_sources: &self.lyric_sources,
            position_ms,
            queue: &self.tracks,
            shuffle: self.shuffle,
            last_playback_quality: self.last_playback_quality.as_ref(),
        })
        .map_err(|error| error.to_string())
    }

    pub fn is_empty(&self) -> bool {
        self.tracks.is_empty()
    }
    pub fn current_track(&self) -> Option<&Value> {
        self.index.and_then(|i| self.tracks.get(i))
    }
    pub fn track_at(&self, index: usize) -> Option<&Value> {
        self.tracks.get(index)
    }
    pub fn find_track(&self, track: &Value) -> Option<usize> {
        self.tracks
            .iter()
            .position(|candidate| same_identity(candidate, track))
    }
    /// Adopt a fresh snapshot without changing order, selection or user overrides.
    pub fn update_track(&mut self, incoming: &Value) -> Result<bool, String> {
        let incoming = canonical_track(incoming)?;
        let Some(index) = self.find_track(&incoming) else {
            return Ok(false);
        };
        let previous = &self.tracks[index];
        if *previous == incoming {
            return Ok(false);
        }
        let mut updated = previous.clone();
        super::quality_request::merge_metadata(&mut updated, incoming.clone());
        for field in ["qualities", "source"] {
            if previous.get(field).is_none() && incoming.get(field).is_none() {
                updated.as_object_mut().unwrap().remove(field);
            }
        }
        if let Some(cover) = self
            .artwork_overrides
            .iter()
            .find(|v| same_identity(v, &updated))
        {
            let original = incoming
                .get("_bakaOriginalArtwork")
                .or_else(|| {
                    incoming
                        .get("artwork")
                        .filter(|value| **value != cover["artwork"])
                })
                .cloned()
                .or_else(|| previous.get("_bakaOriginalArtwork").cloned())
                .unwrap_or(Value::Null);
            updated["_bakaOriginalArtwork"] = original;
            updated["artwork"] = cover["artwork"].clone();
        }
        if updated == *previous {
            return Ok(false);
        }
        Arc::make_mut(&mut self.tracks)[index] = updated;
        Ok(true)
    }
    fn lyric_offset(&self, provider_id: &Value, id: &Value) -> i64 {
        self.lyric_offsets
            .iter()
            .find(|v| &v["providerId"] == provider_id && &v["id"] == id)
            .and_then(|v| v["offsetMs"].as_i64())
            .unwrap_or(0)
    }
    pub fn next_track(&self) -> Option<&Value> {
        let next = self.next_index(true)?;
        if Some(next) == self.index {
            return None;
        }
        self.tracks.get(next)
    }
    fn rebuild(&mut self) -> Result<(), String> {
        let mut order: Vec<_> = (0..self.tracks.len()).collect();
        if self.shuffle {
            for i in (1..order.len()).rev() {
                let mut bytes = [0; 8];
                getrandom::fill(&mut bytes).map_err(|e| e.to_string())?;
                order.swap(i, (u64::from_ne_bytes(bytes) % (i as u64 + 1)) as usize);
            }
            if let Some(index) = self.index {
                order.retain(|n| *n != index);
                order.insert(0, index);
            }
        }
        self.order = Arc::new(order);
        Ok(())
    }
    fn order_position(&self) -> Option<usize> {
        // Sequential edits preserve order[index] == index. Check the entry so
        // unexpected/non-sequential state still follows the original search.
        if !self.shuffle
            && let Some(index) = self.index
            && self.order.get(index) == Some(&index)
        {
            return Some(index);
        }
        self.order.iter().position(|n| Some(*n) == self.index)
    }
    fn next_index(&self, auto: bool) -> Option<usize> {
        let pos = self.order_position()?;
        if auto && self.repeat == 1 {
            return self.index;
        }
        self.order.get(pos + 1).copied().or_else(|| {
            if !auto || self.repeat == 2 {
                self.order.first().copied()
            } else {
                None
            }
        })
    }
    fn snapshot(&self, action: &str, include_tracks: bool) -> Value {
        let mut result = json!({"index":self.index.map(|i| i as i64).unwrap_or(-1),
            "shuffle":self.shuffle,"loopMode":(["off","one","all"][self.repeat as usize]),
            "nextIndex":self.next_index(true),"action":action});
        result["startupAutoplayAllowed"] = json!(self.current_track().is_some());
        result["lastPlayedQuality"] = self
            .last_playback_quality
            .as_ref()
            .filter(|record| {
                self.current_track()
                    .is_some_and(|track| same_identity(track, record))
            })
            .map(|record| record["quality"].clone())
            .unwrap_or(Value::Null);
        result["resumeFromStart"] = json!(
            self.index
                .and_then(|i| self.tracks.get(i))
                .is_some_and(|t| t["providerId"] == "__local_library__")
        );
        if include_tracks {
            result["lyricOffsets"] = json!(self.lyric_offsets.as_ref());
            result["lyricSources"] = json!(self.lyric_sources.as_ref());
            result["tracks"] = json!(self.tracks.as_ref());
            result["artworkOverrides"] = json!(self.artwork_overrides.as_ref());
        }
        result["lyricOffsetMs"] = json!(
            self.index
                .and_then(|i| self.tracks.get(i))
                .map(|t| self.lyric_offset(&t["providerId"], &t["id"]))
                .unwrap_or(0)
        );
        result
    }
    pub fn command(&mut self, input: &Value) -> Result<Value, String> {
        let mut action = "none";
        let index = input["index"].as_u64().unwrap_or(0) as usize;
        let normalized;
        let input = if matches!(
            input["command"].as_str(),
            Some(
                "lyricSourceGet"
                    | "lyricSource"
                    | "lyricOffsetGet"
                    | "lyricOffset"
                    | "artworkReset"
                    | "artwork"
            )
        ) {
            normalized = canonical_track(input)?;
            &normalized
        } else {
            input
        };
        match input["command"]
            .as_str()
            .ok_or("missing queue command name")?
        {
            "snapshot" => {}
            "qualityRecord" => {
                let record = playback_quality_record(&input["track"], &input["quality"])?;
                if !self
                    .current_track()
                    .is_some_and(|track| same_identity(track, &record))
                {
                    return Err("playback quality selection expired".into());
                }
                self.last_playback_quality = Some(record);
                return Ok(self.snapshot("none", false));
            }
            "updateTrack" => {
                let changed = self.update_track(&input["track"])?;
                let mut state = self.snapshot("none", changed);
                state["trackUpdated"] = json!(changed);
                return Ok(state);
            }
            "migrateProviderIdentities" => {
                let aliases = provider_aliases(input)?;
                let changed = self.migrate_provider_identities(aliases);
                let mut state = self.snapshot("none", true);
                state["identitiesChanged"] = json!(changed);
                return Ok(state);
            }
            "lyricSourceGet" => {
                return Ok(
                    json!({"source": self.lyric_sources.iter().find(|v| same_identity(v, input)).map(|v| &v["source"])}),
                );
            }
            "lyricSource" => {
                let source = if input["source"].is_null() {
                    Value::Null
                } else {
                    canonical_track(&input["source"])?
                };
                Arc::make_mut(&mut self.lyric_sources)
                    .retain(|v| v["providerId"] != input["providerId"] || v["id"] != input["id"]);
                if input["source"].is_object() {
                    Arc::make_mut(&mut self.lyric_sources).push(json!({"providerId":input["providerId"],"kind":"music","id":input["id"],"source":source}));
                }
            }
            "artworkReset" => {
                Arc::make_mut(&mut self.artwork_overrides)
                    .retain(|v| v["providerId"] != input["providerId"] || v["id"] != input["id"]);
                for track in Arc::make_mut(&mut self.tracks) {
                    if track["providerId"] == input["providerId"] && track["id"] == input["id"] {
                        let original = track
                            .as_object_mut()
                            .unwrap()
                            .remove("_bakaOriginalArtwork")
                            .unwrap_or(input["artwork"].clone());
                        track["artwork"] = original;
                    }
                }
            }
            "lyricOffsetGet" => {
                return Ok(
                    json!({"offsetMs":self.lyric_offset(&input["providerId"], &input["id"])}),
                );
            }
            "lyricOffset" => {
                let provider_id = input["providerId"].as_str().ok_or("missing provider_id")?;
                let id = input
                    .get("id")
                    .filter(|v| !v.is_null())
                    .ok_or("missing track id")?;
                let offset = input["offsetMs"].as_i64().ok_or("invalid lyric offset")?;
                Arc::make_mut(&mut self.lyric_offsets)
                    .retain(|v| v["providerId"] != provider_id || v["id"] != *id);
                if offset != 0 {
                    Arc::make_mut(&mut self.lyric_offsets).push(
                        json!({"providerId":provider_id,"kind":"music","id":id,"offsetMs":offset}),
                    );
                }
            }
            "artwork" => {
                let provider_id = input["providerId"].as_str().ok_or("missing provider_id")?;
                let id = input
                    .get("id")
                    .filter(|v| !v.is_null())
                    .ok_or("missing track id")?;
                let url = input["artwork"]
                    .as_str()
                    .filter(|s| !s.trim().is_empty())
                    .ok_or("missing artwork")?;
                Arc::make_mut(&mut self.artwork_overrides)
                    .retain(|v| v["providerId"] != provider_id || v["id"] != *id);
                Arc::make_mut(&mut self.artwork_overrides)
                    .push(json!({"providerId":provider_id,"kind":"music","id":id,"artwork":url}));
            }
            "replace" | "restore" | "restoreLocal" => {
                let tracks = input["tracks"]
                    .as_array()
                    .ok_or("missing tracks")?
                    .iter()
                    .map(canonical_track)
                    .collect::<Result<Vec<_>, _>>()?;
                let lyric_sources = overrides(input, "lyricSources")?;
                let lyric_offsets = overrides(input, "lyricOffsets")?;
                let artwork_overrides = overrides(input, "artworkOverrides")?;
                // Validate before mutating any queue or playback preferences.
                if input["command"] == "restoreLocal"
                    && tracks.iter().any(|t| {
                        t["providerId"] != "__local_library__"
                            || ["id", "assetId"]
                                .iter()
                                .any(|key| t[*key].as_str().is_none_or(|id| id.trim().is_empty()))
                    })
                {
                    return Err("invalid local queue track".into());
                }
                self.tracks = Arc::new(tracks.clone());
                self.index = if tracks.is_empty() {
                    None
                } else {
                    Some(index.min(tracks.len() - 1))
                };
                if input["command"] == "restore" || input["command"] == "restoreLocal" {
                    self.lyric_sources = lyric_sources;
                    self.lyric_offsets = lyric_offsets;
                    self.artwork_overrides = artwork_overrides;
                    // A damaged optional record must not discard an otherwise valid draft.
                    self.last_playback_quality = playback_quality_record(
                        &input["lastPlaybackQuality"],
                        &input["lastPlaybackQuality"]["quality"],
                    )
                    .ok()
                    .filter(|record| tracks.iter().any(|track| same_identity(track, record)));
                    self.shuffle = input["shuffle"] == true;
                    self.repeat = match input["loopMode"].as_str() {
                        Some("one") => 1,
                        Some("all") => 2,
                        _ => 0,
                    };
                } else if self.index.is_some() {
                    action = "play";
                }
                self.rebuild()?;
            }
            "play" => {
                if index < self.tracks.len() {
                    self.index = Some(index);
                    action = "play";
                }
            }
            "insert" | "appendPlay" => {
                let track = canonical_track(input.get("track").ok_or("missing track")?)?;
                let at = if input["command"] == "appendPlay" {
                    self.tracks.len()
                } else {
                    self.index.map(|i| i + 1).unwrap_or(0)
                };
                Arc::make_mut(&mut self.tracks).insert(at, track);
                if input["command"] == "appendPlay" || self.index.is_none() {
                    self.index = Some(at);
                    self.rebuild()?;
                    action = "play";
                } else {
                    // Queue only: preserve the current track and existing shuffle
                    // order, placing the new entry immediately after the current.
                    for entry in Arc::make_mut(&mut self.order) {
                        if *entry >= at {
                            *entry += 1;
                        }
                    }
                    let pos = self
                        .order_position()
                        .expect("current track must be in playback order");
                    Arc::make_mut(&mut self.order).insert(pos + 1, at);
                }
            }
            "remove" => {
                if index < self.tracks.len() {
                    let current = self.index == Some(index);
                    Arc::make_mut(&mut self.tracks).remove(index);
                    if self.tracks.is_empty() {
                        self.index = None;
                        action = "stop";
                    } else if let Some(i) = self.index {
                        self.index = Some(if index < i {
                            i - 1
                        } else {
                            i.min(self.tracks.len() - 1)
                        });
                        if current {
                            action = "play";
                        }
                    }
                    self.rebuild()?;
                }
            }
            "move" => {
                let to = input["to"].as_u64().ok_or("missing move destination")? as usize;
                if index < self.tracks.len() && to < self.tracks.len() && index != to {
                    let tracks = Arc::make_mut(&mut self.tracks);
                    let track = tracks.remove(index);
                    tracks.insert(to, track);
                    self.index = self.index.map(|i| {
                        if i == index {
                            to
                        } else if index < i && to >= i {
                            i - 1
                        } else if index > i && to <= i {
                            i + 1
                        } else {
                            i
                        }
                    });
                    self.rebuild()?;
                }
            }
            "clear" => {
                self.last_playback_quality = None;
                self.tracks = Arc::default();
                self.order = Arc::default();
                self.index = None;
                action = "stop";
            }
            "originMode" => {
                let (repeat, shuffle) = match input["mode"].as_u64() {
                    Some(1) => (2, false),
                    Some(2) => (1, false),
                    Some(3) => (2, true),
                    _ => return Err("invalid OriginOS mode target".into()),
                };
                if self.shuffle != shuffle {
                    self.shuffle = shuffle;
                    self.rebuild()?;
                }
                self.repeat = repeat;
            }
            "playMode" => {
                // One user action commits both flags. Never expose an interim
                // shuffle + repeat-one combination or change the selected song.
                let (repeat, shuffle) = if self.shuffle {
                    (0, false)
                } else {
                    match self.repeat {
                        0 => (2, false),
                        2 => (1, false),
                        _ => (2, true),
                    }
                };
                if self.shuffle != shuffle {
                    self.shuffle = shuffle;
                    self.rebuild()?;
                }
                self.repeat = repeat;
            }
            "shuffle" => {
                let enabled = match input.get("enabled") {
                    None => !self.shuffle,
                    Some(Value::Bool(enabled)) => *enabled,
                    _ => return Err("invalid shuffle target".into()),
                };
                if self.shuffle != enabled {
                    self.shuffle = enabled;
                    self.rebuild()?;
                }
            }
            "repeat" => {
                self.repeat = match input.get("mode") {
                    None => match self.repeat {
                        0 => 2,
                        2 => 1,
                        _ => 0,
                    },
                    Some(Value::String(mode)) if mode == "off" => 0,
                    Some(Value::String(mode)) if mode == "one" => 1,
                    Some(Value::String(mode)) if mode == "all" => 2,
                    _ => return Err("invalid repeat target".into()),
                };
            }
            "next" | "ended" => {
                let auto = input["command"] == "ended";
                if let Some(next) = self.next_index(auto) {
                    action = if auto && self.repeat == 1 {
                        "repeat"
                    } else {
                        "play"
                    };
                    self.index = Some(next);
                } else if auto && self.index.is_some() {
                    // End of a non-repeating queue must stop the provider_id player.
                    // Keep the queue and selection so an explicit replay remains possible.
                    action = "stop";
                }
            }
            "previous" => {
                if self.index.is_some() {
                    // Manual previous follows queue order regardless of playback position.
                    if let Some(pos) = self.order_position() {
                        if pos > 0 {
                            self.index = Some(self.order[pos - 1]);
                            action = "play";
                        } else if self.repeat == 2 {
                            self.index = self.order.last().copied();
                            action = "play";
                        } else {
                            action = "seekStart";
                        }
                    }
                }
            }
            _ => return Err("unknown queue command".into()),
        }
        let name = input["command"].as_str();
        let small = matches!(
            name,
            Some(
                "play"
                    | "next"
                    | "ended"
                    | "previous"
                    | "shuffle"
                    | "repeat"
                    | "originMode"
                    | "playMode"
            )
        ) || (input["compact"] == true
            && matches!(name, Some("lyricOffset" | "lyricSource")));
        // Covers are already materialized in retained tracks. Navigation and
        // preference changes cannot introduce a new cover or a new song.
        if matches!(
            name,
            Some("replace" | "restore" | "restoreLocal" | "insert" | "appendPlay" | "artwork")
        ) && !self.artwork_overrides.is_empty()
        {
            for track in Arc::make_mut(&mut self.tracks) {
                if let Some(cover) = self
                    .artwork_overrides
                    .iter()
                    .find(|v| v["providerId"] == track["providerId"] && v["id"] == track["id"])
                {
                    if track.get("_bakaOriginalArtwork").is_none() {
                        track["_bakaOriginalArtwork"] = track["artwork"].clone();
                    }
                    track["artwork"] = cover["artwork"].clone();
                }
            }
        }
        let mut state = self.snapshot(action, !small);
        if input["command"] == "ended" && action == "stop" {
            state["resumePositionMs"] = json!(0);
        }
        Ok(state)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn identity_migration_preserves_order_typed_ids_and_overrides() {
        let mut q = Queue::default();
        q.command(&json!({"command":"restore","tracks":[
            {"providerId":"old","kind":"music","id":7,"title":"old","url":"old"},
            {"providerId":"old","kind":"music","id":"7"}, {"providerId":"other","kind":"music","id":"old"}
        ],"index":1,"shuffle":true,"loopMode":"all",
        "lyricOffsets":[{"providerId":"old","kind":"music","id":7,"offsetMs":123}],
        "artworkOverrides":[{"providerId":"old","kind":"music","id":"7","artwork":"old"}],
        "lyricSources":[{"providerId":"old","kind":"music","id":7,"source":{"providerId":"old","kind":"music","id":"old"}}]}))
            .unwrap();
        let order = q.order.clone();
        let before = q.snapshot("none", true);
        let input = json!({"command":"migrateProviderIdentities","aliases":{"old":"cc.baka.qq"}});
        let state = q.command(&input).unwrap();
        assert_eq!(state["action"], "none");
        assert_eq!(state["identitiesChanged"], true);
        assert!(Arc::ptr_eq(&order, &q.order));
        for key in ["index", "shuffle", "loopMode", "nextIndex"] {
            assert_eq!(state[key], before[key]);
        }
        assert_eq!(state["tracks"][0]["id"], 7);
        assert_eq!(state["tracks"][1]["id"], "7");
        assert_eq!(state["tracks"][0]["title"], "old");
        assert_eq!(state["tracks"][0]["url"], "old");
        assert_eq!(state["tracks"][0]["providerId"], "cc.baka.qq");
        assert_eq!(state["tracks"][2]["providerId"], "other");
        assert_eq!(state["lyricOffsetMs"], 0);
        assert_eq!(state["lyricOffsets"][0]["providerId"], "cc.baka.qq");
        assert_eq!(state["artworkOverrides"][0]["providerId"], "cc.baka.qq");
        assert_eq!(
            state["lyricSources"][0]["source"]["providerId"],
            "cc.baka.qq"
        );
        assert_eq!(state["lyricSources"][0]["source"]["id"], "old");
        assert_eq!(q.command(&input).unwrap()["identitiesChanged"], false);
        let before = q.snapshot("none", true);
        for aliases in [
            json!({"cc.baka.qq":"bad id"}),
            json!({"__local_library__":"cc.baka.qq"}),
            json!({"old":3}),
        ] {
            assert!(
                q.command(&json!({"command":"migrateProviderIdentities","aliases":aliases}))
                    .is_err()
            );
            assert_eq!(q.snapshot("none", true), before);
        }
    }

    #[test]
    fn unified_play_mode_cycles_both_flags_and_restores_without_changing_selection() {
        let mut q = queue();
        let selected = q.index;
        q.shuffle = false;
        q.repeat = 0;
        for _ in 0..2 {
            for (repeat, shuffle) in [(2, false), (1, false), (2, true), (0, false)] {
                let state = q.command(&json!({"command":"playMode"})).unwrap();
                assert_eq!((q.repeat, q.shuffle, q.index), (repeat, shuffle, selected));
                assert_eq!(state["action"], "none");
                let order = q.order.as_ref();
                assert_eq!(order.len(), q.tracks.len());
                let mut sorted = order.to_vec();
                sorted.sort_unstable();
                assert_eq!(sorted, (0..q.tracks.len()).collect::<Vec<_>>());
                let mut restored = Queue::default();
                restored.command(&json!({"command":"restore", "tracks":q.tracks.as_ref(),
                    "index":state["index"],"shuffle":state["shuffle"],"loopMode":state["loopMode"]})).unwrap();
                assert_eq!(
                    (restored.repeat, restored.shuffle, restored.index),
                    (repeat, shuffle, selected)
                );
            }
        }
        // A previously persisted independent shuffle/repeat-one combination
        // still exits shuffle in one activation.
        q.shuffle = true;
        q.repeat = 1;
        q.command(&json!({"command":"playMode"})).unwrap();
        assert_eq!((q.repeat, q.shuffle, q.index), (0, false, selected));
    }

    #[test]
    fn origin_modes_set_repeat_and_shuffle_together_without_changing_selection() {
        let mut q = queue();
        let selected = q.index;
        for (mode, repeat, shuffle) in [(3, 2, true), (2, 1, false), (1, 2, false)] {
            q.command(&json!({"command":"originMode","mode":mode}))
                .unwrap();
            assert_eq!((q.repeat, q.shuffle, q.index), (repeat, shuffle, selected));
            let order = q.order.clone();
            q.command(&json!({"command":"originMode","mode":mode}))
                .unwrap();
            assert!(Arc::ptr_eq(&order, &q.order));
        }
        let before = q.snapshot("none", true);
        assert!(
            q.command(&json!({"command":"originMode","mode":9}))
                .is_err()
        );
        assert_eq!(before, q.snapshot("none", true));
    }

    #[test]
    fn system_mode_targets_are_idempotent_and_validate_before_mutation() {
        let mut q = queue();
        q.command(&json!({"command":"shuffle","enabled":true}))
            .unwrap();
        let order = q.order.clone();
        q.command(&json!({"command":"shuffle","enabled":true}))
            .unwrap();
        assert!(Arc::ptr_eq(&q.order, &order));
        assert!(q.shuffle);
        for mode in ["one", "all", "off"] {
            for _ in 0..2 {
                let state = q.command(&json!({"command":"repeat","mode":mode})).unwrap();
                assert_eq!(state["loopMode"], mode);
            }
        }
        assert!(
            q.command(&json!({"command":"repeat","mode":"invalid"}))
                .is_err()
        );
        assert_eq!(q.repeat, 0);
        assert!(
            q.command(&json!({"command":"shuffle","enabled":"false"}))
                .is_err()
        );
        assert!(q.shuffle);
        q.command(&json!({"command":"shuffle","enabled":false}))
            .unwrap();
        assert!(!q.shuffle);
        // Existing UI toggle/cycle contracts are retained.
        q.command(&json!({"command":"shuffle"})).unwrap();
        assert!(q.shuffle);
        assert_eq!(
            q.command(&json!({"command":"repeat"})).unwrap()["loopMode"],
            "all"
        );
    }

    #[test]
    fn navigation_and_preferences_retain_shared_song_and_order_buffers() {
        let mut q = queue();
        q.command(
            &json!({"command":"artwork","providerId":"test","kind":"music","id":1,"artwork":"file:///override.png"}),
        )
        .unwrap();
        let retained = q.clone();
        let retained_storage = retained.stored(0).unwrap();
        for command in [
            json!({"command":"snapshot"}),
            json!({"command":"play","index":0}),
            json!({"command":"next"}),
            json!({"command":"previous"}),
            json!({"command":"repeat"}),
            json!({"command":"ended"}),
            json!({"command":"lyricOffset","providerId":"test","kind":"music","id":1,"offsetMs":100,"compact":true}),
            json!({"command":"lyricSource","providerId":"test","kind":"music","id":1,"source":{"providerId":"lyrics","kind":"music","id":"selected"},"compact":true}),
        ] {
            let result = q.command(&command).unwrap();
            assert!(Arc::ptr_eq(&q.tracks, &retained.tracks), "after {command}");
            assert!(Arc::ptr_eq(&q.order, &retained.order), "after {command}");
            assert_eq!(retained.stored(0).unwrap(), retained_storage);
            if command["command"] != "snapshot" {
                assert!(result.get("tracks").is_none());
                assert!(result.to_string().len() < 512);
            }
        }
        assert_eq!(q.tracks[1]["artwork"], "file:///override.png");
        assert_eq!(q.lyric_offset(&json!("test"), &json!(1)), 100);
        assert_eq!(retained.lyric_offset(&json!("test"), &json!(1)), 0);
        q.command(&json!({"command":"shuffle"})).unwrap();
        assert!(Arc::ptr_eq(&q.tracks, &retained.tracks));
        assert!(!Arc::ptr_eq(&q.order, &retained.order));
        assert_eq!(retained.stored(0).unwrap(), retained_storage);
    }

    #[test]
    fn editing_a_shared_candidate_never_mutates_retained_queue_contents() {
        let mut original = queue();
        original
            .command(&json!({"command":"artwork","providerId":"test","kind":"music","id":1,"artwork":"first"}))
            .unwrap();
        let stored = original.stored(42).unwrap();
        for command in [
            json!({"command":"insert","track":{"providerId":"test","kind":"music","id":99}}),
            json!({"command":"appendPlay","track":{"providerId":"test","kind":"music","id":99}}),
            json!({"command":"remove","index":1}),
            json!({"command":"move","index":1,"to":0}),
            json!({"command":"replace","tracks":[{"providerId":"test","kind":"music","id":99}]}),
            json!({"command":"clear"}),
            json!({"command":"artwork","providerId":"test","kind":"music","id":1,"artwork":"second"}),
            json!({"command":"artworkReset","providerId":"test","kind":"music","id":1}),
        ] {
            let mut candidate = original.clone();
            candidate.command(&command).unwrap();
            assert_eq!(original.stored(42).unwrap(), stored, "after {command}");
            assert_ne!(candidate.stored(42).unwrap(), stored, "after {command}");
        }
    }

    #[test]
    fn compact_metadata_responses_preserve_full_response_state_and_storage() {
        for command in [
            json!({"command":"lyricOffset","providerId":"test","kind":"music","id":1,"offsetMs":-600}),
            json!({"command":"lyricSource","providerId":"test","kind":"music","id":1,"source":{"providerId":"lyrics","kind":"music","id":"selected"}}),
        ] {
            let mut full = queue();
            let mut compact = full.clone();
            let expected = full.command(&command).unwrap();
            let mut input = command.clone();
            input["compact"] = json!(true);
            let result = compact.command(&input).unwrap();
            for (field, value) in result.as_object().unwrap() {
                assert_eq!(&expected[field], value);
            }
            assert!(expected["tracks"].is_array());
            assert!(result.get("tracks").is_none());
            assert_eq!(full.stored(42).unwrap(), compact.stored(42).unwrap());
        }
    }

    #[test]
    fn borrowed_storage_is_byte_equivalent_to_snapshot_projection() {
        let mut queue = Queue::default();
        for command in [
            json!({"command":"replace","tracks":[{"providerId":"test","kind":"music","id":1,"title":"歌曲"},{"providerId":"test","kind":"music","id":"1"}]}),
            json!({"command":"lyricOffset","providerId":"test","kind":"music","id":1,"offsetMs":-600}),
            json!({"command":"artwork","providerId":"test","kind":"music","id":1,"artwork":"file:///cover.png"}),
            json!({"command":"lyricSource","providerId":"test","kind":"music","id":1,"source":{"providerId":"lyrics","kind":"music","id":"translation"}}),
            json!({"command":"shuffle"}),
            json!({"command":"repeat"}),
            json!({"command":"play","index":1}),
            json!({"command":"clear"}),
        ] {
            queue.command(&command).unwrap();
            let state = queue.command(&json!({"command":"snapshot"})).unwrap();
            let previous = json!({"version":2,"queue":state["tracks"],"index":state["index"],
                "loopMode":state["loopMode"],"shuffle":state["shuffle"],"positionMs":12345,
                "lyricSources":state["lyricSources"],"lyricOffsets":state["lyricOffsets"],"artworkOverrides":state["artworkOverrides"]});
            assert_eq!(queue.stored(12345).unwrap(), previous.to_string());
        }
    }

    #[test]
    fn restore_allows_opt_in_autoplay_for_local_online_and_mixed_queues() {
        let mut q = Queue::default();
        let local =
            json!({"providerId":"__local_library__","kind":"music","id":"track","assetId":"asset"});
        let online = json!({"providerId":"test","kind":"music","id":1});
        for (tracks, index, allowed, from_start) in [
            (vec![], 0, false, false),
            (vec![local.clone()], 0, true, true),
            (vec![online.clone(), local.clone()], 0, true, false),
            (vec![online.clone(), local.clone()], 1, true, true),
            (vec![online], 0, true, false),
        ] {
            let state = q
                .command(&json!({"command":"restore", "tracks":tracks, "index":index}))
                .unwrap();
            assert_eq!(state["startupAutoplayAllowed"], allowed);
            assert_eq!(state["resumeFromStart"], from_start);
            assert_eq!(state["action"], "none");
            assert_eq!(state["tracks"], json!(tracks));
        }
    }

    #[test]
    fn insert_waits_for_completion_and_preserves_playback_order() {
        for shuffle in [false, true] {
            for current in [0, 1, 3] {
                let mut q = queue();
                q.command(&json!({"command":"play","index":current}))
                    .unwrap();
                if shuffle {
                    q.command(&json!({"command":"shuffle"})).unwrap();
                }
                let original_order = q.order.clone();
                let at = current + 1;
                let inserted = q
                    .command(
                        &json!({"command":"insert","track":{"providerId":"test","kind":"music","id":99}}),
                    )
                    .unwrap();
                assert_eq!(inserted["action"], "none");
                assert_eq!(inserted["index"], current);
                assert_eq!(inserted["nextIndex"], at);
                assert_eq!(inserted["tracks"][current]["id"], current);
                assert_eq!(q.next_track().unwrap()["id"], 99);
                let remaining: Vec<_> = q
                    .order
                    .iter()
                    .copied()
                    .filter(|i| *i != at)
                    .map(|i| if i > at { i - 1 } else { i })
                    .collect();
                assert_eq!(&remaining, original_order.as_ref());
                let ended = q.command(&json!({"command":"ended"})).unwrap();
                assert_eq!(ended["action"], "play");
                assert_eq!(ended["index"], at);
            }
        }
    }

    #[test]
    fn repeated_insert_plays_latest_request_next() {
        let mut q = queue();
        for id in [98, 99] {
            assert_eq!(
                q.command(&json!({"command":"insert","track":{"providerId":"test","kind":"music","id":id}}))
                    .unwrap()["action"],
                "none"
            );
        }
        for id in [99, 98, 2] {
            q.command(&json!({"command":"ended"})).unwrap();
            assert_eq!(q.tracks[q.index.unwrap()]["id"], id);
        }
    }

    #[test]
    fn empty_insert_and_append_play_still_start_playback() {
        let mut q = Queue::default();
        let first = q
            .command(
                &json!({"command":"insert","track":{"providerId":"test","kind":"music","id":98}}),
            )
            .unwrap();
        assert_eq!(first["action"], "play");
        assert_eq!(first["index"], 0);
        let appended = q
            .command(&json!({"command":"appendPlay","track":{"providerId":"test","kind":"music","id":99}}))
            .unwrap();
        assert_eq!(appended["action"], "play");
        assert_eq!(appended["index"], 1);
        assert_eq!(appended["tracks"][1]["id"], 99);
    }

    #[test]
    fn lyric_source_survives_restore_and_resets_without_playback_changes() {
        let mut q = queue();
        let source = json!({"providerId":"lyrics","kind":"music","id":"selected"});
        let changed = q
            .command(&json!({"command":"lyricSource","providerId":"test","kind":"music","id":1,"source":source}))
            .unwrap();
        assert_eq!(changed["action"], "none");
        assert_eq!(changed["index"], 1);
        let mut restored = Queue::default();
        restored.command(&json!({"command":"restore","tracks":changed["tracks"],"lyricSources":changed["lyricSources"]})).unwrap();
        assert_eq!(
            restored
                .command(
                    &json!({"command":"lyricSourceGet","providerId":"test","kind":"music","id":1})
                )
                .unwrap()["source"],
            source
        );
        assert!(
            restored
                .command(
                    &json!({"command":"lyricSourceGet","providerId":"other","kind":"music","id":1})
                )
                .unwrap()["source"]
                .is_null()
        );
        assert!(
            restored
                .command(
                    &json!({"command":"lyricSourceGet","providerId":"test","kind":"music","id":"1"})
                )
                .unwrap()["source"]
                .is_null()
        );
        restored
            .command(&json!({"command":"lyricSource","providerId":"test","kind":"music","id":1,"source":null}))
            .unwrap();
        assert!(
            restored
                .command(
                    &json!({"command":"lyricSourceGet","providerId":"test","kind":"music","id":1})
                )
                .unwrap()["source"]
                .is_null()
        );
    }

    #[test]
    fn artwork_reset_restores_original_after_repeated_edits_and_restart() {
        let mut q = Queue::default();
        q.command(&json!({"command":"replace","tracks":[{"providerId":"test","kind":"music","id":1,"artwork":"original"}]})).unwrap();
        q.command(&json!({"command":"artwork","providerId":"test","kind":"music","id":1,"artwork":"first"}))
            .unwrap();
        let changed = q
            .command(&json!({"command":"artwork","providerId":"test","kind":"music","id":1,"artwork":"second"}))
            .unwrap();
        let mut restored = Queue::default();
        restored.command(&json!({"command":"restore","tracks":changed["tracks"],"artworkOverrides":changed["artworkOverrides"]})).unwrap();
        let reset = restored
            .command(&json!({"command":"artworkReset","providerId":"test","kind":"music","id":1}))
            .unwrap();
        assert_eq!(reset["tracks"][0]["artwork"], "original");
        assert_eq!(reset["artworkOverrides"], json!([]));
        assert_eq!(reset["action"], "none");
    }
    #[test]
    fn lyric_offsets_follow_song_identity_restore_and_reset() {
        let mut q = queue();
        let changed = q
            .command(&json!({"command":"lyricOffset","providerId":"test","kind":"music","id":1,"offsetMs":-600}))
            .unwrap();
        assert_eq!(changed["lyricOffsetMs"], -600);
        assert_eq!(changed["action"], "none");
        assert_eq!(
            q.command(&json!({"command":"next"})).unwrap()["lyricOffsetMs"],
            0
        );
        assert_eq!(
            q.command(&json!({"command":"play","index":1})).unwrap()["lyricOffsetMs"],
            -600
        );
        let mut restored = Queue::default();
        restored
            .command(
                &json!({"command":"restore","tracks":[],"lyricOffsets":changed["lyricOffsets"]}),
            )
            .unwrap();
        let replaced = restored
            .command(&json!({"command":"replace","tracks":changed["tracks"],"index":1}))
            .unwrap();
        assert_eq!(replaced["lyricOffsetMs"], -600);
        assert_eq!(
            restored
                .command(
                    &json!({"command":"lyricOffsetGet","providerId":"other","kind":"music","id":1})
                )
                .unwrap()["offsetMs"],
            0
        );
        assert_eq!(
            restored
                .command(
                    &json!({"command":"lyricOffsetGet","providerId":"test","kind":"music","id":"1"})
                )
                .unwrap()["offsetMs"],
            0
        );
        let reset = restored
            .command(&json!({"command":"lyricOffset","providerId":"test","kind":"music","id":1,"offsetMs":0}))
            .unwrap();
        assert_eq!(reset["lyricOffsetMs"], 0);
        assert_eq!(reset["lyricOffsets"], json!([]));
    }
    #[test]
    fn artwork_updates_identity_without_restarting_or_changing_order() {
        let mut q = queue();
        let before = q.command(&json!({"command":"snapshot"})).unwrap();
        let updated = q.command(&json!({"command":"artwork","providerId":"test","kind":"music","id":1,"artwork":"https://example.test/cover.jpg"})).unwrap();
        assert_eq!(updated["action"], "none");
        assert_eq!(updated["index"], before["index"]);
        assert_eq!(
            updated["tracks"][1]["artwork"],
            "https://example.test/cover.jpg"
        );
        assert!(updated["tracks"][0]["artwork"].is_null());
        let mut restored = Queue::default();
        restored.command(&json!({"command":"restore","tracks":[],"artworkOverrides":updated["artworkOverrides"]})).unwrap();
        let replaced = restored
            .command(&json!({"command":"replace","tracks":before["tracks"]}))
            .unwrap();
        assert_eq!(
            replaced["tracks"][1]["artwork"],
            "https://example.test/cover.jpg"
        );
        let other = restored.command(&json!({"command":"replace","tracks":[{"providerId":"other","kind":"music","id":1},{"providerId":"test","kind":"music","id":"1"}]})).unwrap();
        assert!(other["tracks"][0]["artwork"].is_null());
        assert!(other["tracks"][1]["artwork"].is_null());
    }
    #[test]
    fn local_restore_rejects_contamination_atomically() {
        let local =
            json!({"providerId":"__local_library__","kind":"music","id":"track","assetId":"asset"});
        let remote = json!({"providerId":"online","kind":"music","id":"remote"});
        let mut q = queue();
        let before = q.snapshot("none", true);
        for tracks in [
            json!([remote]),
            json!([local, remote]),
            json!([{"providerId":"__local_library__","kind":"music","id":"track"}]),
            json!([{"providerId":"__local_library__","kind":"music","id":"","assetId":"asset"}]),
            json!([{"providerId":"__local_library__","kind":"music","id":"track","assetId":42}]),
        ] {
            assert!(q.command(&json!({"command":"restoreLocal","tracks":tracks,"shuffle":true,"loopMode":"one"})).is_err());
            assert_eq!(q.snapshot("none", true), before);
        }
        let restored = q
            .command(
                &json!({"command":"restoreLocal","tracks":[local],"loopMode":"all","shuffle":true}),
            )
            .unwrap();
        assert_eq!(restored["action"], "none");
        assert_eq!(restored["startupAutoplayAllowed"], true);
        assert_eq!(restored["resumeFromStart"], true);
        assert_eq!(restored["loopMode"], "all");
        assert_eq!(restored["shuffle"], true);
        let empty = q
            .command(&json!({"command":"restoreLocal","tracks":[]}))
            .unwrap();
        assert_eq!(empty["index"], -1);
        assert_eq!(empty["action"], "none");
    }

    fn queue() -> Queue {
        let mut q = Queue::default();
        q.command(&json!({"command":"replace","tracks":(0..4).map(|id| json!({"providerId":"test","kind":"music","id":id})).collect::<Vec<_>>(),"index":1})).unwrap();
        q
    }
    #[test]
    fn move_remove_and_restore_keep_current_identity() {
        let mut q = queue();
        let moved = q
            .command(&json!({"command":"move","index":3,"to":0}))
            .unwrap();
        assert_eq!(moved["index"], 2);
        assert_eq!(moved["tracks"][2]["id"], 1);
        let removed = q.command(&json!({"command":"remove","index":2})).unwrap();
        assert_eq!(removed["action"], "play");
        assert_eq!(removed["tracks"][2]["id"], 2);
    }
    #[test]
    fn previous_ignores_position_and_follows_order_in_every_mode() {
        for position in [0, 2999, 3000, 3001, 4000, 120_000] {
            for repeat in 0..=2 {
                for shuffle in [false, true] {
                    let mut q = queue();
                    q.repeat = repeat;
                    q.shuffle = shuffle;
                    q.rebuild().unwrap();
                    q.index = Some(q.order[2]);
                    let expected = q.order[1];
                    let result = q
                        .command(&json!({"command":"previous","positionMs":position}))
                        .unwrap();
                    assert_eq!(result["action"], "play");
                    assert_eq!(result["index"], expected);

                    q.index = Some(q.order[0]);
                    let result = q
                        .command(&json!({"command":"previous","positionMs":position}))
                        .unwrap();
                    if repeat == 2 {
                        assert_eq!(result["action"], "play");
                        assert_eq!(result["index"], *q.order.last().unwrap());
                    } else {
                        assert_eq!(result["action"], "seekStart");
                        assert_eq!(result["index"], q.order[0]);
                    }
                }
            }
        }
        let result = Queue::default()
            .command(&json!({"command":"previous","positionMs":4000}))
            .unwrap();
        assert_eq!(result["action"], "none");
        assert_eq!(result["index"], -1);
    }
    #[test]
    fn queue_completion_stops_without_discarding_selection_or_tracks() {
        for provider_id in ["__local_library__", "test"] {
            for count in [1, 4] {
                for shuffled in [false, true] {
                    let tracks: Vec<_> = (0..count)
                        .map(|id| json!({"providerId":provider_id,"kind":"music","id":id}))
                        .collect();
                    let mut q = Queue::default();
                    q.command(&json!({"command":"replace","tracks":tracks}))
                        .unwrap();
                    if shuffled {
                        q.command(&json!({"command":"shuffle"})).unwrap();
                    }
                    let last = *q.order.last().unwrap();
                    q.command(&json!({"command":"play","index":last})).unwrap();
                    let ended = q.command(&json!({"command":"ended"})).unwrap();
                    assert_eq!(ended["action"], "stop");
                    assert_eq!(ended["resumePositionMs"], 0);
                    assert_eq!(ended["index"], last);
                    assert_eq!(ended["loopMode"], "off");
                    assert!(ended["nextIndex"].is_null());
                    assert_eq!(
                        q.command(&json!({"command":"snapshot"})).unwrap()["tracks"],
                        json!(tracks)
                    );
                    let next = q.command(&json!({"command":"next"})).unwrap();
                    assert_eq!(next["action"], "play");
                    assert_eq!(next["index"], q.order[0]);
                }
            }
        }
        assert_eq!(
            Queue::default()
                .command(&json!({"command":"ended"}))
                .unwrap()["action"],
            "none"
        );
    }

    #[test]
    fn repeat_end_previous_and_shuffle() {
        let mut q = queue();
        q.command(&json!({"command":"play","index":3})).unwrap();
        assert_eq!(
            q.command(&json!({"command":"ended"})).unwrap()["action"],
            "stop"
        );
        assert_eq!(q.command(&json!({"command":"next"})).unwrap()["index"], 0);
        assert_eq!(
            q.command(&json!({"command":"previous","positionMs":4000}))
                .unwrap()["action"],
            "seekStart"
        );
        q.command(&json!({"command":"repeat"})).unwrap();
        assert_eq!(
            q.command(&json!({"command":"previous"})).unwrap()["index"],
            3
        );
        q.command(&json!({"command":"repeat"})).unwrap();
        assert_eq!(
            q.command(&json!({"command":"ended"})).unwrap()["action"],
            "repeat"
        );
        q.command(&json!({"command":"shuffle"})).unwrap();
        assert_eq!(q.order[0], 3);
        assert_eq!(
            q.order
                .iter()
                .collect::<std::collections::HashSet<_>>()
                .len(),
            4
        );
    }
}

#[cfg(test)]
#[path = "playback_queue_position_tests.rs"]
mod position_tests;
