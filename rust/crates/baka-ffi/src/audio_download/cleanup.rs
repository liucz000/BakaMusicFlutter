//! Retire task-owned transfer artifacts only after the durable ledger takes over.
use super::{integrity, receipt, resume};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs::{self, File},
    io::{ErrorKind, Read},
    path::{Path, PathBuf},
};

const RECEIPT_LIMIT: u64 = 64 * 1024;
const RESUME_LIMIT: u64 = 16 * 1024;

enum Proof {
    Missing,
    Invalid,
    Bytes(Vec<u8>),
}

fn read_proof(path: &Path, limit: u64) -> Result<Proof, String> {
    let metadata = match fs::symlink_metadata(path) {
        Ok(value) => value,
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(Proof::Missing),
        Err(_) => return Err("audio artifact proof metadata failed".into()),
    };
    if !metadata.is_file() || metadata.file_type().is_symlink() || metadata.len() > limit {
        return Ok(Proof::Invalid);
    }
    let file = File::open(path).map_err(|_| "audio artifact proof read failed")?;
    let mut bytes = Vec::new();
    file.take(limit + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| "audio artifact proof read failed")?;
    if bytes.len() as u64 > limit {
        return Ok(Proof::Invalid);
    }
    Ok(Proof::Bytes(bytes))
}

fn remove_file(path: &Path) -> Result<(), String> {
    // Recheck immediately before removal; symbolic links never authorize a
    // deletion, including links introduced after directory discovery.
    match fs::symlink_metadata(path) {
        Ok(metadata) if metadata.file_type().is_symlink() => {
            return Err("audio artifact changed during cleanup".into());
        }
        Ok(_) => {}
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(()),
        Err(_) => return Err("audio artifact metadata failed".into()),
    }
    match fs::remove_file(path) {
        Ok(()) => Ok(()),
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(()),
        Err(_) => Err("audio artifact cleanup failed".into()),
    }
}

fn cleanup_part(task_id: &str, part: &Path, discard_exact: bool) -> Result<(), String> {
    let publication_path = receipt::path(part);
    let resume_path = resume::path(part);
    let publication = read_proof(&publication_path, RECEIPT_LIMIT)?;
    let resumable = read_proof(&resume_path, RESUME_LIMIT)?;
    // A malformed/foreign proof or symbolic link is ambiguous. Leave the whole
    // group untouched rather than letting another proof override that ambiguity.
    let publication_owned = match publication {
        Proof::Missing => false,
        Proof::Bytes(bytes) => {
            if receipt::cleanup_destination(&bytes, part, task_id).is_none() {
                return Ok(());
            }
            true
        }
        Proof::Invalid => return Ok(()),
    };
    let resume_owned = match resumable {
        Proof::Missing => false,
        Proof::Bytes(bytes) => {
            if !resume::cleanup_owned(&bytes, task_id) {
                return Ok(());
            }
            true
        }
        Proof::Invalid => return Ok(()),
    };
    if !publication_owned && !resume_owned && !discard_exact {
        return Ok(());
    }
    match fs::symlink_metadata(part) {
        Ok(metadata) if metadata.file_type().is_symlink() => return Ok(()),
        Ok(_) => {}
        Err(error) if error.kind() == ErrorKind::NotFound => {}
        Err(_) => return Err("audio artifact metadata failed".into()),
    }
    // Keep the final ownership proof until every dependent deletion succeeded.
    // An interrupted fallback copy can leave a part even after publication.
    remove_file(part)?;
    if resume_owned {
        remove_file(&resume_path)?;
    }
    if publication_owned {
        remove_file(&publication_path)?;
    }
    Ok(())
}

fn suffixes(task_id: &str) -> Result<BTreeSet<String>, String> {
    let sample = integrity::part_path(Path::new("sample"), task_id)?;
    let current = sample
        .to_str()
        .and_then(|name| name.strip_prefix(".sample"))
        .map(str::to_owned)
        .ok_or("invalid audio artifact suffix")?;
    // Older releases hashed even opaque JobIds, before using the ID itself.
    let legacy_hash = task_id.encode_utf16().fold(0u32, |hash, code| {
        hash.wrapping_mul(31).wrapping_add(code as u32) & 0x7fffffff
    });
    Ok(BTreeSet::from([
        current,
        format!(".{legacy_hash:016x}.part"),
    ]))
}

pub(super) fn matches_part(destination: &Path, part: &Path, task_id: &str) -> bool {
    let Some(name) = destination.file_name().and_then(|name| name.to_str()) else {
        return false;
    };
    let Ok(suffixes) = suffixes(task_id) else {
        return false;
    };
    suffixes
        .iter()
        .any(|suffix| destination.with_file_name(format!(".{name}{suffix}")) == part)
}

fn candidate_part(path: &Path, suffixes: &BTreeSet<String>, task_id: &str) -> Option<PathBuf> {
    let name = path.file_name()?.to_str()?;
    let name = name
        .strip_suffix(".publication.json")
        .or_else(|| name.strip_suffix(".resume.json"))?;
    let destination_name = suffixes
        .iter()
        .find_map(|suffix| name.strip_prefix('.')?.strip_suffix(suffix.as_str()))?;
    if destination_name.is_empty() {
        return None;
    }
    let parent = path.parent()?;
    let part = parent.join(name);
    matches_part(&parent.join(destination_name), &part, task_id).then_some(part)
}

/// A single ledger flush shares directory listings, indexed by filename suffix.
/// Only names are cached: ownership and file type are checked again per task.
#[derive(Default)]
pub(crate) struct ScanCache {
    directories: BTreeMap<PathBuf, BTreeMap<String, Vec<PathBuf>>>,
}

impl ScanCache {
    fn parts(
        &mut self,
        directory: &Path,
        suffixes: &BTreeSet<String>,
        task_id: &str,
    ) -> Result<Option<BTreeSet<PathBuf>>, String> {
        let metadata =
            fs::symlink_metadata(directory).map_err(|_| "audio artifact directory unavailable")?;
        if metadata.file_type().is_symlink() {
            return Ok(None);
        }
        if !self.directories.contains_key(directory) {
            let entries =
                fs::read_dir(directory).map_err(|_| "audio artifact directory unavailable")?;
            let mut names: BTreeMap<String, Vec<PathBuf>> = BTreeMap::new();
            for entry in entries {
                let path = entry
                    .map_err(|_| "audio artifact directory read failed")?
                    .path();
                let Some(name) = path.file_name().and_then(|name| name.to_str()) else {
                    continue;
                };
                let Some(part_name) = name
                    .strip_suffix(".publication.json")
                    .or_else(|| name.strip_suffix(".resume.json"))
                    .and_then(|name| name.strip_suffix(".part"))
                else {
                    continue;
                };
                let Some((_, owner)) = part_name.rsplit_once('.') else {
                    continue;
                };
                names
                    .entry(format!(".{owner}.part"))
                    .or_default()
                    .push(path);
            }
            self.directories.insert(directory.to_owned(), names);
        }
        let mut parts = BTreeSet::new();
        for suffix in suffixes {
            if let Some(paths) = self.directories[directory].get(suffix) {
                for path in paths {
                    if let Some(part) = candidate_part(path, suffixes, task_id) {
                        parts.insert(part);
                    }
                }
            }
        }
        Ok(Some(parts))
    }
}

#[cfg(test)]
fn run(task_id: &str, destinations: &[PathBuf], discard: bool) -> Result<(), String> {
    run_cached(task_id, destinations, discard, &mut ScanCache::default())
}

pub(crate) fn run_cached(
    task_id: &str,
    destinations: &[PathBuf],
    discard: bool,
    cache: &mut ScanCache,
) -> Result<(), String> {
    let suffixes = suffixes(task_id)?;
    let mut directories = BTreeSet::new();
    let mut exact = BTreeSet::new();
    for destination in destinations {
        if !destination.is_absolute() || destination.file_name().is_none() {
            return Err("invalid audio artifact destination".into());
        }
        directories.insert(
            destination
                .parent()
                .ok_or("invalid audio artifact directory")?
                .to_owned(),
        );
        // Only the full opaque ID proves ownership without a sidecar. Legacy
        // 31-bit hashes can collide even when the destination is known.
        if baka_core::download::JobId::parse(task_id).is_ok() {
            exact.insert(integrity::part_path(destination, task_id)?);
        }
    }
    let mut failure = None;
    for directory in directories {
        let result = (|| {
            let Some(mut parts) = cache.parts(&directory, &suffixes, task_id)? else {
                return Ok(());
            };
            if discard {
                parts.extend(
                    exact
                        .iter()
                        .filter(|part| part.parent() == Some(&directory))
                        .cloned(),
                );
            }
            let mut failure = None;
            for part in parts {
                if let Err(error) = cleanup_part(task_id, &part, discard && exact.contains(&part)) {
                    failure.get_or_insert(error);
                }
            }
            failure.map_or(Ok(()), Err)
        })();
        if let Err(error) = result {
            failure.get_or_insert(error);
        }
    }
    failure.map_or(Ok(()), Err)
}

#[cfg(test)]
mod tests {
    use super::*;
    use reqwest::header::{HeaderMap, HeaderValue};
    use serde_json::{Value, json};

    fn publication(part: &Path, task: &str, destination: &Path, result: &Path) {
        receipt::prepare(
            part,
            &format!("{task}:representation"),
            destination,
            result,
            &(4, "original audio digest".into()),
        )
        .unwrap();
        receipt::acknowledge(part).unwrap();
    }

    fn resumable(part: &Path, task: &str) {
        let mut headers = HeaderMap::new();
        headers.insert("etag", HeaderValue::from_static("\"audio-v1\""));
        resume::save(
            part,
            task,
            "representation",
            &headers,
            "https://example.test/audio",
            Some(4),
        )
        .unwrap();
    }

    #[test]
    fn accepted_cleanup_discovers_original_name_and_preserves_modified_audio() {
        let dir = tempfile::tempdir().unwrap();
        let task = "download-tags";
        let original = dir.path().join("title (feat. vocalist)");
        let final_audio = dir.path().join("title (feat. vocalist) (1).flac");
        let lyrics = dir.path().join("title (feat. vocalist) (1).lrc");
        let part = integrity::part_path(&original, task).unwrap();
        // A fallback publication can leave the original part behind. The audio
        // has since been tagged/converted, so the receipt digest is obsolete.
        fs::write(&part, b"original download").unwrap();
        fs::write(&final_audio, b"converted audio with new tags").unwrap();
        fs::write(&lyrics, b"[00:01]user lyrics").unwrap();
        publication(&part, task, &original, &final_audio);
        resumable(&part, task);

        run(task, std::slice::from_ref(&final_audio), false).unwrap();
        assert!(!part.exists());
        assert!(!receipt::path(&part).exists());
        assert!(!resume::path(&part).exists());
        assert_eq!(
            fs::read(&final_audio).unwrap(),
            b"converted audio with new tags"
        );
        assert_eq!(fs::read(&lyrics).unwrap(), b"[00:01]user lyrics");
        run(task, &[final_audio], false).unwrap();
    }

    #[test]
    fn native_task_receipt_cleanup_does_not_require_the_original_audio() {
        let dir = tempfile::tempdir().unwrap();
        let task = "dl2_0123456789abcdef0123456789abcdef";
        let original = dir.path().join("download.mp3");
        let converted = dir.path().join("download.flac");
        let part = integrity::part_path(&original, task).unwrap();
        assert!(part.to_string_lossy().contains(task));
        // The ledger accepted publication, then conversion consumed the
        // original audio. A stale published flag is no longer authoritative.
        receipt::prepare(
            &part,
            &format!("{task}:representation"),
            &original,
            &original,
            &(4, "old digest".into()),
        )
        .unwrap();
        fs::write(&converted, b"converted audio").unwrap();
        run(task, std::slice::from_ref(&converted), false).unwrap();
        assert!(!receipt::path(&part).exists());
        assert_eq!(fs::read(converted).unwrap(), b"converted audio");
    }

    #[test]
    fn opaque_job_ids_also_retire_the_historical_hashed_filenames() {
        let dir = tempfile::tempdir().unwrap();
        let task = "dl2_0123456789abcdef0123456789abcdef";
        let original = dir.path().join("download.mp3");
        let legacy = dir.path().join(".download.mp3.00000000051aba45.part");
        let current = integrity::part_path(&original, task).unwrap();
        assert_ne!(legacy, current);
        fs::write(&legacy, b"old fallback copy").unwrap();
        publication(&legacy, task, &original, &original);
        resumable(&legacy, task);
        run(task, std::slice::from_ref(&original), false).unwrap();
        assert!(!legacy.exists());
        assert!(!receipt::path(&legacy).exists());
        assert!(!resume::path(&legacy).exists());

        // A historical resume manifest can independently prove task ownership.
        fs::write(&legacy, b"old resumable copy").unwrap();
        resumable(&legacy, task);
        run(task, std::slice::from_ref(&original), false).unwrap();
        assert!(!legacy.exists());
        assert!(!resume::path(&legacy).exists());

        fs::write(&legacy, b"legacy raw partial").unwrap();
        fs::write(&current, b"current raw partial").unwrap();
        run(task, std::slice::from_ref(&original), false).unwrap();
        assert!(legacy.exists());
        assert!(current.exists());
        run(task, &[original], true).unwrap();
        assert!(legacy.exists());
        assert!(!current.exists());
    }

    #[test]
    fn proofless_legacy_hash_collision_does_not_authorize_discard() {
        let dir = tempfile::tempdir().unwrap();
        let task = "dl2_66630fddbf989cab4d16d89884954a11";
        let other = "dl2_92f73b2e6b172f65f2c847a5a576c423";
        let shared_hash = ".000000003a90fb63.part";
        assert!(suffixes(task).unwrap().contains(shared_hash));
        assert!(suffixes(other).unwrap().contains(shared_hash));
        let destination = dir.path().join("shared.mp3");
        let legacy = dir.path().join(format!(".shared.mp3{shared_hash}"));
        let current = integrity::part_path(&destination, task).unwrap();
        let foreign = integrity::part_path(&destination, other).unwrap();
        fs::write(&legacy, b"unknown legacy owner").unwrap();
        fs::write(&current, b"owned partial").unwrap();
        fs::write(&foreign, b"other job partial").unwrap();
        run(task, &[destination], true).unwrap();
        assert_eq!(fs::read(&legacy).unwrap(), b"unknown legacy owner");
        assert_eq!(fs::read(&foreign).unwrap(), b"other job partial");
        assert!(!current.exists());
    }

    #[test]
    fn shared_directory_cache_revalidates_proofs_between_tasks() {
        let dir = tempfile::tempdir().unwrap();
        let first = dir.path().join("first.mp3");
        let second = dir.path().join("second.mp3");
        let first_part = integrity::part_path(&first, "first").unwrap();
        let second_part = integrity::part_path(&second, "second").unwrap();
        publication(&first_part, "first", &first, &first);
        publication(&second_part, "second", &second, &second);
        let second_proof = fs::read(receipt::path(&second_part)).unwrap();
        let mut cache = ScanCache::default();
        run_cached("first", std::slice::from_ref(&first), false, &mut cache).unwrap();
        assert!(!receipt::path(&first_part).exists());

        // The listing was cached before this proof changed. Reusing names must
        // not reuse the earlier ownership decision or delete the changed proof.
        publication(&second_part, "other-task", &second, &second);
        run_cached("second", std::slice::from_ref(&second), false, &mut cache).unwrap();
        assert!(receipt::path(&second_part).exists());
        fs::write(receipt::path(&second_part), second_proof).unwrap();
        run_cached("second", &[second], false, &mut cache).unwrap();
        assert!(!receipt::path(&second_part).exists());
        run_cached("first", &[first], false, &mut cache).unwrap();
    }

    #[test]
    fn foreign_owner_hash_collisions_and_forged_paths_are_preserved() {
        let dir = tempfile::tempdir().unwrap();
        let elsewhere = tempfile::tempdir().unwrap();
        // Legacy task names can share the filename hash. Only proof ownership
        // distinguishes them; a matching suffix alone must not permit cleanup.
        let task = "Aa";
        let other = "BB";
        let destination = dir.path().join("collision.mp3");
        let part = integrity::part_path(&destination, task).unwrap();
        assert_eq!(part, integrity::part_path(&destination, other).unwrap());
        fs::write(&part, b"foreign partial").unwrap();
        publication(&part, other, &destination, &destination);
        run(task, std::slice::from_ref(&destination), true).unwrap();
        assert_eq!(fs::read(&part).unwrap(), b"foreign partial");
        assert!(receipt::path(&part).exists());

        for (name, change) in [
            (
                "wrong-destination",
                json!({"destination": elsewhere.path().join("forged.mp3")}),
            ),
            (
                "wrong-result",
                json!({"result": elsewhere.path().join("forged.mp3")}),
            ),
            (
                "relative-destination",
                json!({"destination": "relative.mp3"}),
            ),
            (
                "wrong-part",
                json!({"destination": dir.path().join("another.mp3")}),
            ),
            ("relative-result", json!({"result": "relative.mp3"})),
        ] {
            let destination = dir.path().join(format!("{name}.mp3"));
            let part = integrity::part_path(&destination, task).unwrap();
            fs::write(&part, b"ambiguous partial").unwrap();
            publication(&part, task, &destination, &destination);
            let proof_path = receipt::path(&part);
            let mut proof: Value = serde_json::from_slice(&fs::read(&proof_path).unwrap()).unwrap();
            for (key, value) in change.as_object().unwrap() {
                proof[key] = value.clone();
            }
            let bytes = serde_json::to_vec(&proof).unwrap();
            fs::write(&proof_path, &bytes).unwrap();
            run(task, &[destination], true).unwrap();
            assert_eq!(fs::read(&part).unwrap(), b"ambiguous partial");
            assert_eq!(fs::read(&proof_path).unwrap(), bytes);
        }
    }

    #[test]
    fn standalone_resume_proof_checks_full_owner_and_filename() {
        let dir = tempfile::tempdir().unwrap();
        let task = "Aa";
        let original = dir.path().join("original");
        let changed = dir.path().join("converted.mp3");
        let part = integrity::part_path(&original, task).unwrap();
        fs::write(&part, b"partial").unwrap();
        resumable(&part, task);

        let foreign = integrity::part_path(&dir.path().join("foreign.mp3"), "BB").unwrap();
        fs::write(&foreign, b"foreign partial").unwrap();
        resumable(&foreign, "BB");
        let wrong_name =
            integrity::part_path(&dir.path().join("wrong-name.mp3"), "another-task").unwrap();
        fs::write(&wrong_name, b"other task hash").unwrap();
        resumable(&wrong_name, task);

        run(task, &[changed], false).unwrap();
        assert!(!part.exists());
        assert!(!resume::path(&part).exists());
        assert_eq!(fs::read(&foreign).unwrap(), b"foreign partial");
        assert!(resume::path(&foreign).exists());
        assert_eq!(fs::read(&wrong_name).unwrap(), b"other task hash");
        assert!(resume::path(&wrong_name).exists());
    }

    #[test]
    fn discard_without_proof_only_removes_exact_known_parts() {
        let dir = tempfile::tempdir().unwrap();
        let task = "dl2_0123456789abcdef0123456789abcdef";
        let original = dir.path().join("original");
        let current = dir.path().join("current.flac");
        let unrelated = integrity::part_path(&dir.path().join("unrelated.mp3"), task).unwrap();
        let parts = [&original, &current]
            .map(|destination| integrity::part_path(destination, task).unwrap());
        for part in parts.iter().chain(std::iter::once(&unrelated)) {
            fs::write(part, b"partial").unwrap();
        }
        let destinations = [original, current];
        run(task, &destinations, false).unwrap();
        assert!(parts.iter().all(|part| part.exists()));
        run(task, &destinations, true).unwrap();
        assert!(parts.iter().all(|part| !part.exists()));
        assert_eq!(fs::read(unrelated).unwrap(), b"partial");
    }

    #[test]
    fn malformed_and_oversized_proofs_do_not_authorize_deletion() {
        let dir = tempfile::tempdir().unwrap();
        let task = "invalid-proof";
        for (name, publication_bytes, resume_bytes) in [
            ("malformed", Some(b"{invalid".to_vec()), None),
            (
                "oversized",
                Some(vec![b' '; RECEIPT_LIMIT as usize + 1]),
                None,
            ),
            ("resume-malformed", None, Some(b"{invalid".to_vec())),
            (
                "resume-oversized",
                None,
                Some(vec![b' '; RESUME_LIMIT as usize + 1]),
            ),
        ] {
            let destination = dir.path().join(name);
            let part = integrity::part_path(&destination, task).unwrap();
            fs::write(&part, b"preserve").unwrap();
            if let Some(bytes) = publication_bytes {
                fs::write(receipt::path(&part), bytes).unwrap();
                resumable(&part, task);
            }
            if let Some(bytes) = resume_bytes {
                fs::write(resume::path(&part), bytes).unwrap();
                publication(&part, task, &destination, &destination);
            }
            run(task, &[destination], true).unwrap();
            assert_eq!(fs::read(&part).unwrap(), b"preserve");
            assert!(receipt::path(&part).exists());
            assert!(resume::path(&part).exists());
        }
    }

    #[test]
    fn io_failure_retains_proofs_and_retry_cleans_every_owned_artifact() {
        let dir = tempfile::tempdir().unwrap();
        let task = "retry";
        let destination = dir.path().join("audio.mp3");
        let part = integrity::part_path(&destination, task).unwrap();
        // A directory occupying the owned partial path makes remove_file fail
        // consistently on every host, without relying on effective UID rights.
        fs::create_dir(&part).unwrap();
        publication(&part, task, &destination, &destination);
        resumable(&part, task);
        assert!(run(task, std::slice::from_ref(&destination), false).is_err());
        assert!(receipt::path(&part).exists());
        assert!(resume::path(&part).exists());
        fs::remove_dir(&part).unwrap();
        fs::write(&part, b"residual fallback copy").unwrap();
        run(task, &[destination], false).unwrap();
        assert!(!part.exists());
        assert!(!resume::path(&part).exists());
        assert!(!receipt::path(&part).exists());
    }

    #[test]
    fn unavailable_parent_is_retryable() {
        let dir = tempfile::tempdir().unwrap();
        let destination = dir.path().join("unavailable").join("audio.mp3");
        assert!(run("retry", std::slice::from_ref(&destination), false).is_err());
        fs::create_dir(destination.parent().unwrap()).unwrap();
        run("retry", &[destination], false).unwrap();
    }

    #[cfg(any(unix, windows))]
    #[test]
    fn symlink_part_or_proof_preserves_targets_and_proofs() {
        #[cfg(unix)]
        use std::os::unix::fs::symlink as symlink_file;
        #[cfg(windows)]
        use std::os::windows::fs::symlink_file;

        let dir = tempfile::tempdir().unwrap();
        let task = "symlink";
        let user_file = dir.path().join("user.mp3");
        fs::write(&user_file, b"user audio").unwrap();
        for name in ["part", "publication", "resume"] {
            let destination = dir.path().join(format!("{name}.mp3"));
            let part = integrity::part_path(&destination, task).unwrap();
            publication(&part, task, &destination, &destination);
            resumable(&part, task);
            let link = match name {
                "publication" => receipt::path(&part),
                "resume" => resume::path(&part),
                _ => part.clone(),
            };
            if link != part {
                fs::write(&part, b"preserve partial").unwrap();
                fs::remove_file(&link).unwrap();
            }
            if let Err(error) = symlink_file(&user_file, &link) {
                // Windows can require Developer Mode or symlink privileges.
                if error.kind() == ErrorKind::PermissionDenied {
                    return;
                }
                panic!("symlink setup failed: {error}");
            }
            run(task, &[destination], true).unwrap();
            assert!(
                fs::symlink_metadata(&link)
                    .unwrap()
                    .file_type()
                    .is_symlink()
            );
            assert!(receipt::path(&part).exists());
            assert!(resume::path(&part).exists());
            assert_eq!(fs::read(&user_file).unwrap(), b"user audio");
        }
    }
}
