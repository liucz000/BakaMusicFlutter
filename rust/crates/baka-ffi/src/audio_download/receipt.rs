//! Durable publication intent and acknowledgement for no-clobber audio output.
use super::*;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Receipt {
    version: u8,
    owner: String,
    destination: PathBuf,
    result: PathBuf,
    size: u64,
    digest: String,
    published: bool,
}
pub(super) fn path(part: &Path) -> PathBuf {
    let mut name = part.as_os_str().to_os_string();
    name.push(".publication.json");
    PathBuf::from(name)
}
/// Once the ledger owns the published result, only the durable task identity and
/// original destination establish sidecar ownership. Tags and later conversion
/// may have changed or moved the published audio, so do not inspect its bytes.
pub(super) fn cleanup_destination(bytes: &[u8], part: &Path, task_id: &str) -> Option<PathBuf> {
    let receipt: Receipt = serde_json::from_slice(bytes).ok()?;
    let parent = part.parent()?;
    let representation = receipt.owner.strip_prefix(task_id)?.strip_prefix(':')?;
    (receipt.version == 1
        && !representation.is_empty()
        && part.is_absolute()
        && receipt.destination.is_absolute()
        && receipt.result.is_absolute()
        && receipt.destination.parent() == Some(parent)
        && receipt.result.parent() == Some(parent)
        && receipt.result != part
        && super::cleanup::matches_part(&receipt.destination, part, task_id))
    .then_some(receipt.destination)
}
pub(super) fn fingerprint(
    path: &Path,
    check: impl Fn() -> Result<(), String>,
) -> Result<(u64, String), String> {
    let mut file = File::open(path).map_err(|_| "audio publication read failed")?;
    let mut hash = Sha256::new();
    let mut size = 0u64;
    let mut bytes = [0u8; 64 * 1024];
    loop {
        check()?;
        let count = file
            .read(&mut bytes)
            .map_err(|_| "audio publication read failed")?;
        if count == 0 {
            break;
        }
        hash.update(&bytes[..count]);
        size = size
            .checked_add(count as u64)
            .ok_or("audio publication length overflow")?;
    }
    Ok((
        size,
        hash.finalize().iter().map(|b| format!("{b:02x}")).collect(),
    ))
}
fn save(part: &Path, receipt: &Receipt) -> Result<(), String> {
    let mut file = tempfile::NamedTempFile::new_in(part.parent().ok_or("invalid audio directory")?)
        .map_err(|_| "audio publication receipt create failed")?;
    serde_json::to_writer(file.as_file_mut(), receipt)
        .map_err(|_| "audio publication receipt write failed")?;
    file.as_file()
        .sync_all()
        .map_err(|_| "audio publication receipt sync failed")?;
    file.persist(path(part))
        .map_err(|_| "audio publication receipt persist failed")?;
    Ok(())
}
pub(super) fn prepare(
    part: &Path,
    owner: &str,
    destination: &Path,
    result: &Path,
    fingerprint: &(u64, String),
) -> Result<(), String> {
    save(
        part,
        &Receipt {
            version: 1,
            owner: owner.into(),
            destination: destination.into(),
            result: result.into(),
            size: fingerprint.0,
            digest: fingerprint.1.clone(),
            published: false,
        },
    )
}
pub(super) fn acknowledge(part: &Path) -> Result<(), String> {
    let file = File::open(path(part)).map_err(|_| "audio publication receipt missing")?;
    let mut receipt: Receipt = serde_json::from_reader(file.take(64 * 1024))
        .map_err(|_| "audio publication receipt invalid")?;
    receipt.published = true;
    save(part, &receipt)
}
pub(super) fn clear(part: &Path) -> Result<(), String> {
    match std::fs::remove_file(path(part)) {
        Ok(()) => Ok(()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(_) => Err("audio publication receipt cleanup failed".into()),
    }
}
pub(super) fn recover(
    part: &Path,
    owner: &str,
    destination: &Path,
    check: impl Fn() -> Result<(), String>,
) -> Result<Option<PathBuf>, String> {
    let file = match File::open(path(part)) {
        Ok(file) => file,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(_) => return Err("audio publication receipt read failed".into()),
    };
    let receipt: Receipt = serde_json::from_reader(file.take(64 * 1024))
        .map_err(|_| "audio publication receipt invalid")?;
    if receipt.version != 1
        || receipt.destination != destination
        || receipt.result.parent() != destination.parent()
        || !receipt.result.is_absolute()
    {
        return Err("audio publication receipt ownership mismatch".into());
    }
    if receipt.owner != owner {
        // A new representation of the same job must not claim an earlier
        // publication. Retain the verified earlier file, retire its receipt,
        // and let no-clobber publication allocate a fresh destination.
        if receipt.owner.split(':').next() != owner.split(':').next() {
            return Err("audio publication receipt ownership mismatch".into());
        }
        if receipt.result.is_file() {
            if fingerprint(&receipt.result, &check)? != (receipt.size, receipt.digest) {
                return Err("audio publication recovery requires reconciliation".into());
            }
            if !receipt.published && part.exists() {
                return Err("audio publication recovery requires reconciliation".into());
            }
        } else if receipt.published {
            return Err("audio publication recovery requires reconciliation".into());
        }
        clear(part)?;
        return Ok(None);
    }
    if !receipt.result.exists() && part.is_file() && !receipt.published {
        clear(part)?;
        return Ok(None);
    }
    let actual = fingerprint(&receipt.result, check)?;
    if actual != (receipt.size, receipt.digest) {
        return Err("audio publication recovery requires reconciliation".into());
    }
    // A completed no-replace rename consumes its source. If the source still
    // exists and acknowledgement was not durable, a collision or interrupted
    // copy is ambiguous. Never claim an existing file or create a duplicate.
    if !receipt.published && part.exists() {
        return Err("audio publication recovery requires reconciliation".into());
    }
    if !receipt.published {
        acknowledge(part)?;
    }
    Ok(Some(receipt.result))
}
