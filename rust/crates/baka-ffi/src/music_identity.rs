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
    if let Some(mid) = mid {
        if Some(mid) != id.as_ref() {
            p.push(format!("mid: {mid}"));
        }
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
    name: Option<String>,
    id: Option<String>,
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
            name: text(&v["artist"]),
            id: pick(v, TOP_ID),
            mid: pick(v, TOP_MID),
            avatar: None,
        };
        if first.name.is_some() || first.id.is_some() || first.mid.is_some() {
            a.push(first);
        }
    } else if !a.iter().any(|a| a.id.is_some() || a.mid.is_some()) {
        a[0].id = pick(v, TOP_ID);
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
                        name: names.get(i).cloned(),
                        id: ids.get(i).cloned(),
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
    let platform = match &v["platform"] {
        Value::String(s) => s.clone(),
        Value::Null => String::new(),
        x => text(x).unwrap_or_default(),
    };
    // The host supplies the installed plugin's name separately from its opaque
    // registry ID. Copies are public metadata; navigation must retain the ID.
    let display_platform = text(&v["platformName"]).unwrap_or_else(|| platform.clone());
    let navigable = !platform.trim().is_empty() && platform != "本地";
    let id = pick(v, &["id", "songid", "songId"]);
    let mid = pick(v, &["songmid", "songMid", "mid", "media_mid", "mediaMid"]);
    let hash = pick(v, &["hash", "FileHash", "fileHash"]);
    let copyright = pick(
        v,
        &["copyrightId", "copyright_id", "contentId", "content_id"],
    );
    let mut song = Map::new();
    song.insert("platform".into(), json!(display_platform));
    put(&mut song, "name", &text(&v["title"]));
    put(&mut song, "id", &id);
    put(&mut song, "mid", &mid);
    put(&mut song, "hash", &hash);
    put(&mut song, "copyrightId", &copyright);
    let mut p = pairs(&id, &mid);
    for (key, val) in [("hash", &hash), ("copyrightId", &copyright)] {
        if let Some(val) = val {
            if Some(val) != id.as_ref() {
                if !p.is_empty() {
                    p.push_str(", ");
                }
                p.push_str(&format!("{key}: {val}"));
            }
        }
    }
    let song_title = label(
        &format!(
            "ID: {}",
            text(&json!(display_platform)).unwrap_or("unknown".into())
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
        json!({"platform":display_platform,"artists":a.iter().map(artist_row).collect::<Vec<_>>()})
            .to_string()
    } else {
        name
    };
    let children: Vec<_> = a.iter().filter_map(|a| {
        let id = a.id.as_ref().or(a.mid.as_ref())?;
        if !navigable { return None; }
        let mid = a.mid.clone().or_else(|| a.id.clone().filter(|s| qq_mid(s)));
        let mut avatar = a.avatar.clone().filter(|s| !s.contains("5639395138885805"));
        if avatar.is_none() && platform.to_lowercase().contains("qq") { if let Some(mid) = mid.as_ref().filter(|s| qq_mid(s)) { avatar = Some(format!("https://y.gtimg.cn/music/photo_new/T001R500x500M000{mid}.jpg")); } }
        let mut entity = json!({"id":id,"name":a.name.as_deref().unwrap_or(""),"platform":platform.trim(),"avatar":avatar.unwrap_or_default()});
        if let Some(mid) = mid { entity["singerMID"] = json!(mid); entity["mid"] = json!(mid); }
        let mut copy = Map::new(); copy.insert("platform".into(),json!(display_platform)); copy.insert("name".into(),json!(a.name.as_deref().unwrap_or(""))); put(&mut copy,"artistId",&a.id); if a.mid != a.id { put(&mut copy,"artistMid",&a.mid); }
        Some(json!({"title":label(a.name.as_deref().unwrap_or("未知作者"),&pairs(&a.id,&a.mid)),"copy":Value::Object(copy).to_string(),"entity":entity}))
    }).collect();
    let album_id =
        pick(v, &["albumid", "albumId", "album_id", "AlbumID"]).or_else(|| text(&v["album"]["id"]));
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
        m.insert("platform".into(), json!(display_platform));
        put(&mut m, "album", &album_name);
        put(&mut m, "albumId", &album_id);
        put(&mut m, "albumMid", &album_mid);
        Value::Object(m).to_string()
    };
    let album_entity = album_id.as_ref().or(album_mid.as_ref()).filter(|_| navigable).map(|id| {
        let mut m = json!({"id":id,"platform":platform.trim(),"title":album_name.as_deref().unwrap_or(""),"description":""});
        if let Some(s) = text(&v["artist"]) { m["artist"] = json!(s); }
        if let Some(s) = text(&v["artwork"]) { m["artwork"] = json!(s); }
        if let Some(mid) = &album_mid { m["albumMID"] = json!(mid); m["albummid"] = json!(mid); }
        if let Some(id) = &album_id { m["albumId"] = json!(id); } m
    });
    json!({"song":{"title":song_title,"copy":Value::Object(song).to_string()},"artist":{"title":format!("作者: {artist_title}"),"copy":artist_copy,"children":children},"album":{"title":format!("专辑: {}",label(album_name.as_deref().unwrap_or("未知专辑"),&pairs(&album_id,&album_mid))),"copy":album_copy,"visible":truthy(&v["album"]),"entity":album_entity}})
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn plugin_name_labels_copies_without_changing_navigation_identity() {
        let track = json!({
            "platform":"registry-id", "platformName":" 网易云音乐 ",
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
            assert_eq!(value["platform"], "网易云音乐");
            assert!(!copy.as_str().unwrap().contains("registry-id"));
        }
        assert_eq!(
            result["artist"]["children"][0]["entity"]["platform"],
            "registry-id"
        );
        assert_eq!(result["album"]["entity"]["platform"], "registry-id");
        for name in [Value::Null, json!("  ")] {
            let mut legacy = track.clone();
            legacy["platformName"] = name;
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
            assert_eq!(
                metadata(&case["input"]),
                case["expected"],
                "desktop case {index}: {}",
                case["input"]
            );
        }
    }
}

/// Desktop host-side fallback; platform detection deliberately matches desktop.
pub fn fallback_share_url(v: &Value) -> String {
    let platform = text(&v["platform"]).unwrap_or_default();
    let p = platform.to_lowercase();
    let get = |keys: &[&str]| pick(v, keys).unwrap_or_default();
    let (id, prefix) = if p.contains("qq") {
        let mid = get(&["songmid", "mid", "songMid", "media_mid", "mediaMid"]);
        if !mid.is_empty() {
            return format!("https://y.qq.com/n/ryqq/songDetail/{mid}");
        }
        (
            get(&["songid", "songId", "id"]),
            "https://i.y.qq.com/v8/playsong.html?songid=",
        )
    } else if platform.contains("酷我") || p.contains("kuwo") {
        let mut id = get(&["songmid", "mid", "rid", "musicrid", "id"]);
        if id
            .get(..6)
            .is_some_and(|s| s.eq_ignore_ascii_case("MUSIC_"))
        {
            id = id[6..].into();
        }
        (id, "https://www.kuwo.cn/play_detail/")
    } else if platform.contains("酷狗") || p.contains("kugou") {
        let hash = get(&["hash", "FileHash", "fileHash", "id"]);
        if hash.is_empty() {
            return String::new();
        }
        let album = pick(v, &["albumId", "album_id", "albumid", "AlbumID"]).unwrap_or("0".into());
        return format!("https://www.kugou.com/song/#hash={hash}&album_id={album}");
    } else if platform.contains("咪咕") || p.contains("migu") {
        (
            get(&[
                "copyrightId",
                "copyright_id",
                "contentId",
                "content_id",
                "id",
            ]),
            "https://music.migu.cn/v3/music/song/",
        )
    } else if platform.contains("网易") || p.contains("netease") || p.contains("wy") {
        (get(&["songmid", "id"]), "https://music.163.com/#/song?id=")
    } else if platform.contains("汽水") || p.contains("qishui") || p.contains("douyin") {
        (
            get(&["id", "track_id", "trackId"]),
            "https://music.douyin.com/qishui/share/track?track_id=",
        )
    } else if p.contains("bilibili") || platform.contains("B站") || platform.contains("哔哩") {
        let bv = get(&["bvid", "bvId"]);
        if !bv.is_empty() {
            return format!("https://www.bilibili.com/video/{bv}");
        }
        (
            get(&["aid", "avid", "id"]),
            "https://www.bilibili.com/video/av",
        )
    } else {
        return String::new();
    };
    if id.is_empty() {
        String::new()
    } else {
        format!("{prefix}{id}")
    }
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
        host.call_entry("getMusicDetailPageUrl", &[v.clone()])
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
    fn desktop_share_parity() {
        let cases: Value =
            serde_json::from_str(include_str!("../tests/music_share_parity.json")).unwrap();
        for (i, c) in cases.as_array().unwrap().iter().enumerate() {
            assert_eq!(
                share_payload(&c["input"], c["resolved"].as_str()),
                c["expected"],
                "share case {i}"
            );
        }
    }
    #[tokio::test]
    async fn plugin_share_resolution_and_fallback() {
        let host = baka_plugin_host::PluginHost::new("share-fixture")
            .await
            .unwrap();
        host.load_script("module.exports={getMusicDetailPageUrl: async t => {if(t.id===42 && t.token==='keep')return ' https://share.test/42 ';if(t.id===43)throw Error('offline');return {};}}").await.unwrap();
        assert_eq!(
            resolve_share(Some(&host), &json!({"id":42,"token":"keep"})).await["url"],
            "https://share.test/42"
        );
        for id in [43, 44] {
            assert_eq!(
                resolve_share(Some(&host), &json!({"platform":"wy","id":id})).await["url"],
                format!("https://music.163.com/#/song?id={id}")
            );
        }
        assert_eq!(
            resolve_share(None, &json!({"platform":"wy","id":1})).await["url"],
            "https://music.163.com/#/song?id=1"
        );
    }
}
