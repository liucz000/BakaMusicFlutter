//! Durable HTTP representation proof. Contains no request credentials or provider rules.
use super::*;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

#[derive(Debug, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Manifest {
    version: u8,
    owner: String,
    representation: String,
    endpoint: String,
    pub etag: String,
    pub total: Option<u64>,
}
fn digest(value: &str) -> String {
    Sha256::digest(value.as_bytes())
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}
pub(super) fn identity(source: &Value) -> String {
    // A native coordinator can supply a canonical representation digest. The
    // effective HTTP endpoint remains independently bound because ETags are scoped
    // to a resource. Legacy callers also bind the exact request URL.
    digest(
        source["resumeIdentity"]
            .as_str()
            .unwrap_or_else(|| source["url"].as_str().unwrap_or("")),
    )
}
pub(super) fn endpoint_matches(manifest: &Manifest, url: &str) -> bool {
    manifest.endpoint == digest(url)
}
pub(super) fn path(part: &Path) -> PathBuf {
    let mut name = part.as_os_str().to_os_string();
    name.push(".resume.json");
    PathBuf::from(name)
}
pub(super) fn cleanup_owned(bytes: &[u8], task_id: &str) -> bool {
    let Ok(value) = serde_json::from_slice::<Manifest>(bytes) else {
        return false;
    };
    let mut headers = HeaderMap::new();
    let Ok(etag) = HeaderValue::from_str(&value.etag) else {
        return false;
    };
    headers.insert("etag", etag);
    value.version == 1 && value.owner == digest(task_id) && strong_etag(&headers).is_some()
}
pub(super) fn strong_etag(headers: &HeaderMap) -> Option<String> {
    let value = headers.get("etag")?.to_str().ok()?;
    (value.starts_with('"')
        && value.ends_with('"')
        && value.len() >= 2
        && value.as_bytes()[1..value.len() - 1]
            .iter()
            .all(|b| *b >= 0x21 && *b != b'"' && *b != 0x7f))
    .then(|| value.to_owned())
}
pub(super) fn load(part: &Path, owner: &str, representation: &str) -> Option<Manifest> {
    let file = File::open(path(part)).ok()?;
    let value: Manifest = serde_json::from_reader(file.take(16 * 1024)).ok()?;
    let mut headers = HeaderMap::new();
    headers.insert("etag", HeaderValue::from_str(&value.etag).ok()?);
    (value.version == 1
        && value.owner == digest(owner)
        && value.representation == representation
        && strong_etag(&headers).is_some())
    .then_some(value)
}
pub(super) fn save(
    part: &Path,
    owner: &str,
    representation: &str,
    headers: &HeaderMap,
    endpoint: &str,
    total: Option<u64>,
) -> Result<(), String> {
    let Some(etag) = strong_etag(headers) else {
        match std::fs::remove_file(path(part)) {
            Ok(()) => {}
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
            Err(_) => return Err("audio manifest cleanup failed".into()),
        }
        return Ok(());
    };
    let value = Manifest {
        version: 1,
        owner: digest(owner),
        representation: representation.into(),
        endpoint: digest(endpoint),
        etag,
        total,
    };
    let mut file = tempfile::NamedTempFile::new_in(part.parent().ok_or("invalid audio directory")?)
        .map_err(|_| "audio manifest create failed")?;
    serde_json::to_writer(file.as_file_mut(), &value).map_err(|_| "audio manifest write failed")?;
    file.as_file()
        .sync_all()
        .map_err(|_| "audio manifest sync failed")?;
    file.persist(path(part))
        .map_err(|_| "audio manifest publish failed")?;
    Ok(())
}
pub(super) fn quarantine(part: &Path) -> Result<(), String> {
    if !part.exists() {
        return Ok(());
    }
    // Reserve a unique sibling name, then move the partial in one filesystem
    // operation. Do not copy an arbitrarily large file while holding publication
    // authorization: revocation must not wait for a whole-file copy.
    let target = tempfile::Builder::new()
        .prefix(".baka-unverified-")
        .tempfile_in(part.parent().ok_or("invalid audio directory")?)
        .map_err(|_| "audio quarantine create failed")?;
    let (file, target) = target
        .keep()
        .map_err(|_| "audio quarantine retain failed")?;
    drop(file);
    if std::fs::rename(part, &target).is_err() {
        let _ = std::fs::remove_file(&target);
        return Err("audio quarantine move failed".into());
    }
    let _ = std::fs::remove_file(path(part));
    Ok(())
}
