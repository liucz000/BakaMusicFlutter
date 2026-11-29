//! Port of BakaMusic/src/common/music-identity.ts (display/copy/navigation).
use serde_json::{Map, Value, json};
use std::sync::LazyLock;

fn text(v: &Value) -> Option<String> {
    let s = match v {
        Value::Null => return None,
        Value::String(s) => s.clone(),
        Value::Object(_) => "[object Object]".into(),
        Value::Array(a) => a
            .iter()
            .map(|v| text(v).unwrap_or_default())
            .collect::<Vec<_>>()
            .join(","),
        _ => v.to_string(),
    };
    let s = s.trim();
    (!s.is_empty()).then(|| s.to_owned())
}
fn pick(v: &Value, keys: &[&str]) -> Option<String> {
    keys.iter().find_map(|k| text(&v[*k]))
}
fn typed_id(v: &Value, keys: &[&str]) -> Option<Value> {
    keys.iter().find_map(|key| {
        baka_core::plugin_contract::EntityId::try_from(v[*key].clone())
            .ok()
            .map(Value::from)
    })
}
fn put(m: &mut Map<String, Value>, k: &str, v: &Option<String>) {
    if let Some(v) = v {
        m.insert(k.into(), json!(v));
    }
}
fn pairs(id: &Option<String>, mid: &Option<String>) -> String {
    let mut p = vec![];
    if let Some(id) = id {
        p.push(format!("id: {id}"));
    }
    if let Some(mid) = mid
        && Some(mid) != id.as_ref()
    {
        p.push(format!("mid: {mid}"));
    }
    p.join(", ")
}
fn label(name: &str, pairs: &str) -> String {
    if pairs.is_empty() {
        name.into()
    } else {
        format!("{name} ({pairs})")
    }
}
const TOP_ID: &[&str] = &[
    "artistId",
    "artistid",
    "artist_id",
    "singerId",
    "singerid",
    "singer_id",
    "singerID",
];
const TOP_MID: &[&str] = &[
    "artistMid",
    "artistmid",
    "singerMID",
    "singerMid",
    "singermid",
    "singer_mid",
];
#[derive(Clone, Default)]
struct Artist {
    reference: Map<String, Value>,
    name: Option<String>,
    id: Option<String>,
    entity_id: Option<Value>,
    mid: Option<String>,
    avatar: Option<String>,
}
fn singer(v: &Value) -> Option<Artist> {
    if v.is_string() || v.is_number() {
        return text(v).map(|name| Artist {
            name: Some(name),
            ..Default::default()
        });
    }
    if !v.is_object() {
        return None;
    }
    let a = Artist {
        reference: v.as_object().cloned().unwrap_or_default(),
        entity_id: typed_id(
            v,
            &[
                "id",
                "singerid",
                "singerId",
                "singer_id",
                "singerID",
                "artistId",
                "artistid",
                "artist_id",
                "author_id",
                "authorId",
            ],
        ),
        name: pick(
            v,
            &["name", "singerName", "artist", "author_name", "authorName"],
        ),
        id: pick(
            v,
            &[
                "id",
                "singerid",
                "singerId",
                "singer_id",
                "singerID",
                "artistId",
                "artistid",
                "artist_id",
                "author_id",
                "authorId",
            ],
        ),
        mid: pick(
            v,
            &[
                "mid",
                "pmid",
                "singerMID",
                "singerMid",
                "singermid",
                "singer_mid",
                "artistMid",
                "artistmid",
            ],
        ),
        avatar: pick(
            v,
            &[
                "artwork",
                "avatar",
                "img",
                "picUrl",
                "img1v1Url",
                "singerPic",
                "artistPic",
                "face",
                "pic",
                "cover",
                "headPic",
            ],
        ),
    };
    (a.name.is_some() || a.id.is_some() || a.mid.is_some()).then_some(a)
}
static SPLIT: LazyLock<regex::Regex> = LazyLock::new(|| {
    regex::Regex::new(r"(?i)\s*[&＆+,，、/／]\s*|\s+[·•]\s+|\s+(?:feat|ft)(?:\.\s*|\s+)").unwrap()
});
fn split(v: &Option<String>) -> Vec<String> {
    SPLIT
        .split(v.as_deref().unwrap_or(""))
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .collect()
}
fn artists(v: &Value) -> Vec<Artist> {
    let mut a: Vec<_> = [
        "singerList",
        "artists",
        "ar",
        "singer",
        "singers",
        "authors",
    ]
    .iter()
    .find_map(|k| v[*k].as_array().filter(|a| !a.is_empty()))
    .map(|list| list.iter().filter_map(singer).collect())
    .unwrap_or_default();
    if a.is_empty() {
        let first = Artist {
            reference: Map::new(),
            name: text(&v["artist"]),
            id: pick(v, TOP_ID),
            entity_id: typed_id(v, TOP_ID),
            mid: pick(v, TOP_MID),
            avatar: pick(v, &["artistArtwork", "artistAvatar", "artistPic", "singerPic"]),
        };
        if first.name.is_some() || first.id.is_some() || first.mid.is_some() {
            a.push(first);
        }
    } else if !a.iter().any(|a| a.id.is_some() || a.mid.is_some()) {
        a[0].id = pick(v, TOP_ID);
        a[0].entity_id = typed_id(v, TOP_ID);
        a[0].mid = pick(v, TOP_MID);
    }
    if a.len() == 1 {
        let first = &a[0];
        if SPLIT.is_match(first.name.as_deref().unwrap_or(""))
            || SPLIT.is_match(first.id.as_deref().unwrap_or(""))
        {
            let names = split(&first.name);
            let ids = split(&first.id);
            let count = names.len().max(ids.len());
            if count > 1 {
                return (0..count)
                    .map(|i| Artist {
                        reference: Map::new(),
                        name: names.get(i).cloned(),
                        id: ids.get(i).cloned(),
                        entity_id: ids.get(i).cloned().map(Value::String),
                        mid: if i == 0 { first.mid.clone() } else { None },
                        avatar: if i == 0 { first.avatar.clone() } else { None },
                    })
                    .collect();
            }
        }
    }
    a
}
fn artist_row(a: &Artist) -> Value {
    let mut m = Map::new();
    put(&mut m, "name", &a.name);
    put(&mut m, "artistId", &a.id);
    if a.mid != a.id {
        put(&mut m, "artistMid", &a.mid);
    }
    Value::Object(m)
}
fn qq_mid(v: &str) -> bool {
    v.chars().count() >= 8 && v.chars().any(|c| c.is_ascii_alphabetic())
}
fn truthy(v: &Value) -> bool {
    match v {
        Value::Null => false,
        Value::Bool(b) => *b,
        Value::String(s) => !s.is_empty(),
        Value::Number(n) => n.as_f64() != Some(0.0),
        _ => true,
    }
}

pub fn metadata(v: &Value) -> Value {
    let provider_id = match &v["providerId"] {
        Value::String(s) => s.clone(),
        Value::Null => String::new(),
        x => text(x).unwrap_or_default(),
    };
    // The host supplies the installed plugin's name separately from its opaque
    // registry ID. Copies are public metadata; navigation must retain the ID.
    let display_name = text(&v["providerName"]).unwrap_or_else(|| provider_id.clone());
    let navigable = !provider_id.trim().is_empty() && provider_id != "本地";
    let id = pick(v, &["id", "songid", "songId"]);
    let mid = pick(v, &["songmid", "songMid", "mid", "media_mid", "mediaMid"]);
    let hash = pick(v, &["hash", "FileHash", "fileHash"]);
    let copyright = pick(
        v,
        &["copyrightId", "copyright_id", "contentId", "content_id"],
    );
    let mut song = Map::new();
    song.insert("providerId".into(), json!(provider_id));
    if display_name != provider_id {
        song.insert("providerName".into(), json!(display_name));
    }
    put(&mut song, "name", &text(&v["title"]));
    put(&mut song, "id", &id);
    put(&mut song, "mid", &mid);
    put(&mut song, "hash", &hash);
    put(&mut song, "copyrightId", &copyright);
    let mut p = pairs(&id, &mid);
    for (key, val) in [("hash", &hash), ("copyrightId", &copyright)] {
        if let Some(val) = val
            && Some(val) != id.as_ref()
        {
            if !p.is_empty() {
                p.push_str(", ");
            }
            p.push_str(&format!("{key}: {val}"));
        }
    }
    let song_title = label(
        &format!(
            "ID: {}",
            text(&json!(display_name)).unwrap_or("unknown".into())
        ),
        &p,
    );
    let a = artists(v);
    let joined = a
        .iter()
        .filter_map(|a| a.name.as_deref())
        .collect::<Vec<_>>()
        .join(", ");
    let name = text(&v["artist"]).unwrap_or(joined);
    let artist_title = if let Some(first) = a.first() {
        label(
            if name.is_empty() {
                "未知作者"
            } else {
                &name
            },
            &pairs(&first.id, &first.mid),
        )
    } else {
        "未知作者".into()
    };
    let artist_copy = if a.is_empty() {
        String::new()
    } else if a.iter().any(|a| a.id.is_some() || a.mid.is_some()) {
        let mut copy = Map::new();
        copy.insert("providerId".into(), json!(provider_id));
        if display_name != provider_id {
            copy.insert("providerName".into(), json!(display_name));
        }
        copy.insert(
            "artists".into(),
            json!(a.iter().map(artist_row).collect::<Vec<_>>()),
        );
        Value::Object(copy).to_string()
    } else {
        name
    };
    let children: Vec<_> = a.iter().filter_map(|a| {
        let id = a.id.as_ref().or(a.mid.as_ref())?;
        if !navigable { return None; }
        let mid = a.mid.clone().or_else(|| a.id.clone().filter(|s| qq_mid(s)));
        let mut avatar = a.avatar.clone().filter(|s| !s.contains("5639395138885805"));
        if avatar.is_none() && provider_id.to_lowercase().contains("qq") && let Some(mid) = mid.as_ref().filter(|s| qq_mid(s)) { avatar = Some(format!("https://y.gtimg.cn/music/photo_new/T001R500x500M000{mid}.jpg")); }
        let mut entity = Value::Object(a.reference.clone());
        // Retain provider reference fields, while the track owns routing identity.
        entity.as_object_mut().unwrap().remove("platform");
        entity["type"] = json!("artist");
        for (key, value) in json!({"id":a.entity_id.clone().unwrap_or_else(|| json!(id)),"kind":"artist","name":a.name.as_deref().unwrap_or(""),"providerId":provider_id.trim(),"avatar":avatar.unwrap_or_default()}).as_object().unwrap() {
            entity[key] = value.clone();
        }
        if let Some(mid) = mid { entity["singerMID"] = json!(mid); entity["mid"] = json!(mid); }
        let mut copy = Map::new(); copy.insert("providerId".into(),json!(provider_id)); if display_name != provider_id { copy.insert("providerName".into(),json!(display_name)); } copy.insert("name".into(),json!(a.name.as_deref().unwrap_or(""))); put(&mut copy,"artistId",&a.id); if a.mid != a.id { put(&mut copy,"artistMid",&a.mid); }
        Some(json!({"title":label(a.name.as_deref().unwrap_or("未知作者"),&pairs(&a.id,&a.mid)),"copy":Value::Object(copy).to_string(),"entity":entity}))
    }).collect();
    let album_id =
        pick(v, &["albumid", "albumId", "album_id", "AlbumID"]).or_else(|| text(&v["album"]["id"]));
    let album_entity_id = typed_id(v, &["albumid", "albumId", "album_id", "AlbumID"])
        .or_else(|| typed_id(&v["album"], &["id"]));
    let album_mid =
        pick(v, &["albummid", "albumMid", "album_mid"]).or_else(|| text(&v["album"]["mid"]));
    let album_name = v["album"]
        .as_str()
        .and_then(|s| text(&json!(s)))
        .or_else(|| pick(&v["album"], &["name", "title"]));
    let album_copy = if album_id.is_none() && album_mid.is_none() {
        album_name.clone().unwrap_or_default()
    } else {
        let mut m = Map::new();
        m.insert("providerId".into(), json!(provider_id));
        if display_name != provider_id {
            m.insert("providerName".into(), json!(display_name));
        }
        put(&mut m, "album", &album_name);
        put(&mut m, "albumId", &album_id);
        put(&mut m, "albumMid", &album_mid);
        Value::Object(m).to_string()
    };
    let album_entity = album_id.as_ref().or(album_mid.as_ref()).filter(|_| navigable).map(|id| {
        let mut m = json!({"id":album_entity_id.clone().unwrap_or_else(|| json!(id)),"kind":"album","providerId":provider_id.trim(),"title":album_name.as_deref().unwrap_or(""),"description":""});
        if let Some(s) = text(&v["artist"]) { m["artist"] = json!(s); }
        if let Some(s) = text(&v["artwork"]) { m["artwork"] = json!(s); }
        if let Some(mid) = &album_mid { m["albumMID"] = json!(mid); m["albummid"] = json!(mid); }
        if let Some(id) = &album_id { m["albumId"] = album_entity_id.clone().unwrap_or_else(|| json!(id)); } m
    });
    json!({"song":{"title":song_title,"copy":Value::Object(song).to_string()},"artist":{"title":format!("作者: {artist_title}"),"copy":artist_copy,"children":children},"album":{"title":format!("专辑: {}",label(album_name.as_deref().unwrap_or("未知专辑"),&pairs(&album_id,&album_mid))),"copy":album_copy,"visible":truthy(&v["album"]),"entity":album_entity}})
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn plugin_name_labels_copies_without_changing_navigation_identity() {
        let track = json!({
            "providerId":"registry-id", "providerName":" 网易云音乐 ",
            "id":287398, "title":"我不难过",
            "singerList":[{"id":8326,"name":"孙燕姿"}],
            "album":"未完成", "albumId":100
        });
        let result = metadata(&track);
        assert_eq!(result["song"]["title"], "ID: 网易云音乐 (id: 287398)");
        for copy in [
            &result["song"]["copy"],
            &result["artist"]["copy"],
            &result["artist"]["children"][0]["copy"],
            &result["album"]["copy"],
        ] {
            let value: Value = serde_json::from_str(copy.as_str().unwrap()).unwrap();
            assert_eq!(value["providerId"], "registry-id");
        }
        assert_eq!(
            result["artist"]["children"][0]["entity"]["providerId"],
            "registry-id"
        );
        assert_eq!(result["album"]["entity"]["providerId"], "registry-id");
        for name in [Value::Null, json!("  ")] {
            let mut legacy = track.clone();
            legacy["providerName"] = name;
            assert_eq!(
                metadata(&legacy)["song"]["title"],
                "ID: registry-id (id: 287398)"
            );
        }
        assert_eq!(track["id"], 287398);
    }

    #[test]
    fn desktop_identity_parity() {
        let cases: Value =
            serde_json::from_str(include_str!("../tests/music_identity_parity.json")).unwrap();
        for (index, case) in cases.as_array().unwrap().iter().enumerate() {
            let mut actual = metadata(&case["input"]);
            // Navigation now retains opaque provider artist reference fields.
            // The desktop fixture still locks every original display/copy field.
            for (child, expected) in actual["artist"]["children"]
                .as_array_mut().unwrap().iter_mut()
                .zip(case["expected"]["artist"]["children"].as_array().unwrap())
            {
                child["entity"].as_object_mut().unwrap().retain(|key, _| {
                    expected["entity"].as_object().unwrap().contains_key(key)
                });
            }
            assert_eq!(
                actual,
                case["expected"],
                "desktop case {index}: {}",
                case["input"]
            );
        }
    }

    #[test]
    fn artist_navigation_preserves_canonical_artwork_and_provider_reference() {
        let track = json!({"id": 99, "providerId": "owner", "artwork": "song-cover",
            "artists": [{"id": 7, "name": "Singer", "artwork": "artist-cover",
                "providerId": "other", "platform": "other", "kind": "music", "type": "music",
                "token": {"source": "opaque"}}]});
        let result = metadata(&track);
        let artist = &result["artist"]["children"][0]["entity"];
        assert_eq!(artist["id"], 7);
        assert_eq!(artist["providerId"], "owner");
        assert_eq!(artist["kind"], "artist");
        assert_eq!(artist["type"], "artist");
        assert!(artist.get("platform").is_none());
        assert_eq!(artist["artwork"], "artist-cover");
        assert_eq!(artist["avatar"], "artist-cover");
        assert_eq!(artist["token"], json!({"source": "opaque"}));
        let top = metadata(&json!({"id":99,"providerId":"owner","artist":"Singer",
            "artistId":7,"artistPic":"artist-cover","artwork":"song-cover"}));
        assert_eq!(top["artist"]["children"][0]["entity"]["avatar"], "artist-cover");
    }
}

/// Only explicit provider-owned sharing metadata can supply a fallback URL.
pub fn fallback_share_url(v: &Value) -> String {
    pick(v, &["shareUrl", "share_url"])
        .filter(|url| {
            reqwest::Url::parse(url)
                .is_ok_and(|u| matches!(u.scheme(), "http" | "https") && u.host_str().is_some())
        })
        .unwrap_or_default()
}

pub fn share_payload(v: &Value, resolved: Option<&str>) -> Value {
    let title = text(&v["title"]);
    let artist = text(&v["artist"]);
    let music_title = match (title, artist) {
        (Some(t), Some(a)) => format!("{t} - {a}"),
        (Some(s), None) | (None, Some(s)) => s,
        _ => match &v["id"] {
            Value::String(s) => s.clone(),
            x => text(x).unwrap_or_default(),
        },
    };
    let url = resolved
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .unwrap_or_else(|| fallback_share_url(v));
    let message = if url.is_empty() {
        music_title.clone()
    } else {
        format!("{music_title}\n{url}")
    };
    let mut result = json!({"message":message,"musicTitle":music_title});
    if !url.is_empty() {
        result["url"] = json!(url);
    }
    result
}

pub async fn resolve_share(host: Option<&baka_plugin_host::PluginHost>, v: &Value) -> Value {
    let resolved = if let Some(host) = host {
        host.call_entry("links.share", &[json!({"entity":v})])
            .await
            .ok()
    } else {
        None
    };
    share_payload(v, resolved.as_ref().and_then(Value::as_str))
}

#[cfg(test)]
mod share_tests {
    use super::*;
    #[test]
    fn sharing_uses_explicit_provider_metadata_and_never_display_names() {
        for provider_id in ["qq", "网易云音乐", "org.bakamusic.wy", "bilibili"] {
            let track = json!({"providerId":provider_id,"id":42,"title":"Song","artist":"Singer"});
            assert!(share_payload(&track, None).get("url").is_none());
            assert_eq!(share_payload(&track, None)["message"], "Song - Singer");
        }
        assert_eq!(
            share_payload(
                &json!({"title":"Song","shareUrl":"https://share.test/raw"}),
                None
            )["url"],
            "https://share.test/raw"
        );
    }
    #[tokio::test]
    async fn plugin_share_resolution_and_fallback() {
        let host = baka_plugin_host::PluginHost::new("test.fixture")
            .await
            .unwrap();
        host.load_v2_script("// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.fixture',sourceId:'fixture.v1',name:'Fixture',author:'Tests',version:'1.0.0',capabilities:[\"links.share\"]},handlers:{links:{share:async ({entity:t}) => {if(t.id===42 && t.token==='keep')return ' https://share.test/42 ';if(t.id===43)throw Error('offline');return {};}}}}").await.unwrap();
        assert_eq!(
            resolve_share(Some(&host), &json!({"id":42,"token":"keep"})).await["url"],
            "https://share.test/42"
        );
        for id in [43, 44] {
            assert_eq!(
                resolve_share(
                    Some(&host),
                    &json!({"providerId":"org.bakamusic.wy","id":id})
                )
                .await["url"],
                Value::Null
            );
        }
        assert_eq!(
            resolve_share(None, &json!({"providerId":"wy","id":1})).await["url"],
            Value::Null
        );
    }
}
