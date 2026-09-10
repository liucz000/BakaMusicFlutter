use serde::{Deserialize, Serialize};

/// 插件返回的原始 id，**保留 JSON 标量类型**。
///
/// 这不是洁癖。备份格式 `bakamusic.music-sheet-backup` v3 要求还原后的 id 与
/// 备份时逐字节一致：网易云 id 是 number（`33894312`），QQ 是 string
/// (`"003OUlho2HcRHC"`）。若统一成字符串，还原后再去请求逐字歌词会 404 ——
/// 这正是 Electron 版早期踩过的坑。
#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(untagged)]
pub enum RawId {
    Num(i64),
    Str(String),
}

impl RawId {
    /// 用于内部索引/去重的字符串形式。**不要**把它写回备份或请求参数。
    pub fn as_key(&self) -> String {
        match self {
            Self::Num(n) => n.to_string(),
            Self::Str(s) => s.clone(),
        }
    }
}

impl std::fmt::Display for RawId {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Num(n) => write!(f, "{n}"),
            Self::Str(s) => write!(f, "{s}"),
        }
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct Artist {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub id: Option<RawId>,
    pub name: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct Album {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub id: Option<RawId>,
    #[serde(default)]
    pub name: String,
    #[serde(default, rename = "artwork", skip_serializing_if = "Option::is_none")]
    pub artwork: Option<String>,
}

/// 一首歌。字段集合按洛雪 / MusicFree 两边的交集取，缺失一律容忍。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Track {
    pub id: RawId,
    /// 来源插件的 name（不是 hash）。用于二次请求时路由回同一个插件。
    pub platform: String,
    pub title: String,
    #[serde(default)]
    pub artists: Vec<Artist>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub album: Option<Album>,
    /// 毫秒。洛雪部分脚本给的是秒，归一化在 host 层做。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub duration_ms: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub artwork: Option<String>,
    /// 插件原样返回的其余字段。二次请求（取播放地址、取歌词）时要原封不动带回去，
    /// 因为部分脚本把私有 token 藏在这里。
    #[serde(default, flatten)]
    pub extra: serde_json::Map<String, serde_json::Value>,
}
