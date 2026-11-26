//! Native positional-call adapter. Only opaque cursor tokens are retained;
//! fetching page N never fetches preceding or subsequent result pages.
use baka_core::{BakaError, Result};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::sync::Mutex;

#[derive(Default)]
pub(crate) struct V2State {
    pub enabled: std::sync::atomic::AtomicBool,
    pub capabilities: Mutex<Vec<String>>,
    account_epoch: std::sync::atomic::AtomicU64,
    cursors: Mutex<HashMap<String, HashMap<u64, Option<String>>>>,
}

pub(crate) struct Call {
    pub capability: String,
    pub request: Value,
    legacy: Option<String>,
    page_key: Option<(String, u64)>,
    account_epoch: u64,
}

impl Call {
    pub fn needs_legacy_metadata(&self) -> bool {
        self.legacy.is_some()
    }
}

impl V2State {
    pub fn prepare(&self, name: &str, args: &[Value], id: &str) -> Result<Call> {
        let account_epoch = self
            .account_epoch
            .load(std::sync::atomic::Ordering::Acquire);
        let arg = |i| args.get(i).cloned().unwrap_or(Value::Null);
        // A single object is the canonical V2 request (including flat search).
        if name.starts_with("v2:")
            || name.contains('.')
            || (name == "search" && args.first().is_some_and(Value::is_object))
        {
            if args.len() > 1 || args.first().is_some_and(|v| !v.is_object()) {
                return Err(BakaError::js(id, "V2 calls require one request object"));
            }
            let capability = name.strip_prefix("v2:").unwrap_or(name).to_owned();
            let mut request = args.first().cloned().unwrap_or(json!({}));
            if is_page(&capability) {
                let object = request.as_object_mut().expect("validated request object");
                object.entry("cursor").or_insert(Value::Null);
                object.entry("limit").or_insert(json!(30));
                if !object["cursor"].is_null() && !object["cursor"].is_string()
                    || object["cursor"]
                        .as_str()
                        .is_some_and(|s| s.is_empty() || s.len() > 2048)
                    || !object["limit"]
                        .as_u64()
                        .is_some_and(|v| (1..=100).contains(&v))
                {
                    return Err(BakaError::js(
                        id,
                        "V2 cursor must be null/string and limit must be 1..100",
                    ));
                }
            }
            return Ok(Call {
                capability,
                request,
                legacy: None,
                page_key: None,
                account_epoch,
            });
        }
        let (capability, mut request, page) = match name {
            "search" => (
                "search",
                json!({"query":arg(0),"kind":args.get(2).unwrap_or(&json!("music")),"context":arg(3)}),
                Some(1),
            ),
            "getMusicInfo" | "getArtistInfo" => ("entities.get", json!({"entity":arg(0)}), None),
            "getCollectionInfo" => ("collections.get", json!({"entity":arg(0)}), None),
            "getAlbumInfo" | "getMusicSheetInfo" | "getArtistWorks" | "getTopListDetail" => (
                "collections.members",
                json!({"entity":arg(0),"kind":args.get(2).unwrap_or(&json!("music"))}),
                Some(1),
            ),
            "getTopLists" => ("discovery.charts", json!({}), None),
            "getTopListTags" => ("discovery.chartTags", json!({}), None),
            "getRecommendSheetTags" => ("discovery.playlistTags", json!({}), None),
            "getRecommendSheetsByTag" => ("discovery.playlists", json!({"tag":arg(0)}), Some(1)),
            "getHotSearch" | "getHotSearches" | "getHotSearchList" | "getHotSearchWords" => {
                ("discovery.hotSearch", json!({}), None)
            }
            "getRecommendations" => ("discovery.recommendations", json!({}), Some(0)),
            "getSimilarMusic" => ("discovery.similar", json!({"entity":arg(0)}), Some(1)),
            "getSearchSuggestions" => {
                ("discovery.searchSuggestions", json!({"query":arg(0)}), None)
            }
            "getDailyRecommendations" => ("discovery.daily", json!({"payload":arg(0)}), None),
            "getMediaSource" => (
                "media.resolve",
                json!({"entity":arg(0),"quality":arg(1)}),
                None,
            ),
            "getMvSource" => (
                "media.video",
                json!({"entity":arg(0),"quality":arg(1)}),
                None,
            ),
            "getAppleMusicKey" | "__amHlsKeyCallback" => {
                ("media.license", json!({"payload":arg(0)}), None)
            }
            "getLyric" => ("lyrics.get", json!({"entity":arg(0)}), None),
            "getMusicComments" => (
                "comments.list",
                json!({"entity":arg(0),"sort":arg(2)}),
                Some(1),
            ),
            "importMusicSheet" | "importMusicItem" | "importAlbum" | "importArtist" => {
                ("links.resolve", json!({"url":arg(0)}), None)
            }
            "getMusicDetailPageUrl" => ("links.share", json!({"entity":arg(0)}), None),
            "recognize" | "recognizeMusic" => {
                ("recognition.identify", json!({"payload":arg(0)}), None)
            }
            "login" => ("auth.login", json!({"payload":arg(0)}), None),
            "handleAuthCallback" | "onAuthCallback" => {
                ("auth.callback", json!({"payload":arg(0)}), None)
            }
            "logout" => ("auth.logout", json!({"payload":arg(0)}), None),
            "getLoginStatus" => ("auth.status", json!({"payload":arg(0)}), None),
            _ => return Err(BakaError::js(id, format!("unsupported V2 entry: {name}"))),
        };
        let mut page_key = None;
        if is_page(capability) {
            let number = page
                .and_then(|i| args.get(i))
                .and_then(Value::as_u64)
                .unwrap_or(1)
                .max(1);
            let key = format!("{name}:{}", serde_json::to_string(&request)?);
            if key.len() > 65536 {
                return Err(BakaError::js(
                    id,
                    "V2 legacy paging identity exceeds 64 KiB",
                ));
            }
            let cursor = if number == 1 {
                None
            } else {
                self.cursors
                    .lock()
                    .unwrap_or_else(|p| p.into_inner())
                    .get(&key)
                    .and_then(|p| p.get(&number))
                    .cloned()
                    .ok_or_else(|| {
                        BakaError::js(
                            id,
                            "V2 page cursor unavailable; request the previous page first",
                        )
                    })?
            };
            if number > 1 && cursor.is_none() {
                return Err(BakaError::js(id, "V2 collection has no next page"));
            }
            request["cursor"] = json!(cursor);
            request["limit"] = json!(30);
            page_key = Some((key, number));
        }
        Ok(Call {
            capability: capability.into(),
            request,
            legacy: Some(name.into()),
            page_key,
            account_epoch,
        })
    }

    pub fn finish(&self, call: Call, mut result: Value, id: &str) -> Result<Value> {
        let auth_succeeded = match call.capability.as_str() {
            "auth.login" | "auth.callback" => {
                result == true
                    || result["authenticated"] == true
                    || result["ok"] == true
                    || result["success"] == true
            }
            "auth.logout" => {
                result.is_null()
                    || result == true
                    || result["authenticated"] == false
                    || result["ok"] == true
                    || result["success"] == true
            }
            _ => false,
        };
        if auth_succeeded
            && result.get("error").is_none_or(Value::is_null)
            && result["ok"] != false
            && result["success"] != false
        {
            let mut cursors = self.cursors.lock().unwrap_or_else(|p| p.into_inner());
            self.account_epoch
                .fetch_add(1, std::sync::atomic::Ordering::AcqRel);
            cursors.clear();
        }
        if !is_page(&call.capability) {
            return Ok(result);
        }
        if !result.is_object()
            || !result.get("items").is_some_and(Value::is_array)
            || !result
                .get("nextCursor")
                .is_some_and(|v| v.is_null() || v.is_string())
            || result.get("total").is_some_and(|v| v.as_u64().is_none())
        {
            return Err(BakaError::js(
                id,
                format!(
                    "{} must return {{items:[],nextCursor:string|null,total?:unsigned integer}}",
                    call.capability
                ),
            ));
        }
        if let Some(next) = result["nextCursor"].as_str() {
            if next.is_empty()
                || next.len() > 2048
                || result["items"].as_array().is_none_or(Vec::is_empty)
                || call.request["cursor"].as_str() == Some(next)
            {
                return Err(BakaError::js(
                    id,
                    "V2 page made no progress or returned an invalid cursor",
                ));
            }
        }
        if result["items"].as_array().unwrap().len()
            > call.request["limit"].as_u64().unwrap_or(30) as usize
        {
            return Err(BakaError::js(id, "V2 page exceeds requested limit"));
        }
        {
            let mut cursors = self.cursors.lock().unwrap_or_else(|p| p.into_inner());
            if call.account_epoch
                != self
                    .account_epoch
                    .load(std::sync::atomic::Ordering::Acquire)
            {
                return Err(BakaError::js(
                    id,
                    "V2 account changed while fetching page; restart from page one",
                ));
            }
            if let Some((key, number)) = call.page_key {
                if cursors.len() >= 32 && !cursors.contains_key(&key) {
                    cursors.clear();
                }
                let pages = cursors.entry(key).or_default();
                // Keep cursors for independent consumers of the same collection.
                // A refreshed branch replaces its immediate successor only.
                if let Some(next) = result["nextCursor"].as_str() {
                    if pages
                        .iter()
                        .any(|(page, token)| *page != number + 1 && token.as_deref() == Some(next))
                    {
                        return Err(BakaError::js(id, "V2 page cursor cycle"));
                    }
                }
                // Bounded metadata even for an endlessly paged provider.
                if pages.len() >= 256 {
                    pages.clear();
                }
                pages.insert(number + 1, result["nextCursor"].as_str().map(str::to_owned));
            }
        }
        if let Some(name) = call.legacy {
            let items = result["items"].clone();
            result["data"] = items.clone();
            result["isEnd"] = json!(result["nextCursor"].is_null());
            if matches!(
                name.as_str(),
                "getAlbumInfo"
                    | "getMusicSheetInfo"
                    | "getTopListDetail"
                    | "getArtistWorks"
                    | "importMusicSheet"
            ) {
                result["musicList"] = items.clone();
            }
            if let Some(entity) = result.get("entity").cloned() {
                result[if name == "getAlbumInfo" {
                    "albumItem"
                } else {
                    "sheetItem"
                }] = entity;
            }
            if name == "getMusicComments" {
                result["comments"] = items;
            }
        }
        Ok(result)
    }
}

fn is_page(cap: &str) -> bool {
    matches!(
        cap,
        "search"
            | "collections.members"
            | "discovery.charts"
            | "discovery.chartTags"
            | "discovery.playlistTags"
            | "discovery.playlists"
            | "discovery.hotSearch"
            | "discovery.recommendations"
            | "discovery.daily"
            | "discovery.similar"
            | "discovery.searchSuggestions"
            | "comments.list"
    )
}
